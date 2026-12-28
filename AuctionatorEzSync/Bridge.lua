-- AuctionatorEzSync: integration bridge for Forever Auctionator's DatabaseMixin.
local _, AS = ...
local Codec = AS.Codec

local Bridge = {
    localMeta = {},         -- dbKey -> { ts, own, price, qty }
    lastBroadcastPrice = {}, -- dbKey -> last price sent in a scan broadcast
    DELTA_THRESHOLD = 0.02, -- 2% change required to rebroadcast on subsequent scans
    injecting = false,
    hooked = false,
    appliedTotal = 0,
    sessionScans = 0,
    recentPrices = {},      -- newest first, max 25
    dbVersion = 0,
    lastDbCount = 0,
    lastDbCountVer = -1,
    lastDbCountAt = 0,
}
AS.Bridge = Bridge

local MAX_RECENT_PRICES = 25

local OWN_GRACE_SECONDS = 240 -- Keep our own scan over a peer record within 4 min.
local DEDUP_SECONDS = 5       -- ProcessScan invokes SetPrice asynchronously; avoid double-sending.

local function now()
    return time()
end

local function recordLocal(dbKey, price, qty)
    if type(dbKey) ~= "string" or type(price) ~= "number" or price <= 0 then return nil end
    local id, keyKind, keyExtra = Codec.ParseDBKey(dbKey)
    if not id then return nil end
    local ts = now()
    local floorPrice = math.floor(price)
    local q = (type(qty) == "number" and qty >= 1) and math.floor(qty) or 1
    Bridge.localMeta[dbKey] = { ts = ts, own = true, price = floorPrice, qty = q }
    Bridge.dbVersion = Bridge.dbVersion + 1
    if AS.Transport and AS.Transport.OnOwnPrice then
        AS.Transport:OnOwnPrice(dbKey, floorPrice, ts)
    end
    return {
        id = id,
        keyKind = keyKind,
        keyExtra = keyExtra,
        price = floorPrice,
        qty = q,
        min = math.floor(ts / 60),
    }
end

-- Exact Auctionator.DatabaseMixin:ProcessScan input shape:
-- itemIndexes[dbKey] = { { price = number, available = number }, ... }
local function processScanBody(itemIndexes)
    local recs = {}
    local recKeys = {}
    local nIter = 0
    for dbKey, listings in pairs(itemIndexes) do
        if type(dbKey) == "string" and type(listings) == "table" and #listings > 0 then
            local minPrice
            local totalAvail = 0
            for j = 1, #listings do
                local row = listings[j]
                if type(row) == "table" then
                    local p = row.price
                    local a = row.available or 0
                    if type(p) == "number" and p > 0 and type(a) == "number" and a > 0 then
                        totalAvail = totalAvail + a
                        if not minPrice or p < minPrice then
                            minPrice = p
                        end
                    end
                end
            end
            if minPrice and minPrice > 0 and totalAvail > 0 then
                local rec = recordLocal(dbKey, minPrice, totalAvail)
                if rec then
                    local idx = #recs + 1
                    recs[idx] = rec
                    recKeys[idx] = dbKey
                end
            end
        end
        nIter = nIter + 1
        if nIter % 400 == 0 then AS.MaybeYield() end
    end

    if #recs > 0 then
        local isFull = #recs >= 25
        local toBroadcast = {}
        for i = 1, #recs do
            local r = recs[i]
            local dbKey = recKeys[i]
            local prev = Bridge.lastBroadcastPrice[dbKey]
            if not prev or prev <= 0 or math.abs(r.price - prev) / prev > Bridge.DELTA_THRESHOLD then
                toBroadcast[#toBroadcast + 1] = r
                Bridge.lastBroadcastPrice[dbKey] = r.price
            end
            if i % 400 == 0 then AS.MaybeYield() end
        end

        if #toBroadcast < #recs then
            AS:LogFeed(string.format("Scanned %s items (%s changed).", AS.FmtCount(#recs), AS.FmtCount(#toBroadcast)), "tx")
        else
            AS:LogFeed(string.format("Scanned %s items.", AS.FmtCount(#recs)), "tx")
        end

        local m = AS:Metrics()
        if m then
            if isFull then
                Bridge.sessionScans = Bridge.sessionScans + 1
                m.localFullScans = (m.localFullScans or 0) + 1
                m.lastLocalScanAt = now()
            end
            m.lastScan = {
                ts = now(),
                items = #recs,
                packets = 0,
                enc = AS.Transport and AS.Transport:QueueInfo().activeEncoding or "ascii",
            }
        end
        if #toBroadcast > 0 and AS.Transport and AS.Transport.BroadcastScan then
            local scanRec = m and m.lastScan
            local pkts = AS.Transport:BroadcastScan(toBroadcast, isFull, nil, {
                onDone = function(sentPkts)
                    if scanRec then scanRec.packets = sentPkts or 0 end
                    AS:Fire("STATS_UPDATED")
                end,
            }) or 0
            if scanRec and pkts > 0 then
                scanRec.packets = pkts
            end
        end
        if AS.Transport and AS.Transport.InvalidateDigest then AS.Transport:InvalidateDigest() end
        Bridge.dbVersion = Bridge.dbVersion + 1
        AS:Fire("STATS_UPDATED")
    end
end

local function onHookedProcessScan(_, itemIndexes)
    if Bridge.injecting or AS:IsNeutralAH() or type(itemIndexes) ~= "table" then return end
    if AS.USE_ASYNC and not coroutine.running() then
        local nCheck = 0
        for _ in pairs(itemIndexes) do
            nCheck = nCheck + 1
            if nCheck > 200 then break end
        end
        if nCheck > 200 then
            AS:RunAsync("scan", function()
                processScanBody(itemIndexes)
            end)
            return
        end
    end
    processScanBody(itemIndexes)
end

-- Captures live single-item AH lookups (Shopping / Selling tabs) and deduplicates ProcessScan ticks.
local function onHookedSetPrice(_, dbKey, buyoutPrice, available)
    if Bridge.injecting or AS:IsNeutralAH() then return end
    if type(dbKey) ~= "string" or type(buyoutPrice) ~= "number" or buyoutPrice <= 0 then return end
    local floorPrice = math.floor(buyoutPrice)
    local prev = Bridge.localMeta[dbKey]
    if prev and prev.own and prev.price == floorPrice and (now() - (prev.ts or 0)) <= DEDUP_SECONDS then
        return
    end
    local rec = recordLocal(dbKey, floorPrice, available)
    if rec and AS.Transport and AS.Transport.QueueSingle then
        AS.Transport:QueueSingle(rec)
    end
end

function Bridge:Attach()
    local Auc = AS.GetAuctionator()
    if self.hooked or not Auc or not Auc.Database then return end
    self.hooked = true

    if hooksecurefunc then
        if type(Auc.Database.ProcessScan) == "function" then
            pcall(hooksecurefunc, Auc.Database, "ProcessScan", onHookedProcessScan)
        end
        if type(Auc.Database.SetPrice) == "function" then
            pcall(hooksecurefunc, Auc.Database, "SetPrice", onHookedSetPrice)
        end
    end
    AS:Debug("Hooked Auctionator database.")
end

function Bridge:GetDBItemCount()
    local t = now()
    if self.lastDbCountAt > 0 then
        local age = t - self.lastDbCountAt
        if self.lastDbCountVer == self.dbVersion and age < 60 then
            return self.lastDbCount
        end
        if self.lastDbCount > 0 and age < 5 then
            return self.lastDbCount
        end
    end
    local Auc = AS.GetAuctionator()
    local count = 0
    if Auc and Auc.Database and type(Auc.Database.GetItemCount) == "function" then
        local ok, n = pcall(Auc.Database.GetItemCount, Auc.Database)
        if ok and type(n) == "number" then count = n end
    elseif Auc and Auc.Database and type(Auc.Database.db) == "table" then
        for _ in pairs(Auc.Database.db) do count = count + 1 end
    end
    self.lastDbCount = count
    self.lastDbCountVer = self.dbVersion
    self.lastDbCountAt = t
    return count
end

---------------------------------------------------------------------------
-- Collect snapshot for sync replies, Share Now, and Export
---------------------------------------------------------------------------
function Bridge:CollectSnapshot(sinceTs, maxAge, opts)
    local t = now()
    sinceTs = sinceTs or 0
    opts = opts or {}
    local todayOnly = opts.todayOnly ~= false
    if opts.includeAll then todayOnly = false end
    local limit = opts.limit
    maxAge = maxAge or AS.MAX_AGE_SECONDS
    local out = {}
    local seen = {}
    local nIter = 0

    for dbKey, meta in pairs(self.localMeta) do
        if limit and #out >= limit then break end
        local age = t - (meta.ts or 0)
        if meta.ts and meta.ts >= sinceTs and age <= maxAge and meta.price and meta.price > 0 then
            local id, keyKind, keyExtra = Codec.ParseDBKey(dbKey)
            if id then
                seen[dbKey] = true
                out[#out + 1] = {
                    id = id,
                    keyKind = keyKind,
                    keyExtra = keyExtra,
                    price = meta.price,
                    qty = meta.qty or 1,
                    min = math.floor(meta.ts / 60),
                }
            end
        end
        nIter = nIter + 1
        if nIter % 400 == 0 then AS.MaybeYield() end
    end

    -- Include raw Auctionator.Database.db entries (today's active items by default).
    local Auc = AS.GetAuctionator()
    local adb = Auc and Auc.Database and Auc.Database.db
    local m = AS:Metrics()
    local dayNum, dayKey = nil, nil
    if Auc and Auc.Constants and Auc.Constants.SCAN_DAY_0 then
        dayNum = math.floor((t - Auc.Constants.SCAN_DAY_0) / 86400)
        dayKey = tostring(dayNum)
    end
    local knownTs = math.max((m and m.lastLocalScanAt) or 0, (m and type(m.lastRecv) == "table" and m.lastRecv.ts) or 0)
    local knownDayNum = nil
    if knownTs > 0 and Auc and Auc.Constants and Auc.Constants.SCAN_DAY_0 then
        knownDayNum = math.floor((knownTs - Auc.Constants.SCAN_DAY_0) / 86400)
    end
    local dbTs = nil
    if knownTs > 0 and knownTs <= t and (t - knownTs) <= maxAge then
        dbTs = knownTs
    elseif knownTs == 0 or (dayNum ~= nil and knownDayNum ~= nil and knownDayNum < dayNum) then
        -- Auctionator has today's scan data from before EzSync recorded one (e.g. fresh install/alt)
        dbTs = (sinceTs == 0) and t or (t - 600)
    end
    local includeDB = (sinceTs == 0) or (opts.includeDB == true)
    if type(adb) == "table" and includeDB and dbTs and dbTs >= sinceTs and (t - dbTs) <= maxAge and (not limit or #out < limit) then
        local fallbackMin = math.floor(dbTs / 60)
        for dbKey, entry in pairs(adb) do
            if limit and #out >= limit then break end
            if not seen[dbKey] and type(entry) == "table" and type(entry.m) == "number" and entry.m > 0 then
                local include = (not todayOnly) or (dayKey and type(entry.h) == "table" and entry.h[dayKey] ~= nil)
                if include then
                    local id, keyKind, keyExtra = Codec.ParseDBKey(dbKey)
                    if id then
                        local qty = (dayKey and entry.a and entry.a[dayKey]) or 1
                        out[#out + 1] = {
                            id = id,
                            keyKind = keyKind,
                            keyExtra = keyExtra,
                            price = math.floor(entry.m),
                            qty = (type(qty) == "number" and qty >= 1) and math.floor(qty) or 1,
                            min = fallbackMin,
                        }
                    end
                end
            end
            nIter = nIter + 1
            if nIter % 400 == 0 then AS.MaybeYield() end
        end
    end

    if not opts.unsorted then
        -- Base items (keyKind == 0) first, then gr:/g: variants, sorted by ID inside each group.
        local function cmp(a, b)
            local aBase = (a.keyKind or 0) == 0 and 0 or 1
            local bBase = (b.keyKind or 0) == 0 and 0 or 1
            if aBase ~= bBase then return aBase < bBase end
            if a.id ~= b.id then return a.id < b.id end
            if (a.keyKind or 0) ~= (b.keyKind or 0) then return (a.keyKind or 0) < (b.keyKind or 0) end
            return (a.keyExtra or 0) < (b.keyExtra or 0)
        end
        if AS.SortAsync then
            AS.SortAsync(out, cmp)
        else
            table.sort(out, cmp)
        end
    end

    return out
end

---------------------------------------------------------------------------
-- Apply inbound peer records into Auctionator via Database:SetPrice
---------------------------------------------------------------------------
function Bridge:ApplyPeerRecords(sender, records)
    if AS:IsNeutralAH() or type(records) ~= "table" or #records == 0 then
        return 0
    end
    local Auc = AS.GetAuctionator()
    local adb = Auc and Auc.Database
    if not adb or type(adb.SetPrice) ~= "function" then
        return 0
    end

    local t = now()
    local maxAge = AS.MAX_AGE_SECONDS
    local applied = 0
    local batchRecent = {}

    self.injecting = true
    local nRecs = #records
    for i = 1, nRecs do
        local r = records[i]
        if type(r) == "table" and r.id and r.price and r.price > 0 then
            local ts = (r.min or math.floor(t / 60)) * 60
            if ts <= (t + 600) and (t - ts) <= maxAge then
                if ts > t then ts = t end
                local dbKey = Codec.FormatDBKey(r.id, r.keyKind or 0, r.keyExtra)
                local meta = self.localMeta[dbKey]
                local accept = true
                if meta then
                    if meta.own and ts <= (meta.ts + OWN_GRACE_SECONDS) then
                        accept = false
                    elseif not meta.own and ts <= meta.ts then
                        accept = false
                    end
                end

                if accept and AS.Transport and AS.Transport.CheckPrice then
                    accept = AS.Transport:CheckPrice(dbKey, r.price, ts, sender)
                end

                if accept then
                    local qty = (r.qty and r.qty >= 1) and math.floor(r.qty) or 1
                    local okSet = pcall(adb.SetPrice, adb, dbKey, r.price, qty)
                    if okSet then
                        self.localMeta[dbKey] = { ts = ts, own = false, price = r.price, qty = qty }
                        applied = applied + 1
                        -- Only retain the last MAX_RECENT_PRICES items from this batch (avoids O(n*25) shifts).
                        local slot = ((applied - 1) % MAX_RECENT_PRICES) + 1
                        batchRecent[slot] = {
                            dbKey = dbKey,
                            id = r.id,
                            keyKind = r.keyKind or 0,
                            keyExtra = r.keyExtra,
                            price = r.price,
                            qty = qty,
                            sender = sender,
                            ts = t,
                        }
                    end
                end
            end
        end
        if i % 150 == 0 then
            self.injecting = false
            AS.MaybeYield()
            self.injecting = true
        end
    end
    self.injecting = false

    if applied > 0 then
        local keepN = math.min(applied, MAX_RECENT_PRICES)
        local merged = {}
        for k = 0, keepN - 1 do
            local idx = ((applied - 1 - k) % MAX_RECENT_PRICES) + 1
            merged[#merged + 1] = batchRecent[idx]
        end
        local oldIdx = 1
        while #merged < MAX_RECENT_PRICES and self.recentPrices[oldIdx] do
            merged[#merged + 1] = self.recentPrices[oldIdx]
            oldIdx = oldIdx + 1
        end
        self.recentPrices = merged

        self.appliedTotal = self.appliedTotal + applied
        self.dbVersion = self.dbVersion + 1
        local m = AS:Metrics()
        if m then
            m.totalItemsRecv = (m.totalItemsRecv or 0) + applied
        end
        if AS.Transport and AS.Transport.InvalidateDigest then AS.Transport:InvalidateDigest() end
        AS:Fire("STATS_UPDATED")
    end
    return applied
end

AS:On("PLAYER_LOGIN", function()
    Bridge:Attach()
end)
