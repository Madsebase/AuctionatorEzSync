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
    lastScanFinishedAt = 0,
    tooltipHooked = false,
    eventBusHooked = false,
    fullScanActive = false,
    abortedSyncOnScan = false,
    overridesHydrated = false,
    itemInfoCache = {},     -- itemID -> { name, lower, icon, quality, link }
    itemLoadRequested = {}, -- itemID -> true
    searchIndex = nil,      -- flat array: { dbKey, id, keyKind, keyExtra, name, baseLow, variantTag, displayName, hay, quality, icon }
    searchIndexBuilding = false,
    searchIndexBuiltAt = 0,
    searchIndexWaiters = {},
    searchIndexProgListeners = {},
}
AS.Bridge = Bridge

local MAX_RECENT_PRICES = 25
local MAX_SCAN_OVERRIDES = 300
local peerBurst = nil
local pendingFullMeta = {} -- sender -> { scanTs, count, at }

local OWN_GRACE_SECONDS = 240 -- Keep our own scan over a peer record within 4 min.
local DEDUP_SECONDS = 5       -- ProcessScan invokes SetPrice asynchronously; avoid double-sending.

local function now()
    return time()
end

local function getScanDay(ts)
    local Auc = AS.GetAuctionator()
    if Auc and Auc.Constants and Auc.Constants.SCAN_DAY_0 and type(ts) == "number" then
        return math.floor((ts - Auc.Constants.SCAN_DAY_0) / 86400)
    end
    return nil
end

local function pruneScanOverrides()
    local m = AS:Metrics()
    local ov = m and m.scanOverrides
    if type(ov) ~= "table" then return end
    local count = 0
    for _ in pairs(ov) do count = count + 1 end
    if count <= MAX_SCAN_OVERRIDES then return end
    local baseTs = m.dbBaselineTs or 0
    local t = now()
    local maxAge = AS.MAX_AGE_SECONDS
    local live = {}
    for k, minVal in pairs(ov) do
        local ts = (type(minVal) == "number") and (minVal * 60) or 0
        if ts <= baseTs or (t - ts) > maxAge then
            ov[k] = nil
        else
            live[#live + 1] = { k = k, min = minVal }
        end
    end
    if #live > MAX_SCAN_OVERRIDES then
        table.sort(live, function(a, b) return a.min < b.min end)
        for i = 1, #live - MAX_SCAN_OVERRIDES do
            ov[live[i].k] = nil
        end
    end
end

local function saveScanOverride(dbKey, scanTs, deferPrune)
    if type(dbKey) ~= "string" or type(scanTs) ~= "number" or scanTs <= 0 then return end
    local m = AS:Metrics()
    if not m then return end
    local baseTs = m.dbBaselineTs or 0
    if scanTs <= baseTs then return end
    local ov = m.scanOverrides
    if type(ov) ~= "table" then
        ov = {}
        m.scanOverrides = ov
    end
    ov[dbKey] = math.floor(scanTs / 60)
    if not deferPrune then
        pruneScanOverrides()
    end
end

local function updateBulkBaseline(scanTs, isOwn, itemCount)
    if type(scanTs) ~= "number" or scanTs <= 0 then return end
    local m = AS:Metrics()
    if not m then return end
    local curBase = m.dbBaselineTs or 0
    local curItems = m.dbBaselineItems or 0
    if scanTs > curBase or (scanTs == curBase and type(itemCount) == "number" and itemCount > curItems) then
        m.dbBaselineTs = scanTs
        m.dbBaselineOwn = (isOwn == true)
        if type(itemCount) == "number" and itemCount > 0 then
            m.dbBaselineItems = math.floor(itemCount)
        elseif scanTs > curBase then
            m.dbBaselineItems = 0
        end
        local ov = m.scanOverrides
        if type(ov) == "table" then
            for k, minVal in pairs(ov) do
                if type(minVal) ~= "number" or (minVal * 60) <= scanTs then
                    ov[k] = nil
                end
            end
        end
        Bridge.recentCountCache = nil
    end
end

local function hydrateOverrides()
    local m = AS:Metrics()
    if not m or type(m.scanOverrides) ~= "table" then return end
    local Auc = AS.GetAuctionator()
    local adb = Auc and Auc.Database and Auc.Database.db
    if type(adb) ~= "table" then return end
    local t = now()
    local maxAge = AS.MAX_AGE_SECONDS
    local baseTs = m.dbBaselineTs or 0
    for dbKey, minVal in pairs(m.scanOverrides) do
        local ts = (type(minVal) == "number") and (minVal * 60) or 0
        if ts <= baseTs or ts > t or (t - ts) > maxAge then
            m.scanOverrides[dbKey] = nil
        elseif not Bridge.localMeta[dbKey] then
            local entry = adb[dbKey]
            if type(entry) == "table" and type(entry.m) == "number" and entry.m > 0 then
                Bridge.localMeta[dbKey] = {
                    ts = ts,
                    own = false,
                    price = math.floor(entry.m),
                    qty = 1,
                }
            end
        end
    end
    Bridge.overridesHydrated = true
end

local function recordLocal(dbKey, price, qty, isBulk)
    if type(dbKey) ~= "string" or type(price) ~= "number" or price <= 0 then return nil end
    local id, keyKind, keyExtra = Codec.ParseDBKey(dbKey)
    if not id then return nil end
    local ts = now()
    local floorPrice = math.floor(price)
    local q = (type(qty) == "number" and qty >= 1) and math.floor(qty) or 1
    Bridge.localMeta[dbKey] = { ts = ts, own = true, price = floorPrice, qty = q }
    Bridge.dbVersion = Bridge.dbVersion + 1
    if not isBulk then
        saveScanOverride(dbKey, ts)
    end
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
local function processScanBody(itemIndexes, isExplicitFull)
    local scanTs = now()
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
                local rec = recordLocal(dbKey, minPrice, totalAvail, true)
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
        local isFull = (isExplicitFull == true) or (not Bridge.eventBusHooked and #recs >= 25)
        if not isFull then
            local ovCap = math.min(#recKeys, 100)
            for i = 1, ovCap do
                saveScanOverride(recKeys[i], scanTs, true)
            end
            pruneScanOverrides()
        end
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

        Bridge.lastScanFinishedAt = now()
        local m = AS:Metrics()
        if m and isFull then
            if AS.Transport and AS.Transport.AbortActiveSync then
                AS.Transport:AbortActiveSync("fullscan_done")
            end
            Bridge.abortedSyncOnScan = false
            Bridge.sessionScans = Bridge.sessionScans + 1
            m.localFullScans = (m.localFullScans or 0) + 1
            m.lastLocalScanAt = scanTs
            updateBulkBaseline(scanTs, true, #recs)
            m.lastScan = {
                ts = scanTs,
                items = #recs,
                packets = 0,
                enc = AS.Transport and AS.Transport:QueueInfo().activeEncoding or "ascii",
            }
        end
        if #toBroadcast > 0 and AS.Transport and AS.Transport.BroadcastScan then
            local scanRec = (m and isFull) and m.lastScan or nil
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
    if Bridge.injecting or AS:IsNeutralAH() or not AS:IsAtAuctionHouse() or type(itemIndexes) ~= "table" then return end
    local isExplicitFull = (Bridge.fullScanActive == true)
    if Bridge.eventBusHooked and not isExplicitFull then
        local nGuard = 0
        for _ in pairs(itemIndexes) do
            nGuard = nGuard + 1
            if nGuard > 500 then return end
        end
    end
    if AS.USE_ASYNC and not coroutine.running() then
        local nCheck = 0
        for _ in pairs(itemIndexes) do
            nCheck = nCheck + 1
            if nCheck > 200 then break end
        end
        if nCheck > 200 then
            AS:RunAsync("scan", function()
                processScanBody(itemIndexes, isExplicitFull)
            end)
            return
        end
    end
    processScanBody(itemIndexes, isExplicitFull)
end

-- Captures live single-item AH lookups (Shopping / Selling tabs) and deduplicates ProcessScan ticks.
local function onHookedSetPrice(_, dbKey, buyoutPrice, available)
    if Bridge.injecting or AS:IsNeutralAH() or not AS:IsAtAuctionHouse() then return end
    if AS.HasAsyncJob and AS:HasAsyncJob("scan") then return end
    if type(dbKey) ~= "string" or type(buyoutPrice) ~= "number" or buyoutPrice <= 0 then return end
    local floorPrice = math.floor(buyoutPrice)
    if Bridge.lastScanFinishedAt > 0 and (now() - Bridge.lastScanFinishedAt) <= 20 and Bridge.lastBroadcastPrice[dbKey] == floorPrice then
        return
    end
    local prev = Bridge.localMeta[dbKey]
    if prev and prev.own and prev.price == floorPrice and (now() - (prev.ts or 0)) <= DEDUP_SECONDS then
        return
    end
    local rec = recordLocal(dbKey, floorPrice, available, false)
    if rec and AS.Transport and AS.Transport.QueueSingle then
        AS.Transport:QueueSingle(rec)
    end
end

function Bridge:GetItemScanTimestamp(dbKey, auctionAge)
    if type(dbKey) ~= "string" or AS.IsSecret(dbKey) then return nil end
    local t = now()
    local meta = self.localMeta[dbKey]
    if meta and type(meta.ts) == "number" and meta.ts > 0 and meta.ts <= t then
        return meta.ts
    end
    local m = AS:Metrics()
    if m and type(m.scanOverrides) == "table" and type(m.scanOverrides[dbKey]) == "number" then
        local ts = m.scanOverrides[dbKey] * 60
        if ts > 0 and ts <= t then
            return ts
        end
    end
    local baseTs = AS:FullScanBaselineAt()
    if baseTs and baseTs <= t then
        local baseDay = getScanDay(baseTs)
        local todayDay = getScanDay(t)
        local sameDay = (baseDay == nil or todayDay == nil or baseDay == todayDay)
        local crossMidnight = (auctionAge == 1 and baseDay ~= nil and todayDay ~= nil and baseDay == (todayDay - 1) and (t - baseTs) < 86400)
        if (sameDay and (auctionAge == nil or auctionAge == 0)) or crossMidnight then
            return baseTs
        end
    end
    return nil
end

local activeTooltipDBKey = nil

function Bridge:AttachTooltipHook()
    if self.tooltipHooked then return end
    local Auc = AS.GetAuctionator()
    local tt = Auc and Auc.Tooltip
    if type(tt) ~= "table" or type(tt.ShowTipWithPricingDBKey) ~= "function" or type(tt.AddAuctionAgeTip) ~= "function" then
        return
    end
    self.tooltipHooked = true

    local origShowTip = tt.ShowTipWithPricingDBKey
    tt.ShowTipWithPricingDBKey = function(tooltipFrame, dbKeys, itemLink, itemCount)
        local prevKey = activeTooltipDBKey
        activeTooltipDBKey = (type(dbKeys) == "table" and type(dbKeys[1]) == "string") and dbKeys[1] or nil
        local ok, err = pcall(origShowTip, tooltipFrame, dbKeys, itemLink, itemCount)
        activeTooltipDBKey = prevKey
        if not ok then AS:Debug("tooltip: " .. tostring(err)) end
    end

    local origAddAge = tt.AddAuctionAgeTip
    tt.AddAuctionAgeTip = function(tooltipFrame, auctionAge, auctionPrice, showUnknown)
        local ezPrecise = not (AS.db and AS.db.settings and AS.db.settings.preciseTooltipAge == false)
        if ezPrecise and (auctionAge == 0 or auctionAge == 1) and activeTooltipDBKey and tooltipFrame and tooltipFrame.AddDoubleLine then
            local cfg = Auc.Config
            local enabled = true
            if type(cfg) == "table" and type(cfg.Get) == "function" and type(cfg.Options) == "table" and cfg.Options.AUCTION_AGE_TOOLTIPS then
                local okCfg, val = pcall(cfg.Get, cfg.Options.AUCTION_AGE_TOOLTIPS)
                if okCfg then enabled = (val == true) end
            end
            if not enabled then return end
            local scanTs = Bridge:GetItemScanTimestamp(activeTooltipDBKey, auctionAge)
            local ageStr = scanTs and AS.FmtPreciseAge(scanTs) or nil
            if ageStr then
                local ageLabel = rawget(_G, "AUCTIONATOR_L_AUCTION_AGE") or "Auction Age"
                tooltipFrame:AddDoubleLine(ageLabel, "|cffffffff" .. ageStr .. "|r")
                return
            end
        end
        return origAddAge(tooltipFrame, auctionAge, auctionPrice, showUnknown)
    end
    AS:Debug("Hooked Auctionator tooltip age.")
end

function Bridge:AttachEventBusHook()
    if self.eventBusHooked then return end
    local Auc = AS.GetAuctionator()
    local bus = Auc and Auc.EventBus
    if type(bus) ~= "table" or type(bus.Register) ~= "function" then return end

    local startEvents = {}
    local completeEvents = {}
    local failEvents = {}
    local evList = {}

    local function collectGroup(tbl)
        if type(tbl) ~= "table" or type(tbl.Events) ~= "table" then return end
        local evs = tbl.Events
        if evs.ScanStart then
            startEvents[evs.ScanStart] = true
            evList[#evList + 1] = evs.ScanStart
        end
        if evs.ScanComplete then
            completeEvents[evs.ScanComplete] = true
            evList[#evList + 1] = evs.ScanComplete
        end
        if evs.ScanFailed then
            failEvents[evs.ScanFailed] = true
            evList[#evList + 1] = evs.ScanFailed
        end
    end

    collectGroup(Auc.FullScan)
    collectGroup(Auc.IncrementalScan)
    if #evList == 0 then return end

    self.eventBusHooked = true
    local listener = {
        ReceiveEvent = function(_, eventName)
            if startEvents[eventName] then
                Bridge.fullScanActive = true
                if not AS:IsNeutralAH() and AS.Transport and AS.Transport.AbortActiveSync then
                    Bridge.abortedSyncOnScan = AS.Transport:AbortActiveSync("fullscan_start") or false
                end
            elseif failEvents[eventName] then
                Bridge.fullScanActive = false
                if Bridge.abortedSyncOnScan then
                    Bridge.abortedSyncOnScan = false
                    if AS.Transport and AS.Transport.SchedulePeerSync then
                        AS.Transport:SchedulePeerSync(nil, 5.0)
                    end
                end
            elseif completeEvents[eventName] then
                Bridge.fullScanActive = false
                Bridge.abortedSyncOnScan = false
                if not AS:IsNeutralAH() and AS.Transport and AS.Transport.AbortActiveSync then
                    AS.Transport:AbortActiveSync("fullscan_complete")
                end
                if AS.HasAsyncJob and AS:HasAsyncJob("scan") then return end
                local m = AS:Metrics()
                if m and not AS:IsNeutralAH() then
                    local t = now()
                    if (t - (m.lastLocalScanAt or 0)) > 30 then
                        m.lastLocalScanAt = t
                        updateBulkBaseline(t, true)
                        Bridge.sessionScans = Bridge.sessionScans + 1
                        m.localFullScans = (m.localFullScans or 0) + 1
                        AS:Fire("STATS_UPDATED")
                    end
                end
            end
        end,
    }
    pcall(bus.Register, bus, listener, evList)
    AS:Debug("Hooked Auctionator EventBus full-scan events.")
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
    self:AttachEventBusHook()
    self:AttachTooltipHook()
    if not self.overridesHydrated then
        hydrateOverrides()
    end
    AS:Debug("Hooked Auctionator database.")
end

function Bridge:CountRecentPrices(windowSec)
    local win = windowSec or AS.MAX_AGE_SECONDS
    local t = now()
    local bucket = math.floor(t / 60)
    local c = self.recentCountCache
    if c and c.ver == self.dbVersion and c.bucket == bucket and c.win == win then
        return c.total, c.synced
    end
    local cutoff = t - win
    local total, synced = 0, 0
    for _, meta in pairs(self.localMeta) do
        if meta and type(meta.ts) == "number" and meta.ts >= cutoff then
            total = total + 1
            if not meta.own then synced = synced + 1 end
        end
    end
    local baseTs, isOwn, baseItems = AS:FullScanBaselineAt()
    if baseTs and baseTs >= cutoff then
        local scanCount = (baseItems and baseItems > 0) and baseItems or self:GetDBItemCount()
        if scanCount > total then total = scanCount end
        if not isOwn and scanCount > synced then synced = scanCount end
    end
    self.recentCountCache = { ver = self.dbVersion, bucket = bucket, win = win, total = total, synced = synced }
    return total, synced
end

function Bridge:OnPeerFullScanMeta(sender, scanTs, uniqueCount)
    if type(sender) ~= "string" or sender == "" then return end
    if type(scanTs) ~= "number" or scanTs <= 0 then return end
    if type(uniqueCount) ~= "number" or uniqueCount < 25 or uniqueCount > 250000 then return end
    local t = now()
    if scanTs > (t + 600) or (t - scanTs) > AS.MAX_AGE_SECONDS then return end
    if scanTs > t then scanTs = t end
    for k, meta in pairs(pendingFullMeta) do
        if (t - (meta.at or 0)) > 120 then
            pendingFullMeta[k] = nil
        end
    end
    pendingFullMeta[sender] = {
        scanTs = scanTs,
        count = math.floor(uniqueCount),
        at = t,
    }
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
    local dayNum = getScanDay(t)
    local dayKey = dayNum and tostring(dayNum) or nil
    -- Never fabricate receive time or now-30m for unknown/older Auctionator.Database.db entries.
    local knownTs = math.max((m and m.lastLocalScanAt) or 0, (m and m.dbBaselineTs) or 0)
    local dbTs = nil
    if knownTs > 0 and knownTs <= t and (t - knownTs) <= maxAge then
        dbTs = knownTs
    end
    local includeDB = (sinceTs == 0) or (opts.includeDB == true)
    if type(adb) == "table" and includeDB and dbTs and dbTs >= sinceTs and (t - dbTs) <= maxAge and (not limit or #out < limit) then
        local fallbackMin = math.floor(dbTs / 60)
        local altDayKey = nil
        local dbDayNum = getScanDay(dbTs)
        if dbDayNum ~= nil and dayNum ~= nil and dbDayNum < dayNum then
            altDayKey = tostring(dbDayNum)
        end
        local ov = m and m.scanOverrides
        for dbKey, entry in pairs(adb) do
            if limit and #out >= limit then break end
            if not seen[dbKey] and type(entry) == "table" and type(entry.m) == "number" and entry.m > 0 then
                local include = (not todayOnly) or (type(entry.h) == "table" and ((dayKey and entry.h[dayKey] ~= nil) or (altDayKey and entry.h[altDayKey] ~= nil)))
                if include then
                    local id, keyKind, keyExtra = Codec.ParseDBKey(dbKey)
                    if id then
                        local recMin = fallbackMin
                        local ovMin = ov and ov[dbKey]
                        if type(ovMin) == "number" then
                            local ovTs = ovMin * 60
                            if ovTs > dbTs and ovTs <= t and (t - ovTs) <= maxAge then
                                recMin = ovMin
                            end
                        end
                        local qty = (dayKey and entry.a and entry.a[dayKey]) or (altDayKey and entry.a and entry.a[altDayKey]) or 1
                        out[#out + 1] = {
                            id = id,
                            keyKind = keyKind,
                            keyExtra = keyExtra,
                            price = math.floor(entry.m),
                            qty = (type(qty) == "number" and qty >= 1) and math.floor(qty) or 1,
                            min = recMin,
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
function Bridge:ApplyPeerRecords(sender, records, opts)
    if AS:IsNeutralAH() or type(records) ~= "table" or #records == 0 then
        return 0
    end
    local skipCheck = type(opts) == "table" and opts.trusted == true
    if self.fullScanActive and not skipCheck then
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
    local batchMinTs = nil
    local todayDay = getScanDay(t)
    local todayStr = todayDay and tostring(todayDay) or nil
    local m = AS:Metrics()
    local ownScanTs = (m and m.lastLocalScanAt) or 0
    local ownScanRecent = (not skipCheck) and ownScanTs > 0 and ownScanTs <= t and (t - ownScanTs) <= 900
    local ownScanFloorTs = ownScanRecent and (math.floor(ownScanTs / 60) * 60) or 0
    local baseTs = m and math.max(ownScanTs, m.dbBaselineTs or 0) or 0
    local baseOwn = (m and m.dbBaselineOwn) or ((m and (m.lastLocalScanAt or 0) >= baseTs and (m.lastLocalScanAt or 0) > 0) or false)
    local baseValid = baseTs > 0 and baseTs <= t and (t - baseTs) <= maxAge
    local baseDay = baseValid and getScanDay(baseTs) or nil
    local baseDayStr = baseDay and tostring(baseDay) or nil
    local rawDb = type(adb.db) == "table" and adb.db or nil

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
                if ownScanRecent and ts < ownScanFloorTs then
                    -- Reject pre-scan prices (including sold-out items absent from our fresh Full Scan).
                    accept = false
                elseif meta then
                    if meta.own and ts <= (meta.ts + OWN_GRACE_SECONDS) then
                        accept = false
                    elseif not meta.own and ts <= meta.ts then
                        accept = false
                    end
                elseif baseValid and rawDb and baseDayStr then
                    local existing = rawDb[dbKey]
                    if type(existing) == "table" and type(existing.h) == "table" and existing.h[baseDayStr] ~= nil then
                        if (baseOwn and ts <= (baseTs + OWN_GRACE_SECONDS)) or (not baseOwn and ts <= baseTs) then
                            accept = false
                        end
                    end
                end

                local recDay = getScanDay(ts)
                if accept and todayDay ~= nil and recDay ~= nil and recDay < todayDay and rawDb and todayStr then
                    local existing = rawDb[dbKey]
                    if type(existing) == "table" and type(existing.h) == "table" and existing.h[todayStr] ~= nil then
                        accept = false
                    end
                end

                if accept and not skipCheck and AS.Transport and AS.Transport.CheckPrice then
                    accept = AS.Transport:CheckPrice(dbKey, r.price, ts, sender)
                end

                if accept then
                    local qty = (r.qty and r.qty >= 1) and math.floor(r.qty) or 1
                    local okSet
                    if todayDay ~= nil and recDay ~= nil and recDay < todayDay and rawDb then
                        -- Preserve real AH scan day across midnight instead of stamping today via SetPrice.
                        local dayStr = tostring(recDay)
                        local priceData = rawDb[dbKey]
                        if type(priceData) ~= "table" then
                            priceData = { l = {}, h = {}, a = {}, m = 0 }
                            rawDb[dbKey] = priceData
                        end
                        priceData.m = r.price
                        if type(priceData.h) ~= "table" then priceData.h = {} end
                        if type(priceData.l) ~= "table" then priceData.l = {} end
                        local hi = priceData.h[dayStr]
                        if hi == nil or r.price > hi then
                            priceData.h[dayStr] = r.price
                            hi = r.price
                        end
                        if r.price < hi and (priceData.l[dayStr] == nil or r.price < priceData.l[dayStr]) then
                            priceData.l[dayStr] = r.price
                        end
                        if type(priceData.a) ~= "table" then priceData.a = {} end
                        local prevA = priceData.a[dayStr]
                        priceData.a[dayStr] = prevA and math.max(prevA, qty) or qty
                        okSet = true
                    else
                        okSet = pcall(adb.SetPrice, adb, dbKey, r.price, qty)
                    end
                    if okSet then
                        self.localMeta[dbKey] = { ts = ts, own = false, price = r.price, qty = qty }
                        if not batchMinTs or ts < batchMinTs then batchMinTs = ts end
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
                            ts = ts,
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
        local fMeta = pendingFullMeta[sender]
        if fMeta and (t - fMeta.at) > 120 then
            pendingFullMeta[sender] = nil
            fMeta = nil
        end
        local prevBase = m and math.max(m.lastLocalScanAt or 0, m.dbBaselineTs or 0) or 0
        if applied >= 25 and batchMinTs and m and prevBase == 0 and not fMeta then
            updateBulkBaseline(batchMinTs, false, applied)
        else
            for k = 1, keepN do
                local entry = merged[k]
                if entry then saveScanOverride(entry.dbKey, entry.ts, true) end
            end
            pruneScanOverrides()
        end
        local canTrackBurst = (fMeta ~= nil and applied >= 1) or (applied >= 25)
        local effTs = (fMeta and fMeta.scanTs) or batchMinTs
        if canTrackBurst and effTs and m and (effTs > prevBase or (peerBurst ~= nil and effTs == prevBase)) then
            local prevSeq = (peerBurst and peerBurst.seq) or 0
            local ignored = false
            if peerBurst then
                if not fMeta and peerBurst.minTs and (peerBurst.minTs - effTs) > 900 then
                    ignored = true
                else
                    peerBurst.applied = peerBurst.applied + applied
                    if peerBurst.minTs == nil or (effTs < peerBurst.minTs and (peerBurst.minTs - effTs) <= 900) then
                        peerBurst.minTs = effTs
                    end
                    if fMeta and (not peerBurst.metaCount or fMeta.count > peerBurst.metaCount or fMeta.scanTs > (peerBurst.metaTs or 0)) then
                        peerBurst.metaTs = fMeta.scanTs
                        peerBurst.metaCount = fMeta.count
                    end
                    peerBurst.seq = prevSeq + 1
                end
            else
                peerBurst = {
                    applied = applied,
                    minTs = effTs,
                    metaTs = fMeta and fMeta.scanTs or nil,
                    metaCount = fMeta and fMeta.count or nil,
                    fromEmpty = (prevBase == 0),
                    seq = prevSeq + 1,
                }
            end
            if not ignored then
                local mySeq = peerBurst.seq
                local function finalizeBurst()
                    if not peerBurst or peerBurst.seq ~= mySeq then return end
                    local b = peerBurst
                    peerBurst = nil
                    local curBase = math.max(m.lastLocalScanAt or 0, m.dbBaselineTs or 0)
                    local updated = false
                    if b.metaTs and b.metaCount and b.metaCount >= 25 then
                        local curItems = m.dbBaselineItems or 0
                        local recentBase = (curBase > 0 and (now() - curBase) <= 86400)
                        local need = math.max(25, math.floor(b.metaCount * 0.5))
                        if b.applied >= need then
                            updateBulkBaseline(b.metaTs, false, b.metaCount)
                            updated = true
                        elseif recentBase and b.applied >= 1 and (curItems <= 0 or b.metaCount >= math.floor(curItems * 0.25)) then
                            local capped = math.min(b.metaCount, math.max(Bridge:GetDBItemCount(), b.applied))
                            updateBulkBaseline(b.metaTs, false, capped)
                            updated = true
                        elseif b.fromEmpty and b.applied >= 25 then
                            updateBulkBaseline(b.minTs, false, b.applied)
                            updated = true
                        end
                    else
                        local dbCount = Bridge:GetDBItemCount()
                        local threshold = math.max(2000, math.min(math.floor(dbCount * 0.5), 10000))
                        if b.applied >= threshold or (b.fromEmpty and b.applied >= 25) then
                            updateBulkBaseline(b.minTs, false, b.applied)
                            updated = true
                        end
                    end
                    if updated then
                        if AS.Transport and AS.Transport.InvalidateDigest then AS.Transport:InvalidateDigest() end
                        if AS.db and AS.db.settings and AS.db.settings.chatSyncAlerts == true then
                            local ageLbl = AS.FmtPreciseAge(m.dbBaselineTs) or "just now"
                            local cntLbl = AS.FmtCount((m.dbBaselineItems and m.dbBaselineItems > 0) and m.dbBaselineItems or b.applied)
                            AS:Print(string.format("Database refreshed via ally sync (%s items, scanned %s).", cntLbl, ageLbl))
                        end
                        AS:Fire("STATS_UPDATED")
                    end
                end
                if C_Timer and C_Timer.After then
                    C_Timer.After(8.0, finalizeBurst)
                end
            end
        end
        local oldIdx = 1
        while #merged < MAX_RECENT_PRICES and self.recentPrices[oldIdx] do
            merged[#merged + 1] = self.recentPrices[oldIdx]
            oldIdx = oldIdx + 1
        end
        self.recentPrices = merged

        self.appliedTotal = self.appliedTotal + applied
        self.dbVersion = self.dbVersion + 1
        if m then
            m.totalItemsRecv = (m.totalItemsRecv or 0) + applied
        end
        if AS.Transport and AS.Transport.InvalidateDigest then AS.Transport:InvalidateDigest() end
        AS:Fire("STATS_UPDATED")
    end
    return applied
end

---------------------------------------------------------------------------
-- Out-in-the-world Market Lookup search & historical fluctuation summary
---------------------------------------------------------------------------
local bridgeSuffixMap = nil
local bridgeSuffixCount = 0

function Bridge:ResolveSuffixName(index)
    if type(index) ~= "number" then return nil end
    local Auc = AS.GetAuctionator()
    local utils = Auc and Auc.Utilities
    if utils and type(utils.SuffixesToLabel) == "table" then
        if not bridgeSuffixMap or bridgeSuffixCount == 0 then
            bridgeSuffixMap = {}
            bridgeSuffixCount = 0
            for suf, idx in pairs(utils.SuffixesToLabel) do
                if type(suf) == "string" and suf ~= "" and type(idx) == "number" then
                    bridgeSuffixMap[idx] = suf
                    bridgeSuffixCount = bridgeSuffixCount + 1
                end
            end
        end
        if bridgeSuffixMap and bridgeSuffixMap[index] then
            return bridgeSuffixMap[index]
        end
    end
    if utils and type(utils.SuffixLabels) == "table" and type(utils.SuffixLabels[index]) == "string" then
        return utils.SuffixLabels[index]
    end
    return nil
end

function Bridge:ResolveItemInfo(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return nil end
    local cached = self.itemInfoCache[itemID]
    if cached and cached.name then return cached end

    local name, link, quality, icon
    if C_Item and C_Item.GetItemInfo then
        local ok, n, l, q, _, _, _, _, _, _, tex = pcall(C_Item.GetItemInfo, itemID)
        if ok and type(n) == "string" and n ~= "" and not AS.IsSecret(n) then
            name, link, quality, icon = n, l, q, tex
        end
    end
    if not name and C_Item and C_Item.GetItemNameByID then
        local ok, n = pcall(C_Item.GetItemNameByID, itemID)
        if ok and type(n) == "string" and n ~= "" and not AS.IsSecret(n) then name = n end
    end
    if quality == nil and C_Item and C_Item.GetItemQualityByID then
        local ok, q = pcall(C_Item.GetItemQualityByID, itemID)
        if ok and type(q) == "number" then quality = q end
    end
    if not icon and C_Item and C_Item.GetItemInfoInstant then
        local ok, _, _, _, _, tex = pcall(C_Item.GetItemInfoInstant, itemID)
        if ok and tex then icon = tex end
    end

    if name then
        local info = {
            name = name,
            lower = name:lower(),
            link = (type(link) == "string" and not AS.IsSecret(link)) and link or nil,
            quality = type(quality) == "number" and quality or nil,
            icon = icon,
        }
        self.itemInfoCache[itemID] = info
        return info
    end

    if not self.itemLoadRequested[itemID] and C_Item and C_Item.RequestLoadItemDataByID then
        self.itemLoadRequested[itemID] = true
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
    if icon then
        return { name = nil, lower = nil, link = nil, quality = quality, icon = icon }
    end
    return nil
end

function Bridge:BuildLookupRow(dbKey, entry, adb)
    local id, keyKind, keyExtra = Codec.ParseDBKey(dbKey)
    if not id or type(entry) ~= "table" or type(entry.m) ~= "number" or entry.m <= 0 then
        return nil
    end
    local info = self:ResolveItemInfo(id)
    local baseName = (info and info.name) or ("Item #" .. tostring(id))
    local variantTag = nil
    if keyKind == 1 then
        variantTag = self:ResolveSuffixName(keyExtra) or ("Random #" .. tostring(keyExtra or 0))
    elseif keyKind == 2 then
        variantTag = "ilvl " .. tostring(keyExtra or 0)
    end
    local fullLower = ((info and info.lower) or baseName:lower())
        .. (variantTag and (" " .. variantTag:lower()) or "")

    local price = math.floor(entry.m)
    local mean7 = nil
    if adb and adb.GetMeanPrice then
        local okM, valM = pcall(adb.GetMeanPrice, adb, dbKey, 7)
        if okM and type(valM) == "number" and valM > 0 then mean7 = math.floor(valM) end
    end
    local pctVs7d = nil
    if mean7 and mean7 > 0 then
        pctVs7d = ((price - mean7) / mean7) * 100
    end
    local ageDays = nil
    if adb and adb.GetPriceAge then
        local okA, valA = pcall(adb.GetPriceAge, adb, dbKey)
        if okA and type(valA) == "number" then ageDays = valA end
    end
    local scanTs = self:GetItemScanTimestamp(dbKey, ageDays)
    local meta = self.localMeta[dbKey]

    return {
        dbKey = dbKey,
        id = id,
        keyKind = keyKind or 0,
        keyExtra = keyExtra,
        name = baseName,
        hasRealName = (info and info.name ~= nil) or false,
        variantTag = variantTag,
        fullLower = fullLower,
        icon = info and info.icon or nil,
        quality = info and info.quality or nil,
        link = info and info.link or nil,
        price = price,
        mean7 = mean7,
        pctVs7d = pctVs7d,
        ageDays = ageDays,
        scanTs = scanTs,
        isOwn = (meta and meta.own == true) or false,
    }
end

function Bridge:InvalidateSearchIndex()
    self.searchIndex = nil
    self.searchIndexBuiltAt = 0
end

local function normalizeQueryText(rawQuery)
    local q = tostring(rawQuery or "")
    local linkID = tonumber(q:match("|Hitem:(%d+)"))
    local bracketName = q:match("|h%[(.-)%]|h")
    if bracketName and bracketName ~= "" then
        q = bracketName
    end
    q = q:gsub("^%s+", ""):gsub("%s+$", ""):lower()
    local exactID = linkID or tonumber(q:match("^#?(%d+)$"))
    local words = {}
    for w in q:gmatch("%S+") do
        words[#words + 1] = w
    end
    return q, exactID, words
end

function Bridge:EnsureSearchIndexAsync(onProgress, onDone)
    local t = now()
    if self.searchIndex and (t - (self.searchIndexBuiltAt or 0)) < 120 then
        if onDone then onDone(self.searchIndex) end
        return true
    end
    if onProgress then
        self.searchIndexProgListeners[#self.searchIndexProgListeners + 1] = onProgress
    end
    if onDone then
        self.searchIndexWaiters[#self.searchIndexWaiters + 1] = onDone
    end
    if self.searchIndexBuilding then
        return false
    end
    self.searchIndexBuilding = true

    local function finish(idx)
        self.searchIndex = idx
        self.searchIndexBuiltAt = now()
        self.searchIndexBuilding = false
        local waiters = self.searchIndexWaiters
        self.searchIndexWaiters = {}
        self.searchIndexProgListeners = {}
        for i = 1, #waiters do
            pcall(waiters[i], idx)
        end
    end

    local function notifyProgress(done, total)
        local listeners = self.searchIndexProgListeners
        for i = 1, #listeners do
            pcall(listeners[i], done, total)
        end
    end

    local function build()
        local Auc = AS.GetAuctionator()
        local adb = Auc and Auc.Database
        local rawDb = adb and adb.db
        if type(rawDb) ~= "table" then
            finish({})
            return
        end

        local estTotal = self.lastDbCount or 0
        if estTotal <= 0 then
            for _ in pairs(rawDb) do estTotal = estTotal + 1 end
            self.lastDbCount = estTotal
        end
        if estTotal <= 0 then estTotal = 1 end

        local idx = {}
        local nIter = 0
        for dbKey, entry in pairs(rawDb) do
            if type(entry) == "table" and type(entry.m) == "number" and entry.m > 0 then
                local id, keyKind, keyExtra = Codec.ParseDBKey(dbKey)
                if id then
                    local info = self:ResolveItemInfo(id)
                    local baseName = (info and info.name) or nil
                    local variantTag = nil
                    if keyKind == 1 then
                        variantTag = self:ResolveSuffixName(keyExtra)
                    elseif keyKind == 2 and keyExtra then
                        variantTag = "ilvl " .. tostring(keyExtra)
                    end
                    if baseName or variantTag then
                        local name = baseName or ("Item #" .. tostring(id))
                        local displayName = variantTag and (name .. " " .. variantTag) or name
                        local baseLow = (info and info.lower) or name:lower()
                        local hay = variantTag and (baseLow .. " " .. variantTag:lower()) or baseLow
                        idx[#idx + 1] = {
                            dbKey = dbKey,
                            id = id,
                            keyKind = keyKind or 0,
                            keyExtra = keyExtra,
                            name = name,
                            baseLow = baseLow,
                            variantTag = variantTag,
                            displayName = displayName,
                            hay = hay,
                            quality = info and info.quality or nil,
                            icon = info and info.icon or nil,
                        }
                    end
                end
            end
            nIter = nIter + 1
            if nIter % 1200 == 0 then
                notifyProgress(math.min(nIter, estTotal), estTotal)
            end
            if nIter % 400 == 0 then
                AS.MaybeYield()
            end
        end
        notifyProgress(estTotal, estTotal)
        finish(idx)
    end

    if AS.USE_ASYNC and not coroutine.running() then
        AS:RunAsync("lookup_index", build)
    else
        build()
    end
    return false
end

function Bridge:GetLookupSuggestions(rawQuery, maxSuggestions)
    local cap = maxSuggestions or 8
    local q, exactID, words = normalizeQueryText(rawQuery)
    if (#q < 2 and not exactID) or not self.searchIndex then
        return {}
    end
    local Auc = AS.GetAuctionator()
    local rawDb = Auc and Auc.Database and Auc.Database.db
    if type(rawDb) ~= "table" then return {} end

    local dedup = (#words <= 1 and not exactID)
    local hits = {}
    local seenNames = {}
    local idx = self.searchIndex
    local n = #idx

    for i = 1, n do
        local rec = idx[i]
        local entry = rawDb[rec.dbKey]
        if type(entry) == "table" and type(entry.m) == "number" and entry.m > 0 then
            local matched = false
            local rank = 3
            if exactID and rec.id == exactID then
                matched = true
                rank = 0
            elseif #words > 0 then
                matched = true
                for wi = 1, #words do
                    if not rec.hay:find(words[wi], 1, true) then
                        matched = false
                        break
                    end
                end
                if matched then
                    if rec.hay:sub(1, #q) == q then
                        rank = 0
                    elseif rec.hay:find(" " .. q, 1, true) then
                        rank = 1
                    else
                        rank = 2
                    end
                end
            end
            if matched then
                local dedupKey = dedup and rec.baseLow or rec.hay
                local prev = seenNames[dedupKey]
                if not prev or rank < prev.rank then
                    local obj = {
                        dbKey = rec.dbKey,
                        id = rec.id,
                        name = rec.name,
                        variantTag = rec.variantTag,
                        displayName = dedup and rec.name or rec.displayName,
                        quality = rec.quality,
                        icon = rec.icon,
                        price = math.floor(entry.m),
                        rank = rank,
                    }
                    if not prev then
                        seenNames[dedupKey] = obj
                        hits[#hits + 1] = obj
                    else
                        for hi = 1, #hits do
                            if hits[hi] == prev then
                                hits[hi] = obj
                                seenNames[dedupKey] = obj
                                break
                            end
                        end
                    end
                end
            end
        end
    end

    table.sort(hits, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if #a.displayName ~= #b.displayName then return #a.displayName < #b.displayName end
        return a.displayName < b.displayName
    end)

    if #hits > cap then
        for i = #hits, cap + 1, -1 do hits[i] = nil end
    end
    return hits
end

function Bridge:SearchDatabaseAsync(rawQuery, maxResults, callback, onProgress)
    if type(callback) ~= "function" then return end
    local cap = maxResults or 80
    local q, exactID, words = normalizeQueryText(rawQuery)

    -- Empty query must never auto-populate results or scan the DB.
    if #words == 0 and not exactID then
        callback({}, 0)
        return
    end

    local function scanIndex(idx)
        local function runScan()
            local Auc = AS.GetAuctionator()
            local adb = Auc and Auc.Database
            local rawDb = adb and adb.db
            if type(rawDb) ~= "table" then
                callback({}, 0)
                return
            end

            local candidates = {}
            local totalMatched = 0
            local n = #idx
            local nIter = 0

            for i = 1, n do
                local rec = idx[i]
                local entry = rawDb[rec.dbKey]
                if type(entry) == "table" and type(entry.m) == "number" and entry.m > 0 then
                    local hit = false
                    if exactID and rec.id == exactID then
                        hit = true
                    else
                        hit = true
                        for wi = 1, #words do
                            if not rec.hay:find(words[wi], 1, true) then
                                hit = false
                                break
                            end
                        end
                    end
                    if hit then
                        totalMatched = totalMatched + 1
                        local exact = (rec.hay == q) and 1 or 0
                        local pref = (rec.hay:sub(1, #q) == q) and 1 or 0
                        local meta = self.localMeta[rec.dbKey]
                        local ts = (meta and meta.ts) or 0
                        candidates[#candidates + 1] = {
                            rec = rec,
                            entry = entry,
                            exact = exact,
                            pref = pref,
                            ts = ts,
                        }
                    end
                end
                nIter = nIter + 1
                if nIter % 800 == 0 then
                    if onProgress then pcall(onProgress, nIter, n, "search") end
                    AS.MaybeYield()
                end
            end

            table.sort(candidates, function(a, b)
                if a.exact ~= b.exact then return a.exact > b.exact end
                if a.pref ~= b.pref then return a.pref > b.pref end
                if a.ts ~= b.ts then return a.ts > b.ts end
                if a.rec.name ~= b.rec.name then return a.rec.name < b.rec.name end
                return a.rec.dbKey < b.rec.dbKey
            end)

            local take = math.min(#candidates, cap)
            local matches = {}
            for i = 1, take do
                local c = candidates[i]
                local row = self:BuildLookupRow(c.rec.dbKey, c.entry, adb)
                if row then matches[#matches + 1] = row end
            end
            callback(matches, totalMatched)
        end

        if AS.USE_ASYNC and not coroutine.running() then
            AS:RunAsync("lookup_search", runScan)
        else
            runScan()
        end
    end

    self:EnsureSearchIndexAsync(function(done, total)
        if onProgress then pcall(onProgress, done, total, "index") end
    end, scanIndex)
end

function Bridge:GetItemHistorySummary(dbKey)
    if type(dbKey) ~= "string" then return nil end
    local Auc = AS.GetAuctionator()
    local adb = Auc and Auc.Database
    local rawDb = adb and adb.db
    local entry = rawDb and rawDb[dbKey]
    if type(entry) ~= "table" then return nil end

    local row = self:BuildLookupRow(dbKey, entry, adb)
    if not row then return nil end

    local history = {}
    if adb.GetPriceHistory then
        local okH, resH = pcall(adb.GetPriceHistory, adb, dbKey)
        if okH and type(resH) == "table" then
            history = resH
        end
    end
    if #history == 0 and type(entry.h) == "table" then
        local days = {}
        for dayKey in pairs(entry.h) do
            local dn = tonumber(dayKey)
            if dn then days[#days + 1] = dn end
        end
        table.sort(days, function(a, b) return a > b end)
        local day0 = (Auc.Constants and Auc.Constants.SCAN_DAY_0) or 0
        for i = 1, #days do
            local dn = days[i]
            local dk = tostring(dn)
            local hi = entry.h[dk]
            local lo = (type(entry.l) == "table" and entry.l[dk]) or hi
            local av = type(entry.a) == "table" and entry.a[dk] or nil
            history[#history + 1] = {
                date = date("%d %b", dn * 86400 + day0),
                rawDay = dn,
                minSeen = lo,
                maxSeen = hi,
                available = av,
            }
        end
    end

    local allMin, allMax = nil, nil
    for i = 1, #history do
        local h = history[i]
        local lo = tonumber(h.minSeen) or tonumber(h.maxSeen) or 0
        local hi = tonumber(h.maxSeen) or lo
        if lo > 0 and (not allMin or lo < allMin) then allMin = lo end
        if hi > 0 and (not allMax or hi > allMax) then allMax = hi end
    end
    if not allMin or row.price < allMin then allMin = row.price end
    if not allMax or row.price > allMax then allMax = row.price end

    local mean14 = nil
    if adb.GetMeanPrice then
        local ok14, v14 = pcall(adb.GetMeanPrice, adb, dbKey, 14)
        if ok14 and type(v14) == "number" and v14 > 0 then mean14 = math.floor(v14) end
    end

    row.mean14 = mean14
    row.allMin = allMin
    row.allMax = allMax
    row.history = history
    return row
end

local function ensureAttached()
    if not Bridge.hooked then
        Bridge:Attach()
    elseif not Bridge.overridesHydrated then
        hydrateOverrides()
    end
end

AS:On("PLAYER_LOGIN", ensureAttached)
AS:On("PLAYER_ENTERING_WORLD", ensureAttached)
AS:On("AUCTION_HOUSE_SHOW", ensureAttached)

AS:RegisterCallback("MARKET_READY", hydrateOverrides)
