-- AuctionatorEzSync: core namespace, SavedVariables, event bus, feed, and Forever market key.
local ADDON_NAME, AS = ...
_G.AuctionatorEzSync = AS

AS.name = ADDON_NAME
local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or rawget(_G, "GetAddOnMetadata")
local metaVer = (type(getMeta) == "function") and select(2, pcall(getMeta, ADDON_NAME, "Version")) or nil
AS.version = (type(metaVer) == "string" and metaVer ~= "" and not metaVer:find("@", 1, true)) and metaVer or "0.8.3"
AS.TEX_MINIMAP_ICON = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\MinimapIcon"
AS.TEX_GLOBE_ICON = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\GlobeCoin"
AS.MAX_AGE_SECONDS = 6 * 3600
AS.FRAME_BUDGET_MS = 3.0
local profFn = rawget(_G, "debugprofilestop")
AS.USE_ASYNC = (type(profFn) == "function")

function AS.ProfNow()
    local fn = rawget(_G, "debugprofilestop")
    if type(fn) == "function" then
        return fn()
    end
    return (GetTime and GetTime() * 1000) or (time() * 1000)
end

local activeBudget = nil

function AS.MaybeYield()
    if activeBudget and AS.USE_ASYNC and coroutine.running() and AS.ProfNow() >= activeBudget then
        activeBudget = coroutine.yield()
    end
end

-- Iterative bottom-up merge sort that yields cleanly inside frame-budgeted coroutines.
function AS.SortAsync(list, cmp)
    local n = #list
    if n <= 1 then return end
    if not (AS.USE_ASYNC and coroutine.running() and n > 512) then
        table.sort(list, cmp)
        return
    end
    local tmp = {}
    local width = 1
    local ops = 0
    local src, dst = list, tmp
    while width < n do
        local i = 1
        while i <= n do
            local left = i
            local mid = i + width - 1
            if mid > n then mid = n end
            local right = i + width * 2 - 1
            if right > n then right = n end
            local l, r, k = left, mid + 1, left
            while l <= mid and r <= right do
                if cmp(src[r], src[l]) then
                    dst[k] = src[r]
                    r = r + 1
                else
                    dst[k] = src[l]
                    l = l + 1
                end
                k = k + 1
                ops = ops + 1
                if ops >= 512 then
                    ops = 0
                    AS.MaybeYield()
                end
            end
            while l <= mid do
                dst[k] = src[l]
                l = l + 1
                k = k + 1
            end
            while r <= right do
                dst[k] = src[r]
                r = r + 1
                k = k + 1
            end
            i = i + width * 2
        end
        src, dst = dst, src
        width = width * 2
    end
    if src ~= list then
        for i = 1, n do list[i] = src[i] end
    end
end

local asyncJobs = {}
local asyncFrame = CreateFrame("Frame")
asyncFrame:Hide()

function AS:StepAsync(budgetMs)
    local budgetEnd = AS.ProfNow() + (budgetMs or self.FRAME_BUDGET_MS)
    while #asyncJobs > 0 do
        local job = asyncJobs[1]
        activeBudget = budgetEnd
        local ok, err = coroutine.resume(job.co, budgetEnd)
        activeBudget = nil
        if not ok then
            if asyncJobs[1] == job then table.remove(asyncJobs, 1) end
            if self.Bridge then self.Bridge.injecting = false end
            AS:Debug("async " .. tostring(job.key) .. ": " .. tostring(err))
        elseif coroutine.status(job.co) == "dead" then
            if asyncJobs[1] == job then table.remove(asyncJobs, 1) end
        else
            break
        end
        if AS.ProfNow() >= budgetEnd then break end
    end
    if #asyncJobs == 0 then
        asyncFrame:Hide()
    end
    return #asyncJobs
end

asyncFrame:SetScript("OnUpdate", function()
    AS:StepAsync(AS.FRAME_BUDGET_MS)
end)

function AS:RunAsync(key, fn)
    if not self.USE_ASYNC then
        local ok, err = pcall(fn, 1e18)
        if not ok then AS:Debug("sync " .. tostring(key) .. ": " .. tostring(err)) end
        return
    end
    if key then
        for i = #asyncJobs, 1, -1 do
            if asyncJobs[i].key == key then
                table.remove(asyncJobs, i)
            end
        end
    end
    local co = coroutine.create(fn)
    asyncJobs[#asyncJobs + 1] = { key = key, co = co }
    asyncFrame:Show()
end

function AS:HasAsyncJob(key)
    for i = 1, #asyncJobs do
        if asyncJobs[i].key == key then return true end
    end
    return false
end

local _, _, _, tocVersion = GetBuildInfo()
AS.toc = tocVersion or 0
AS.isForever = type(tocVersion) == "number" and tocVersion >= 16000 and tocVersion < 17000
AS.atNeutralAH = false
AS.atAuctionHouse = false
AS.ahClosedAt = 0

AS.defaults = {
    settings = {
        mode = "auto",        -- "auto" (BNet->Realm->Guild) | "bnet" | "guild" | "off"
        showMinimap = true,
        minimapAngle = 208,
        minimap = { hide = false },
        showAHBadge = true,
        preciseTooltipAge = true,
        chatSyncAlerts = false,
        debug = false,
        uiPos = nil,          -- { point, relPoint, x, y }
        uiSize = nil,         -- { w, h }
        uiScale = 1.0,        -- 0.70..1.50
    },
    seenWelcome100 = false,
    muted = {},
    metricsByMarket = {},
}

local function newMetricsBucket()
    return {
        totalItemsSent = 0,
        totalItemsRecv = 0,
        totalPacketsSent = 0,
        totalPacketsRecv = 0,
        localFullScans = 0,
        lastLocalScanAt = 0,
        lastSyncAt = 0,
        dbBaselineTs = 0,     -- true AH scan timestamp of bulk Auctionator.Database.db entries
        dbBaselineOwn = false,-- true if dbBaselineTs came from our own local full scan
        dbBaselineItems = 0,  -- unique item count from the full scan at dbBaselineTs
        scanOverrides = {},   -- bounded dbKey -> scanMin for items newer than dbBaselineTs
        lastScan = nil,       -- { ts, items, packets, enc }
        lastRecv = nil,       -- { ts, sender, applied, total, bytes, enc }
    }
end

function AS:Metrics()
    if not self.db then return nil end
    if type(self.db.metricsByMarket) ~= "table" then self.db.metricsByMarket = {} end
    local key = self.marketKey or self:MarketKey()
    if not self.db.migratedMetrics then
        self.db.migratedMetrics = true
        if type(self.db.metrics) == "table" and not self.db.metricsByMarket[key] then
            local old = self.db.metrics
            self.db.metricsByMarket[key] = {
                totalItemsSent = old.totalItemsSent or 0,
                totalItemsRecv = old.totalItemsRecv or 0,
                totalPacketsSent = old.totalPacketsSent or 0,
                totalPacketsRecv = old.totalPacketsRecv or 0,
                localFullScans = old.localFullScans or 0,
                lastLocalScanAt = old.lastLocalScanAt or 0,
                lastSyncAt = old.lastSyncAt or (old.lastRecv and old.lastRecv.ts) or 0,
                dbBaselineTs = old.dbBaselineTs or old.lastLocalScanAt or 0,
                dbBaselineOwn = (old.dbBaselineOwn == true) or ((old.lastLocalScanAt or 0) > 0),
                dbBaselineItems = old.dbBaselineItems or (old.lastScan and old.lastScan.items) or 0,
                scanOverrides = {},
                lastScan = old.lastScan,
                lastRecv = old.lastRecv,
            }
        end
    end
    local bucket = self.db.metricsByMarket[key]
    if type(bucket) ~= "table" then
        bucket = newMetricsBucket()
        self.db.metricsByMarket[key] = bucket
    end
    if bucket.dbBaselineTs == nil then
        bucket.dbBaselineTs = bucket.lastLocalScanAt or 0
        bucket.dbBaselineOwn = (bucket.lastLocalScanAt or 0) > 0
    end
    if bucket.dbBaselineItems == nil then
        local ls = bucket.lastScan ---@type { items?: number }|nil
        bucket.dbBaselineItems = (type(ls) == "table" and ls.items) or 0
    end
    if type(bucket.scanOverrides) ~= "table" then
        bucket.scanOverrides = {}
    end
    return bucket
end

function AS:LastSyncAt()
    local latest = 0
    local t = self.Transport
    if t and t.recentSyncs and t.recentSyncs[1] and t.recentSyncs[1].ts then
        latest = math.max(latest, t.recentSyncs[1].ts)
    end
    local m = self:Metrics()
    if m then
        if (m.lastSyncAt or 0) > latest then latest = m.lastSyncAt end
        local lr = m.lastRecv
        if type(lr) == "table" and (lr.ts or 0) > latest then latest = lr.ts end
    end
    return latest > 0 and latest or nil
end

function AS.GetAuctionatorLastFullScan()
    local Auc = AS.GetAuctionator()
    local ss = Auc and Auc.SavedState
    if type(ss) ~= "table" then return nil end
    local best = math.max(
        tonumber(ss.TimeOfLastReplicateScan) or 0,
        tonumber(ss.TimeOfLastGetAllScan) or 0,
        tonumber(ss.TimeOfLastBrowseScan) or 0,
        tonumber(ss.TimeOfBrowseScan) or 0
    )
    return best > 0 and best or nil
end

function AS:ReconcileFullScanBaseline()
    local m = self:Metrics()
    if not m then return end
    m.lastBulkPeerTs = nil
    local Auc = AS.GetAuctionator()
    local ss = Auc and Auc.SavedState
    if type(ss) ~= "table" then return end
    local aucScan = AS.GetAuctionatorLastFullScan()
    if aucScan then
        if (m.lastLocalScanAt or 0) > aucScan + 900 then
            m.lastLocalScanAt = aucScan
            if m.dbBaselineOwn == true and (m.dbBaselineTs or 0) > aucScan + 900 then
                m.dbBaselineTs = aucScan
                m.dbBaselineItems = 0
            end
            local ls = m.lastScan
            if type(ls) == "table" and (ls.ts or 0) > aucScan + 900 then
                m.lastScan = nil
            end
        end
    else
        if (m.lastLocalScanAt or 0) > 0 then
            m.lastLocalScanAt = 0
            if m.dbBaselineOwn == true then
                m.dbBaselineTs = 0
                m.dbBaselineOwn = false
                m.dbBaselineItems = 0
            end
            m.lastScan = nil
        end
    end
end

function AS:FullScanBaselineAt()
    self:ReconcileFullScanBaseline()
    local m = self:Metrics()
    if not m then return nil, false, 0 end
    local localTs = m.lastLocalScanAt or 0
    local baseTs = m.dbBaselineTs or 0
    local best = math.max(localTs, baseTs)
    if best <= 0 then
        return nil, false, 0
    end
    local isOwn = (localTs >= best and localTs > 0) or (m.dbBaselineOwn == true and baseTs >= best and baseTs > 0)
    local items = m.dbBaselineItems or 0
    local ls = m.lastScan
    if items <= 0 and isOwn and type(ls) == "table" then
        items = ls.items or 0
    end
    return best, isOwn, items
end

-- Unified Database Validity state shared by AH badge, top UI ribbon pill, minimap button, and KPI card.
function AS:DatabaseValidityInfo()
    local baseTs, isOwn, baseItems = self:FullScanBaselineAt()
    local curMode = (self.db and self.db.settings and self.db.settings.mode) or "auto"
    local t = time()
    if self:IsNeutralAH() then
        return "paused", 1.0, 0.72, 0.25, "EzSync: Paused (Neutral AH)", "Paused", "Neutral Auction House", baseTs, isOwn, baseItems
    elseif curMode == "off" then
        return "off", 0.60, 0.58, 0.54, "EzSync: Off", "Off", "Sharing turned off", baseTs, isOwn, baseItems
    elseif baseTs and (t - baseTs) < 7200 then
        local age = AS.FmtPreciseAge(baseTs) or "just now"
        local src = isOwn and "Your scan" or "Synced"
        return "fresh", 0.34, 0.92, 0.54, "EzSync DB: " .. age, "Fresh", age .. " (" .. src .. ")", baseTs, isOwn, baseItems
    elseif baseTs and (t - baseTs) <= AS.MAX_AGE_SECONDS then
        local age = AS.FmtPreciseAge(baseTs) or AS.RelAge(baseTs, true)
        local src = isOwn and "Your scan" or "Synced"
        return "aging", 1.0, 0.80, 0.28, "EzSync DB: " .. age, "Aging", age .. " (" .. src .. ")", baseTs, isOwn, baseItems
    elseif baseTs then
        local age = AS.RelAge(baseTs, true)
        local src = isOwn and "Your scan" or "Synced"
        return "stale", 1.0, 0.48, 0.34, "EzSync DB: " .. age, "Stale", age .. " (" .. src .. ")", baseTs, isOwn, baseItems
    end
    return "none", 1.0, 0.48, 0.34, "EzSync DB: No scan", "No Scan", "Run scan or sync", nil, false, 0
end

---------------------------------------------------------------------------
-- Event dispatcher & internal pub/sub bus
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local listeners = {}

function AS:On(event, fn)
    if not listeners[event] then
        listeners[event] = {}
        pcall(eventFrame.RegisterEvent, eventFrame, event)
    end
    listeners[event][#listeners[event] + 1] = fn
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = listeners[event]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then AS:Debug(event .. ": " .. tostring(err)) end
    end
end)

local callbacks = {}

function AS:RegisterCallback(name, fn)
    if not callbacks[name] then callbacks[name] = {} end
    callbacks[name][#callbacks[name] + 1] = fn
end

function AS:Fire(name, ...)
    local list = callbacks[name]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then AS:Debug(name .. ": " .. tostring(err)) end
    end
end

---------------------------------------------------------------------------
-- Printing, debug log, and live UI activity feed
---------------------------------------------------------------------------
local CHAT_PREFIX = "|cff3cc9baAuctionator EzSync|r: "

function AS:Print(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[i] = tostring((select(i, ...)))
    end
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(CHAT_PREFIX .. table.concat(parts, " "))
    end
end

AS.feed = {}
AS.MAX_FEED = 60

function AS:LogFeed(msg, kind)
    local entry = {
        ts = time(),
        clock = date("%H:%M:%S"),
        text = tostring(msg),
        kind = kind or "info", -- "info" | "tx" | "rx" | "warn" | "peer"
    }
    table.insert(self.feed, 1, entry)
    while #self.feed > self.MAX_FEED do
        table.remove(self.feed)
    end
    self:Fire("FEED_UPDATED")
end

function AS:Debug(msg)
    if self.db and self.db.settings and self.db.settings.debug then
        self:Print("|cff888888" .. tostring(msg) .. "|r")
    end
end

function AS.IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

local function applyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then target[k] = {} end
            applyDefaults(target[k], v)
        elseif target[k] == nil then
            target[k] = v
        end
    end
end

---------------------------------------------------------------------------
-- Clean-room Forever market identity & FNV-1a 4-char tag
---------------------------------------------------------------------------
function AS.GetAuctionator()
    return rawget(_G, "Auctionator")
end

function AS.FmtCount(n)
    n = math.floor(n or 0)
    if n >= 1000 then
        return (string.format("%.1fk", n / 1000):gsub("%.0k", "k"))
    end
    return tostring(n)
end

function AS.RelAge(ts, verbose)
    local d = math.max(0, time() - (ts or 0))
    if d < 5 then return verbose and "just now" or "now" end
    local s
    if d < 60 then
        s = d .. "s"
    elseif d < 3600 then
        s = math.floor(d / 60) .. "m"
    else
        s = math.floor(d / 3600) .. "h"
    end
    return verbose and (s .. " ago") or s
end

function AS.FmtPreciseAge(ts)
    if type(ts) ~= "number" or ts <= 0 then return nil end
    local d = math.max(0, time() - ts)
    if d >= 86400 then return nil end
    if d < 15 then return "just now" end
    if d < 60 then return "< 1m ago" end
    if d < 3600 then
        return math.floor(d / 60) .. "m ago"
    end
    local h = math.floor(d / 3600)
    local mins = math.floor((d % 3600) / 60)
    if mins > 0 then
        return h .. "h " .. mins .. "m ago"
    end
    return h .. "h ago"
end

function AS.ClockText(ts, withSec)
    if not ts or ts <= 0 then return "–" end
    return date(withSec and "%H:%M:%S" or "%H:%M", ts)
end

local function safeCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, val = pcall(fn, ...)
    if not ok or AS.IsSecret(val) then return nil end
    return val
end

function AS:PlayerName()
    local name, surname = UnitName("player")
    if AS.IsSecret(name) or type(name) ~= "string" or name == "" then return "You" end
    if type(surname) == "string" and surname ~= "" and not AS.IsSecret(surname) then
        local regUnique = rawget(_G, "RegionalUniqueNamesEnabled")
        if (type(regUnique) == "function" and regUnique()) or self.isForever then
            local consts = rawget(_G, "Constants")
            local sep = consts and consts.CharacterNameSeparatorConsts
                and consts.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
            return name .. sep .. surname
        end
    end
    return name
end

local function fallbackRuleset()
    if C_GameRules and C_GameRules.IsGameRuleActive and Enum and Enum.GameRule then
        local active = C_GameRules.IsGameRuleActive
        local gr = Enum.GameRule
        local pvpRule = rawget(gr, "PvPRuleset")
        local rpRule = rawget(gr, "RPRuleset")
        local hcRule = rawget(gr, "HardcoreRuleset")
        local pvp = pvpRule and active(pvpRule)
        local rp = rpRule and active(rpRule)
        local hc = hcRule and active(hcRule)
        if pvp and rp then return "RPPvP" end
        if pvp then return "PvP" end
        if rp then return "RP" end
        if hc then return "HC" end
        return "PvE"
    end
    return safeCall(GetNormalizedRealmName) or safeCall(GetRealmName) or "Realm"
end

function AS:MarketKey()
    if self.marketKey then return self.marketKey end
    local region = tostring(safeCall(GetCurrentRegion) or 0)
    local Auc = AS.GetAuctionator()
    if Auc and Auc.Variables and type(Auc.Variables.GetConnectedRealmRoot) == "function" then
        local ok, root = pcall(Auc.Variables.GetConnectedRealmRoot)
        if ok and type(root) == "string" and root ~= "" and not AS.IsSecret(root) then
            return region .. ":" .. root
        end
    end
    local faction = safeCall(UnitFactionGroup, "player") or "Neutral"
    if type(faction) ~= "string" or faction == "" then faction = "Neutral" end
    if self.isForever then
        return region .. ":" .. fallbackRuleset() .. " " .. faction
    end
    local realm = safeCall(GetNormalizedRealmName) or safeCall(GetRealmName) or "Realm"
    return region .. ":" .. realm .. " " .. faction
end

-- Pure Lua 5.1 8-bit XOR for FNV-1a hashing (no bit library required).
local function bxorByte(a, b)
    local res, bitVal = 0, 1
    while a > 0 or b > 0 do
        local ra, rb = a % 2, b % 2
        if ra ~= rb then res = res + bitVal end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        bitVal = bitVal * 2
    end
    return res
end

local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local function padB36(n, width)
    n = math.floor(n or 0)
    if n < 0 then n = 0 end
    local s = ""
    while n > 0 do
        local r = n % 36
        s = B36:sub(r + 1, r + 1) .. s
        n = math.floor(n / 36)
    end
    while #s < width do s = "0" .. s end
    return s
end

-- FNV-1a reduced mod 36^4 (1679616); stays well within 53-bit Lua doubles.
function AS.HashTag(key)
    key = tostring(key or "")
    local h = 2166136261 % 1679616
    for i = 1, #key do
        local lo = h % 256
        h = (h - lo) + bxorByte(lo, key:byte(i))
        h = (h * 16777619) % 1679616
    end
    return padB36(h, 4)
end

function AS:MarketTag()
    if not self.marketTag then
        self.marketTag = AS.HashTag(self:MarketKey())
    end
    return self.marketTag
end

---------------------------------------------------------------------------
-- Standalone Neutral AH (Blackwater) pause guard
---------------------------------------------------------------------------
local NEUTRAL_MAPS = {
    [1434] = true, -- Stranglethorn Vale (Booty Bay)
    [1446] = true, -- Tanaris (Gadgetzan)
    [1452] = true, -- Winterspring (Everlook)
}
local NEUTRAL_ZONES = {
    ["Booty Bay"] = true,
    ["Gadgetzan"] = true,
    ["Everlook"] = true,
    ["Stranglethorn Vale"] = true,
    ["Tanaris"] = true,
    ["Winterspring"] = true,
}

local function checkNeutralAH()
    if not AS.isForever then return false end
    local npcFaction = safeCall(UnitFactionGroup, "npc")
    local npcIsNeutral = (npcFaction == nil or npcFaction == "" or npcFaction == "Neutral")
    if not npcIsNeutral then return false end

    local mapID = C_Map and safeCall(C_Map.GetBestMapForUnit, "player") or nil
    if mapID and NEUTRAL_MAPS[mapID] then return true end

    local zone = safeCall(GetRealZoneText) or safeCall(GetZoneText)
    local subzone = safeCall(GetSubZoneText)
    if (type(zone) == "string" and NEUTRAL_ZONES[zone])
        or (type(subzone) == "string" and NEUTRAL_ZONES[subzone]) then
        return true
    end
    return false
end

function AS:IsAtAuctionHouse()
    if self.atAuctionHouse == true then return true end
    local ahFrame = rawget(_G, "AuctionHouseFrame")
    if ahFrame and ahFrame.IsShown and ahFrame:IsShown() then return true end
    if (self.ahClosedAt or 0) > 0 and (time() - self.ahClosedAt) <= 15 then return true end
    if self.Bridge and self.Bridge.fullScanActive == true then return true end
    return false
end

function AS:IsNeutralAH()
    return self.isForever and self.atNeutralAH == true
end

local function onAHOpen()
    AS.atAuctionHouse = true
    AS.ahClosedAt = 0
    local was = AS.atNeutralAH
    AS.atNeutralAH = checkNeutralAH()
    if AS.atNeutralAH then
        AS:LogFeed("Paused at Neutral Auction House.", "warn")
    end
    if was ~= AS.atNeutralAH then
        AS:Fire("HOUSE_CHANGED", AS.atNeutralAH)
    end
end

local function onAHClose()
    AS.atAuctionHouse = false
    AS.ahClosedAt = time()
    if AS.atNeutralAH then
        AS.atNeutralAH = false
        AS:LogFeed("Resumed after leaving Neutral Auction House.", "info")
        AS:Fire("HOUSE_CHANGED", false)
    end
end

AS:On("AUCTION_HOUSE_SHOW", onAHOpen)
AS:On("AUCTION_HOUSE_CLOSED", onAHClose)

AS:On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(iType)
    local pit = Enum and rawget(Enum, "PlayerInteractionType")
    if pit and iType == pit.Auctioneer then
        onAHOpen()
    end
end)

AS:On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(iType)
    local pit = Enum and rawget(Enum, "PlayerInteractionType")
    if pit and iType == pit.Auctioneer then
        onAHClose()
    end
end)

---------------------------------------------------------------------------
-- Initialization
---------------------------------------------------------------------------
AS:On("ADDON_LOADED", function(name)
    if name ~= ADDON_NAME then return end
    AuctionatorEzSyncDB = AuctionatorEzSyncDB or {}
    applyDefaults(AuctionatorEzSyncDB, AS.defaults)
    if not AuctionatorEzSyncDB.migratedAuto then
        if AuctionatorEzSyncDB.settings and AuctionatorEzSyncDB.settings.mode == "realm" then
            AuctionatorEzSyncDB.settings.mode = "auto"
        end
        AuctionatorEzSyncDB.migratedAuto = true
    end
    AS.db = AuctionatorEzSyncDB
    AS:Fire("DB_READY")
end)

AS:On("PLAYER_LOGIN", function()
    AS.marketKey = nil
    AS.marketTag = nil
    AS.marketKey = AS:MarketKey()
    AS.marketTag = AS.HashTag(AS.marketKey)
    AS:ReconcileFullScanBaseline()
    AS:LogFeed("Connected on " .. AS.marketKey .. ".", "info")
    AS:Fire("MARKET_READY")
end)

---------------------------------------------------------------------------
-- Addon compartment & slash commands
---------------------------------------------------------------------------
function AuctionatorEzSync_OnCompartmentClick()
    if AS.UI and AS.UI.Toggle then AS.UI:Toggle() end
end

SLASH_AUCTIONATOREZSYNC1 = "/ezsync"
SLASH_AUCTIONATOREZSYNC2 = "/aez"

SlashCmdList.AUCTIONATOREZSYNC = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, arg = msg:match("^(%S+)%s*(.*)$")
    if not cmd or cmd == "" or cmd == "ui" or cmd == "show" then
        if AS.UI and AS.UI.Toggle then AS.UI:Toggle() end
        return
    end

    if cmd == "map" or cmd == "web" then
        if AS.UI and AS.UI.Show then
            AS.UI:Show()
            if AS.UI.SelectTab then AS.UI:SelectTab("map") end
        end
        return
    end

    if cmd == "live" or cmd == "feed" then
        if AS.UI and AS.UI.Show then
            AS.UI:Show()
            if AS.UI.SelectTab then AS.UI:SelectTab("live") end
        end
        return
    end

    if cmd == "kpi" or cmd == "stats" then
        if AS.UI and AS.UI.Show then
            AS.UI:Show()
            if AS.UI.SelectTab then AS.UI:SelectTab("kpi") end
        end
        return
    end

    if cmd == "lookup" or cmd == "search" or cmd == "find" then
        if AS.UI and AS.UI.Show then
            AS.UI:Show()
            if AS.UI.SelectTab then AS.UI:SelectTab("lookup") end
            if arg and arg ~= "" and AS.UI.SetLookupQuery then
                AS.UI:SetLookupQuery(arg)
            end
        end
        return
    end

    if cmd == "options" or cmd == "config" or cmd == "settings" then
        if AS.UI and AS.UI.OpenOptions then
            AS.UI:OpenOptions()
        end
        return
    end

    if cmd == "help" or cmd == "guide" or cmd == "walkthrough" then
        if AS.UI and AS.UI.ShowWelcome then
            AS.UI:ShowWelcome(true)
        end
        return
    end

    if cmd == "scale" then
        local num = tonumber(arg)
        if num and num >= 0.7 and num <= 1.5 then
            if AS.UI and AS.UI.SetWindowScale then
                AS.UI:SetWindowScale(num)
            else
                AS.db.settings.uiScale = num
            end
            AS:Print(string.format("Window scale set to %d%%.", math.floor(num * 100 + 0.5)))
        else
            AS:Print("Usage: /ezsync scale <0.7 - 1.5>")
        end
        return
    end

    if cmd == "resetui" then
        if AS.UI and AS.UI.ResetLayout then
            AS.UI:ResetLayout()
            AS:Print("Window position, size, and scale reset.")
        end
        return
    end

    if cmd == "status" then
        local t = AS.Transport
        local s = AS.db and AS.db.settings or {}
        AS:Print(string.format("v%s | market=%s [%s] | mode=%s | enc=%s | neutralAH=%s",
            AS.version, tostring(AS.marketKey or "?"), tostring(AS.marketTag or "?"),
            tostring(s.mode),
            tostring(t and t.activeEncoding or "?"),
            tostring(AS:IsNeutralAH())))
        if t and t.Report then t:Report() end
    elseif cmd == "share" then
        if arg == "realm" then arg = "auto" end
        if arg == "auto" or arg == "bnet" or arg == "guild" or arg == "off" then
            AS.db.settings.mode = arg
            AS:LogFeed("Share mode set to " .. arg, "info")
            AS:Fire("SETTINGS_CHANGED")
        else
            AS:Print("Usage: /ezsync share [auto|bnet|guild|off]")
        end
    elseif cmd == "sync" then
        if AS.Transport and AS.Transport.RequestSync then
            local ok, why = AS.Transport:RequestSync()
            if not ok then AS:Print("Sync skipped: " .. tostring(why)) end
        end
    elseif cmd == "push" then
        if AS.Transport and AS.Transport.PushLocalSnapshot then
            local n, pkts = AS.Transport:PushLocalSnapshot()
            if n == nil then
                AS:Print("Preparing price snapshot to share...")
            else
                AS:Print(string.format("Queued %d items in %d packets.", n or 0, pkts or 0))
            end
        end
    elseif cmd == "export" then
        if AS.UI and AS.UI.ShowExport then
            AS.UI:ShowExport()
        elseif AS.Bridge and AS.Codec then
            local recs = AS.Bridge:CollectSnapshot(0, nil, { todayOnly = true })
            local code = AS.Codec.ExportSnapshot(recs)
            AS:Print(string.format("Exported %d items (%d chars).", #recs, #code))
        end
    elseif cmd == "debug" then
        AS.db.settings.debug = not AS.db.settings.debug
        AS:Print("Debug " .. (AS.db.settings.debug and "on" or "off"))
    else
        AS:Print("Commands: /ezsync | map | live | kpi | lookup [item] | options | help | resetui | status | share [auto|bnet|guild|off] | sync | push | export | debug")
    end
end
