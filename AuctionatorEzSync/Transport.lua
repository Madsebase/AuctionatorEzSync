-- AuctionatorEzSync: clean-room P2P transport, silent channel hiding, presence, and safety guards.
local _, AS = ...
local Codec = AS.Codec

local Transport = {
    PREFIX = "AucEzSync",
    CHANNELS = { "AucEzSync1", "AucEzSync2" },
    PASSWORD = "aucezs",
    CHANNEL_BPS = 780,       -- ChatThrottleLib-grade sustained bytes/sec (CTL uses 800)
    CHANNEL_BURST_BYTES = 3600, -- CTL uses 4000 bytes (~12 full 254B packets)
    MSG_OVERHEAD = 40,       -- CTL per-message protocol overhead
    MIN_FPS = 20,            -- halve rate and suppress burst below 20 FPS
    BNET_BURST = 3,
    BNET_RATE = 1.0,         -- 1 msg/s sustained on 4KB BNet Turbo Pipe
    PACE_FLOOR = 0.35,
    OUTLIER_FACTOR = 4.0,    -- requires 2 distinct peers
    MISMATCH_FACTOR = 2.5,
    MISMATCH_LIMIT = 5,
    MISMATCH_WINDOW = 3600,
    MUTE_SECONDS = 86400,    -- 24h mute
    PRESENCE_EVERY = 180,
    PEER_TTL = 360,          -- consider peer online for 6 min
    RELAY_FRESH_TTL = 90,    -- only count peers seen within 90s for parallel S1 slice split
    DIGEST_SLICES = 32,
    AUTO_SYNC_EVERY = 300,
    AUTO_SYNC_COOLDOWN = 60,
    S1_REPEAT_TTL = 1800,
    BNET_DISCOVERY_EVERY = 900,
    PROBE_BYTES = string.char(0x80, 0xFF, 0x01, 0x7F, 0xFD),
    activeEncoding = "ascii",
    channelIndex = 0,
    channelName = nil,
    channelID = nil,
    channelBlocked = false,
    peers = {},              -- sender -> { name, version, enc, items, shared, lastSeen, lastDataAt, bnetID, via }
    bnetPeers = {},          -- gameAccountID -> { name, lastSeen }
    recentSyncs = {},        -- newest first, max 10: { dir, peer, items, via, ts }
    stats = {
        sent = 0,
        received = 0,
        pricePktsSent = 0,
        pricePktsRecv = 0,
        itemsSent = 0,
        applied = 0,
        droppedOutlier = 0,
        muted = 0,
        probesPassed = 0,
        probesFailed = 0,
    },
}
AS.Transport = Transport

local queue = {}
local bnetQueue = {}
local bnetTokens = Transport.BNET_BURST
local bnetTokenAt = nil
local bnetHoldUntil = 0
local bnetFailStreak = {}  -- gid -> consecutive send failures
local chanFailStreak = 0
local batchTotal = 0
local batchSent = 0
local byteTokens = Transport.CHANNEL_BURST_BYTES
local byteTokenAt = nil
local cleanStreak = 0
local paceScale = 1.0
local holdUntil = 0

local pendingOutliers = {} -- dbKey -> { senders = { [sender] = { price, ts } }, ts }
local peerChecks = {}      -- dbKey -> { sender, price, ts }
local mismatches = {}      -- sender -> { n, bad, at }
local answeredRids = {}    -- rid -> clock
local abortedRids = {}     -- rid -> clock (explicit X1 sync-cancel signals)
local pendingReplies = {}  -- rid -> true
local activeSync = nil     -- { rid, at, targetBNetID }
local probeState = nil     -- { rid, resolved }
local bnetProbes = {}      -- rid -> { gid, passed, timedOut, at }
local lastBNetFullScan = 0
local digestCache = nil    -- { digest, dbVersion, dayKey }
local lastPriceRxAt = 0
local lastAutoSyncAt = {}
local pendingAutoSync = {}
local s1Answered = {}
local s1Requesters = {}    -- rid -> { senderKey = string, at = clock() }
local autoSyncTicker = nil
local singleBuf = {}
local singlePending = false
local presenceTicker = nil
local flushTicker = nil
local inWorld = false
local joinPending = false
local joinAttempt = 0
local autoSwapCount = 0
local zoneJoinScheduled = false
local tryJoinChannel

function Transport:InvalidateDigest()
    digestCache = nil
end

local function now() return time() end
local function clock() return GetTime and GetTime() or time() end

local function recordSync(dir, peer, items, via)
    if not items or items <= 0 then return end
    local t = now()
    local m = AS:Metrics()
    if m then m.lastSyncAt = t end
    local list = Transport.recentSyncs
    local top = list[1]
    if top and top.dir == dir and top.peer == peer and top.via == via and (t - (top.ts or 0)) <= 30 then
        top.items = (top.items or 0) + items
        top.ts = t
        return
    end
    table.insert(list, 1, { dir = dir, peer = peer, items = items, via = via, ts = t })
    while #list > 10 do
        table.remove(list)
    end
end

local function mode()
    local m = AS.db and AS.db.settings and AS.db.settings.mode or "auto"
    if m == "realm" then return "auto" end
    return m
end

local function effectiveEncoding()
    return Transport.activeEncoding
end

local function bnetEncodingFor(gid)
    local bp = gid and Transport.bnetPeers[gid]
    if bp and bp.enc == "8bit" then return "8bit" end
    return "ascii"
end

local function encCharOf(enc)
    return enc == "8bit" and "8" or "a"
end

local function stripRealm(name)
    if type(name) ~= "string" or name == "" or AS.IsSecret(name) then return nil end
    return name:match("^([^%-]+)") or name
end

local function isMe(sender)
    local short = stripRealm(sender)
    if not short then return false end
    local fullMe = AS:PlayerName()
    if type(fullMe) ~= "string" or fullMe == "" or fullMe == "You" then return false end
    local shortLow = short:lower()
    if shortLow == fullMe:lower() then return true end
    -- Fallback when sender omits surname (single-token names on non-Forever clients).
    if not shortLow:find(" ", 1, true) and not fullMe:find(" ", 1, true) then
        local first = UnitName and UnitName("player")
        if type(first) == "string" and not AS.IsSecret(first) and shortLow == first:lower() then
            return true
        end
    end
    return false
end

local function pausedReason()
    if mode() == "off" then return "Off" end
    if AS:IsNeutralAH() then return "Paused: Neutral AH" end
    if InCombatLockdown and InCombatLockdown() then return "Paused: In Combat" end
    if IsInInstance then
        local ok, inInst = pcall(IsInInstance)
        if ok and inInst then return "Paused: In Instance" end
    end
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
        local ok, locked = pcall(C_ChatInfo.InChatMessagingLockdown)
        if ok and locked then return "Paused: Chat Restricted" end
    end
    return nil
end

function Transport:StatusLabel()
    local why = pausedReason()
    if why then return why, "warn" end
    local m = mode()
    local bnetCount = #self:ConfirmedBNetPeerIDs()
    if m == "bnet" then
        if bnetCount > 0 then
            return string.format("Battle.net (%d)", bnetCount), "ok"
        end
        return "Battle.net (waiting for friends)", "warn"
    end
    if m == "guild" then
        if IsInGuild and IsInGuild() then return "Guild", "ok" end
        return "No Guild", "warn"
    end
    -- Auto cascade: Battle.net -> Hidden Channel -> Guild
    local hasChan = (not self.channelBlocked) and self.channelName and self.channelID
    if bnetCount > 0 and hasChan then
        return string.format("Battle.net (%d) + Channel", bnetCount), "ok"
    elseif bnetCount > 0 then
        return string.format("Battle.net (%d direct)", bnetCount), "ok"
    elseif hasChan then
        return "Hidden Channel", "ok"
    elseif IsInGuild and IsInGuild() then
        return "Guild", "ok"
    end
    return "Connecting...", "warn"
end

local function newRid()
    return Codec.B36(math.random(36 ^ 2, 36 ^ 4 - 1))
end

---------------------------------------------------------------------------
-- 24h mute list (anti-poisoning & channel takeover protection)
---------------------------------------------------------------------------
local function mutedTable()
    if not AS.db then return nil end
    AS.db.muted = AS.db.muted or {}
    return AS.db.muted
end

local function normName(name)
    local short = stripRealm(name)
    if not short then return nil end
    return short:gsub("%s", ""):lower()
end

function Transport:Mute(name, why)
    local tbl, k = mutedTable(), normName(name)
    if not tbl or not k then return end
    if not tbl[k] then self.stats.muted = self.stats.muted + 1 end
    tbl[k] = { why = why, at = now() }
    AS:LogFeed("Muted " .. tostring(name) .. " (" .. tostring(why) .. ")", "warn")
    AS:Fire("STATS_UPDATED")
end

function Transport:IsMuted(name)
    local tbl, k = mutedTable(), normName(name)
    if not tbl or not k then return false end
    local e = tbl[k]
    if not e then return false end
    if now() - (e.at or 0) > self.MUTE_SECONDS then
        tbl[k] = nil
        return false
    end
    return true
end

---------------------------------------------------------------------------
-- Anti-poisoning: 4x outlier corroboration + 5-strike mismatch tracker
---------------------------------------------------------------------------
function Transport:CheckPrice(dbKey, price, ts, sender)
    if self:IsMuted(sender) then return false end
    local existing = AS.Bridge and AS.Bridge.localMeta and AS.Bridge.localMeta[dbKey]
    local refPrice = existing and existing.price

    if refPrice and refPrice > 0 then
        local ratio = price > refPrice and (price / refPrice) or (refPrice / price)
        if ratio >= self.OUTLIER_FACTOR then
            local po = pendingOutliers[dbKey]
            if not po or now() - po.ts > 600 then
                po = { senders = {}, ts = now() }
                pendingOutliers[dbKey] = po
            end
            po.senders[sender or "?"] = { price = price, ts = now() }
            local agreed = false
            for sName, entry in pairs(po.senders) do
                if sName ~= (sender or "?") and entry.price and entry.price > 0 then
                    local pairRatio = price > entry.price and (price / entry.price) or (entry.price / price)
                    if pairRatio <= 1.5 then
                        agreed = true
                        break
                    end
                end
            end
            if not agreed then
                self.stats.droppedOutlier = self.stats.droppedOutlier + 1
                return false
            end
            pendingOutliers[dbKey] = nil
        end
    end

    peerChecks[dbKey] = { sender = sender, price = price, ts = ts }
    return true
end

function Transport:OnOwnPrice(dbKey, price, ts)
    local e = peerChecks[dbKey]
    if not e or not e.sender or not price or price <= 0 then return end
    peerChecks[dbKey] = nil
    if math.abs((ts or 0) - (e.ts or 0)) > self.MISMATCH_WINDOW then return end
    local m = mismatches[e.sender]
    if not m or (ts or now()) - (m.at or 0) > self.MISMATCH_WINDOW then
        m = { n = 0, bad = 0, at = ts or now() }
        mismatches[e.sender] = m
    else
        m.at = ts or now()
    end
    m.n = m.n + 1
    if price > e.price * self.MISMATCH_FACTOR or price < e.price / self.MISMATCH_FACTOR then
        m.bad = m.bad + 1
    end
    if m.bad >= self.MISMATCH_LIMIT and m.bad * 2 >= m.n and not self:IsMuted(e.sender) then
        self:Mute(e.sender, "inaccurate prices")
    end
end

local function pruneCaches()
    local c = clock()
    local t = now()
    for rid, at in pairs(answeredRids) do
        if (c - at) > 120 then answeredRids[rid] = nil end
    end
    for rid, at in pairs(abortedRids) do
        if (c - at) > 180 then abortedRids[rid] = nil end
    end
    for rid, entry in pairs(s1Requesters) do
        if (c - entry.at) > 180 then s1Requesters[rid] = nil end
    end
    for k, po in pairs(pendingOutliers) do
        if (t - (po.ts or 0)) > 600 then pendingOutliers[k] = nil end
    end
    for k, pc in pairs(peerChecks) do
        if (t - (pc.ts or 0)) > Transport.MISMATCH_WINDOW then peerChecks[k] = nil end
    end
    for s, m in pairs(mismatches) do
        if (t - (m.at or 0)) > Transport.MISMATCH_WINDOW then mismatches[s] = nil end
    end
    for s, e in pairs(s1Answered) do
        if (t - (e.at or 0)) > Transport.S1_REPEAT_TTL then s1Answered[s] = nil end
    end
    for rid, pr in pairs(bnetProbes) do
        if (t - (pr.at or 0)) > 60 then bnetProbes[rid] = nil end
    end
end
---------------------------------------------------------------------------
local function hideChannelFromChat(chanName)
    if not chanName or not ChatFrame_RemoveChannel then return end
    local maxWin = NUM_CHAT_WINDOWS or 10
    for i = 1, maxWin do
        local cf = rawget(_G, "ChatFrame" .. i)
        if cf then
            pcall(ChatFrame_RemoveChannel, cf, chanName)
        end
    end
end

local function resolveChannelID(name)
    if not name or not GetChannelName then return nil end
    local id, resolvedName, instanceID = GetChannelName(name)
    if AS.IsSecret(id) or AS.IsSecret(resolvedName) or AS.IsSecret(instanceID) then return nil end
    if type(id) ~= "number" or id <= 0 then return nil end
    -- Refuse Blizzard zone channels (General, Trade, LocalDefense, etc.) where instanceID > 0.
    if type(instanceID) == "number" and instanceID > 0 then return nil end
    -- Verify the slot still belongs to our custom channel name after reordering.
    if type(resolvedName) == "string" and resolvedName ~= "" and resolvedName:lower() ~= name:lower() then
        return nil
    end
    return id
end

local function findMaxZoneSlot()
    if not GetChannelName then return 0 end
    local maxZone = 0
    for i = 1, 10 do
        local id, rName, instID = GetChannelName(i)
        if not (AS.IsSecret(id) or AS.IsSecret(rName) or AS.IsSecret(instID)) then
            if type(id) == "number" and id > 0 and type(instID) == "number" and instID > 0 then
                maxZone = i
            end
        end
    end
    return maxZone
end

local function ensureChannelBelowZoneChannels()
    if not Transport.channelName or autoSwapCount >= 2 then return end
    if not (C_ChatInfo and C_ChatInfo.SwapChatChannelsByChannelIndex) then return end
    if InCombatLockdown and InCombatLockdown() then return end
    if C_ChatInfo.InChatMessagingLockdown then
        local ok, locked = pcall(C_ChatInfo.InChatMessagingLockdown)
        if ok and locked then return end
    end
    local mySlot = resolveChannelID(Transport.channelName)
    local maxZone = findMaxZoneSlot()
    if mySlot and maxZone > 0 and mySlot < maxZone then
        autoSwapCount = autoSwapCount + 1
        for slot = mySlot, maxZone - 1 do
            pcall(C_ChatInfo.SwapChatChannelsByChannelIndex, slot, slot + 1)
        end
        Transport.channelID = resolveChannelID(Transport.channelName)
        hideChannelFromChat(Transport.channelName)
        AS:Fire("STATS_UPDATED")
    end
end

tryJoinChannel = function()
    zoneJoinScheduled = false
    if mode() ~= "auto" or Transport.channelBlocked or Transport.channelID then
        joinPending = false
        return
    end
    if findMaxZoneSlot() > 0 or (not inWorld) or joinAttempt >= 4 then
        joinPending = false
        Transport:JoinChannel(false)
        ensureChannelBelowZoneChannels()
        return
    end
    joinAttempt = joinAttempt + 1
    if C_Timer and C_Timer.After then
        C_Timer.After(2.5, tryJoinChannel)
    else
        joinPending = false
        Transport:JoinChannel(false)
    end
end

function Transport:JoinChannel(sameName)
    if mode() ~= "auto" or self.channelBlocked then return end
    if not sameName or self.channelIndex == 0 then
        self.channelIndex = self.channelIndex + 1
    end
    local name = self.CHANNELS[self.channelIndex]
    if not name then
        self.channelIndex = 0
        self.channelName = nil
        self.channelID = nil
        AS:LogFeed("All hidden channels exhausted – retrying in 5 min (Guild fallback active if available).", "warn")
        if C_Timer and C_Timer.After then
            C_Timer.After(300, function()
                if mode() == "auto" and not Transport.channelBlocked and not Transport.channelID then
                    Transport:JoinChannel(false)
                end
            end)
        end
        AS:Fire("STATS_UPDATED")
        return
    end
    self.channelName = name
    local join = JoinTemporaryChannel or JoinChannelByName
    if join then pcall(join, name, self.PASSWORD) end
    hideChannelFromChat(name)
    self.channelID = resolveChannelID(name)
    if self.channelID then
        ensureChannelBelowZoneChannels()
        if self.channelID then
            AS:LogFeed("Connected to hidden channel.", "info")
            self:StartProbe()
            self:SendPresence(true)
        end
    end
    AS:Fire("STATS_UPDATED")
end

function Transport:LeaveChannel()
    if self.channelName and LeaveChannelByName then
        pcall(LeaveChannelByName, self.channelName)
    end
    self.channelName = nil
    self.channelID = nil
    AS:Fire("STATS_UPDATED")
end

function Transport:RotateChannel(why)
    AS:LogFeed("Rotating channel (" .. tostring(why) .. ")", "warn")
    self:LeaveChannel()
    self:JoinChannel(false)
end

local function isPricePacket(text)
    local p = text:sub(1, 3)
    return p == "P1," or p == "P2," or p == "P4,"
end

local function onChannelNotice(kind, _, _, _, _, _, _, _, chanName)
    if AS.IsSecret(kind) or type(kind) ~= "string" or AS.IsSecret(chanName) then return end
    if kind == "NOT_ALLOWED_IN_CHANNEL" then
        if Transport.channelName and (type(chanName) ~= "string" or chanName:find(Transport.channelName, 1, true)) then
            Transport.channelBlocked = true
            Transport.channelID = nil
            AS:LogFeed("Custom channel blocked by server – auto-failing over to Guild.", "warn")
            AS:Fire("STATS_UPDATED")
        end
        return
    end
    if type(chanName) ~= "string" then return end
    local isOurs = Transport.channelName and chanName:find(Transport.channelName, 1, true)
    if not isOurs then
        if kind == "YOU_JOINED" then
            if joinPending and findMaxZoneSlot() > 0 and C_Timer and C_Timer.After then
                if not zoneJoinScheduled then
                    zoneJoinScheduled = true
                    C_Timer.After(1.5, tryJoinChannel)
                end
            elseif Transport.channelName then
                ensureChannelBelowZoneChannels()
            end
        end
        return
    end
    if kind == "YOU_JOINED" or kind == "YOU_CHANGED" then
        hideChannelFromChat(Transport.channelName)
        Transport.channelID = resolveChannelID(Transport.channelName)
        ensureChannelBelowZoneChannels()
        AS:Fire("STATS_UPDATED")
    elseif kind == "YOU_LEFT" then
        Transport.channelID = nil
        AS:Fire("STATS_UPDATED")
    end
end

local function onNoticeUser(kind, actor, _, chanName)
    if AS.IsSecret(kind) or AS.IsSecret(actor) or AS.IsSecret(chanName) then return end
    if type(kind) ~= "string" or type(chanName) ~= "string" then return end
    if not Transport.channelName or not chanName:find(Transport.channelName, 1, true) then return end
    local cleanActor = stripRealm(actor)
    if cleanActor and isMe(cleanActor) then return end
    if kind == "PASSWORD_CHANGED" or kind == "MODERATION_ON"
        or kind == "PLAYER_KICKED" or kind == "PLAYER_BANNED" then
        if cleanActor and cleanActor ~= "" then Transport:Mute(cleanActor, kind) end
        Transport:RotateChannel(kind)
    end
end

---------------------------------------------------------------------------
-- Online peers & H1 presence
---------------------------------------------------------------------------
local function touchPeer(sender, fields)
    sender = stripRealm(sender)
    if not sender or isMe(sender) then return nil end
    local isNew = Transport.peers[sender] == nil
    local p = Transport.peers[sender]
    local prevItems = (p and p.items) or 0
    if not p then
        p = {
            name = sender,
            version = "?",
            enc = "?",
            items = 0,
            shared = 0,
            lastSeen = now(),
        }
        Transport.peers[sender] = p
    else
        p.lastSeen = now()
    end
    if fields then
        if fields.version then p.version = fields.version end
        if fields.enc then p.enc = fields.enc end
        if fields.items and fields.items > 0 then p.items = fields.items end
        if fields.addShared then p.shared = (p.shared or 0) + fields.addShared end
        if fields.dataAt then p.lastDataAt = fields.dataAt end
        if fields.bnetID then p.bnetID = fields.bnetID end
        if fields.via then p.via = fields.via end
    end
    if isNew then
        AS:LogFeed(sender .. " is online.", "peer")
    end
    if isNew or (fields and fields.items and fields.items > 0 and fields.items ~= prevItems) then
        if (p.items or 0) > 0 or (isNew and not fields) then
            Transport:SchedulePeerSync(p.bnetID, 6.0)
        end
    end
    AS:Fire("PEERS_UPDATED")
    return p
end

function Transport:GetOnlinePeers()
    local cutoff = now() - self.PEER_TTL
    local list = {}
    for sender, p in pairs(self.peers) do
        if (p.lastSeen or 0) >= cutoff then
            list[#list + 1] = p
        else
            self.peers[sender] = nil
        end
    end
    table.sort(list, function(a, b)
        return (a.lastSeen or 0) > (b.lastSeen or 0)
    end)
    return list
end

---------------------------------------------------------------------------
-- Token bucket queue & sending
---------------------------------------------------------------------------
local function targetDist()
    local m = mode()
    if m == "guild" then
        if IsInGuild and IsInGuild() then return "GUILD", nil end
        return nil, nil
    elseif m == "auto" then
        if not Transport.channelBlocked and Transport.channelName then
            local id = resolveChannelID(Transport.channelName)
            Transport.channelID = id
            if id then return "CHANNEL", id end
        end
        if IsInGuild and IsInGuild() then return "GUILD", nil end
    end
    return nil, nil
end

local function packetCost(text)
    return #text + #Transport.PREFIX + Transport.MSG_OVERHEAD
end

local function refillByteTokens()
    local t = clock()
    if not byteTokenAt then byteTokenAt = t end
    local dt = math.max(0, t - byteTokenAt)
    byteTokenAt = t
    local fpsScale = 1.0
    local cap = Transport.CHANNEL_BURST_BYTES
    if GetFramerate then
        local ok, fps = pcall(GetFramerate)
        if ok and type(fps) == "number" and fps > 0 and fps < Transport.MIN_FPS then
            fpsScale = 0.5
            cap = 1200
        end
    end
    byteTokens = math.min(cap, byteTokens + dt * (Transport.CHANNEL_BPS * paceScale * fpsScale))
end

local function rawSend(text, dist, target)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return false end
    local ok, res = pcall(C_ChatInfo.SendAddonMessage, Transport.PREFIX, text, dist, target)
    if not ok or res == false or (type(res) == "number" and res ~= 0) then
        cleanStreak = 0
        paceScale = math.max(Transport.PACE_FLOOR, paceScale * 0.65)
        holdUntil = clock() + 3
        return false
    end
    cleanStreak = cleanStreak + 1
    if cleanStreak >= 10 and paceScale < 1.0 then
        paceScale = math.min(1.0, paceScale + 0.05)
        cleanStreak = 0
    end
    Transport.stats.sent = Transport.stats.sent + 1
    local prefix2 = text:sub(1, 2)
    if prefix2 == "P1" or prefix2 == "P2" or prefix2 == "P4" then
        Transport.stats.pricePktsSent = Transport.stats.pricePktsSent + 1
        local m = AS:Metrics()
        if m then
            m.totalPacketsSent = (m.totalPacketsSent or 0) + 1
        end
    end
    if prefix2 == "P1" or prefix2 == "P2" or prefix2 == "P4" or prefix2 == "F1" or prefix2 == "S1" or prefix2 == "H1" then
        AS:Fire("NET_FX", "tx", nil, prefix2, 0)
    end
    return true
end

function Transport:Enqueue(text, opts)
    opts = opts or {}
    local item = {
        text = text,
        priority = opts.priority,
        replyTo = opts.replyTo,
        force = opts.force,
        isPrice = isPricePacket(text),
    }
    if opts.priority then
        table.insert(queue, 1, item)
    else
        queue[#queue + 1] = item
    end
    if item.isPrice then
        batchTotal = batchTotal + 1
    end
end

local function matchesRid(replyTo, rid)
    if type(replyTo) ~= "string" or type(rid) ~= "string" or rid == "" then return false end
    if replyTo == rid then return true end
    if replyTo:sub(1, #rid + 1) == (rid .. "r") then
        return replyTo:sub(#rid + 2):match("^%d+$") ~= nil
    end
    return false
end

local function isReplyAborted(replyTo)
    if not replyTo then return false end
    if abortedRids[replyTo] then return true end
    local base = replyTo:match("^(.-)r%d+$")
    return (base ~= nil and abortedRids[base] ~= nil) or false
end

function Transport:FlushOne()
    if #queue == 0 then
        if batchTotal > 0 and batchSent >= batchTotal then
            batchTotal, batchSent = 0, 0
        end
        return false
    end
    local item = queue[1]
    if not item.force and pausedReason() then return false end
    if item.replyTo and (answeredRids[item.replyTo] or isReplyAborted(item.replyTo)) then
        table.remove(queue, 1)
        if item.isPrice then batchSent = batchSent + 1 end
        return true
    end
    if clock() < holdUntil then return false end
    refillByteTokens()
    local cost = packetCost(item.text)
    if byteTokens < cost and not (cost > Transport.CHANNEL_BURST_BYTES and byteTokens >= Transport.CHANNEL_BURST_BYTES) then
        return false
    end

    local dist, target = targetDist()
    if not dist then return false end

    local sent = rawSend(item.text, dist, target)
    if sent then
        chanFailStreak = 0
        table.remove(queue, 1)
        byteTokens = math.max(0, byteTokens - cost)
        if item.isPrice then
            batchSent = batchSent + 1
            AS:Fire("STATS_UPDATED")
        end
    else
        chanFailStreak = chanFailStreak + 1
        if chanFailStreak >= 3 then
            table.remove(queue, 1)
            chanFailStreak = 0
            if item.isPrice then batchSent = batchSent + 1 end
        end
    end
    if #queue == 0 and #bnetQueue == 0 then
        batchTotal, batchSent = 0, 0
    end
    return sent
end

function Transport:FlushBurst(maxN)
    local sent = 0
    local limit = maxN or 3
    while sent < limit and self:FlushOne() do
        sent = sent + 1
    end
    return sent
end

function Transport:FlushAll()
    local sent = 0
    while self:FlushOne() do
        sent = sent + 1
        if sent > 200 then break end
    end
    return sent
end

---------------------------------------------------------------------------
-- Battle.net Turbo Pipe (C_BattleNet.SendGameData, up to 4KB / message)
---------------------------------------------------------------------------
local function bnetSendFn()
    local cbn = rawget(_G, "C_BattleNet")
    if cbn and type(cbn.SendGameData) == "function" then
        return cbn.SendGameData
    end
    local legacy = rawget(_G, "BNSendGameData")
    if type(legacy) == "function" then return legacy end
    return nil
end

local function clearQueueList(list)
    local dropped = #list
    if dropped == 0 then return 0 end
    local droppedPrice = 0
    for i = 1, dropped do
        if list[i].isPrice then droppedPrice = droppedPrice + 1 end
        list[i] = nil
    end
    batchTotal = math.max(0, batchTotal - droppedPrice)
    if #queue == 0 and #bnetQueue == 0 then
        batchTotal, batchSent = 0, 0
    end
    return dropped
end

local function dropBNetQueuedFor(gid)
    local kept = {}
    local droppedPrice = 0
    local dropped = 0
    for i = 1, #bnetQueue do
        local item = bnetQueue[i]
        if item.gameAccountID == gid then
            dropped = dropped + 1
            if item.isPrice then droppedPrice = droppedPrice + 1 end
        else
            kept[#kept + 1] = item
        end
    end
    bnetQueue = kept
    batchTotal = math.max(0, batchTotal - droppedPrice)
    if #queue == 0 and #bnetQueue == 0 then
        batchTotal, batchSent = 0, 0
    end
    return dropped
end

local function bnetRawSend(gameAccountID, text)
    local fn = bnetSendFn()
    if not fn or not gameAccountID then return false end
    local ok, res = pcall(fn, gameAccountID, Transport.PREFIX, text)
    if not ok or res == false then return false end
    Transport.stats.sent = Transport.stats.sent + 1
    local prefix2 = text:sub(1, 2)
    if prefix2 == "P1" or prefix2 == "P2" or prefix2 == "P4" then
        Transport.stats.pricePktsSent = Transport.stats.pricePktsSent + 1
        local m = AS:Metrics()
        if m then m.totalPacketsSent = (m.totalPacketsSent or 0) + 1 end
        AS:Fire("NET_FX", "tx", nil, "BNET", 0)
    end
    return true
end

local function refillBNetTokens()
    local t = clock()
    if not bnetTokenAt then bnetTokenAt = t end
    local dt = math.max(0, t - bnetTokenAt)
    bnetTokenAt = t
    bnetTokens = math.min(Transport.BNET_BURST, bnetTokens + dt * Transport.BNET_RATE)
end

local function dropQueuedReplies(ridOrNil, bnetOnlyGid)
    local dropped = 0
    local droppedPrice = 0

    if bnetOnlyGid ~= nil then
        local keptBN = {}
        for i = 1, #bnetQueue do
            local item = bnetQueue[i]
            if item.gameAccountID == bnetOnlyGid and matchesRid(item.replyTo, ridOrNil) then
                dropped = dropped + 1
                if item.isPrice then droppedPrice = droppedPrice + 1 end
            else
                keptBN[#keptBN + 1] = item
            end
        end
        bnetQueue = keptBN
        batchTotal = math.max(0, batchTotal - droppedPrice)
        if #queue == 0 and #bnetQueue == 0 then
            batchTotal, batchSent = 0, 0
        end
        return dropped
    end

    if type(ridOrNil) == "string" and ridOrNil ~= "" then
        abortedRids[ridOrNil] = clock()
        answeredRids[ridOrNil] = clock()
        for k in pairs(pendingReplies) do
            if matchesRid(k, ridOrNil) then pendingReplies[k] = nil end
        end
    else
        for k in pairs(pendingReplies) do pendingReplies[k] = nil end
    end

    local keptQ = {}
    for i = 1, #queue do
        local item = queue[i]
        local match = (ridOrNil and matchesRid(item.replyTo, ridOrNil))
            or (ridOrNil == nil and item.replyTo ~= nil)
        if match then
            dropped = dropped + 1
            if item.isPrice then droppedPrice = droppedPrice + 1 end
        else
            keptQ[#keptQ + 1] = item
        end
    end
    queue = keptQ

    if ridOrNil then
        local keptBN = {}
        for i = 1, #bnetQueue do
            local item = bnetQueue[i]
            if matchesRid(item.replyTo, ridOrNil) then
                dropped = dropped + 1
                if item.isPrice then droppedPrice = droppedPrice + 1 end
            else
                keptBN[#keptBN + 1] = item
            end
        end
        bnetQueue = keptBN
    end

    batchTotal = math.max(0, batchTotal - droppedPrice)
    if #queue == 0 and #bnetQueue == 0 then
        batchTotal, batchSent = 0, 0
    end
    return dropped
end

function Transport:EnqueueBNet(gameAccountID, text, priority, replyTo)
    local item = { gameAccountID = gameAccountID, text = text, replyTo = replyTo, isPrice = isPricePacket(text) }
    if priority then
        table.insert(bnetQueue, 1, item)
    else
        bnetQueue[#bnetQueue + 1] = item
    end
    if item.isPrice then batchTotal = batchTotal + 1 end
end

function Transport:FlushBNetOne()
    if #bnetQueue == 0 or mode() == "guild" or pausedReason() then return false end
    local head = bnetQueue[1]
    if head and head.replyTo and isReplyAborted(head.replyTo) then
        table.remove(bnetQueue, 1)
        if head.isPrice then batchSent = batchSent + 1 end
        if #queue == 0 and #bnetQueue == 0 then batchTotal, batchSent = 0, 0 end
        return true
    end
    if clock() < bnetHoldUntil then return false end
    refillBNetTokens()
    if bnetTokens < 1 then return false end
    local item = bnetQueue[1]
    bnetTokens = bnetTokens - 1
    local ok = bnetRawSend(item.gameAccountID, item.text)
    if not ok then
        local gid = item.gameAccountID
        local fails = (bnetFailStreak[gid] or 0) + 1
        bnetFailStreak[gid] = fails
        local bp = self.bnetPeers[gid]
        if fails == 2 and bp and bp.enc == "8bit" then
            bp.enc = "ascii"
            AS:LogFeed("BNet send failed twice – downgraded " .. tostring(bp.name) .. " to Base91.", "warn")
        end
        if fails >= 3 then
            dropBNetQueuedFor(gid)
            bnetFailStreak[gid] = 0
            bnetHoldUntil = 0
            bnetTokens = math.min(Transport.BNET_BURST, bnetTokens + 1)
            AS:LogFeed("Skipped unreachable Battle.net friend (" .. tostring(bp and bp.name or gid) .. ").", "warn")
            AS:Fire("STATS_UPDATED")
            return false
        end
        bnetHoldUntil = clock() + 3
        return false
    end
    bnetFailStreak[item.gameAccountID] = 0
    table.remove(bnetQueue, 1)
    if item.isPrice then
        batchSent = batchSent + 1
        AS:Fire("STATS_UPDATED")
    end
    if #queue == 0 and #bnetQueue == 0 then
        batchTotal, batchSent = 0, 0
    end
    return true
end

function Transport:FlushBNetBurst(maxN)
    local sent = 0
    local limit = maxN or 2
    while sent < limit and self:FlushBNetOne() do
        sent = sent + 1
    end
    return sent
end

function Transport:FlushBNetAll()
    local sent = 0
    while self:FlushBNetOne() do
        sent = sent + 1
        if sent > 200 then break end
    end
    return sent
end

local function safeStr(s)
    if type(s) ~= "string" or s == "" or AS.IsSecret(s) then return nil end
    return s
end

local function resolveBNetSenderName(gameAccountID)
    local cbn = rawget(_G, "C_BattleNet")
    local bnGetNum = rawget(_G, "BNGetNumFriends")
    if not (cbn and type(bnGetNum) == "function" and cbn.GetFriendAccountInfo) then
        return "BNet#" .. tostring(gameAccountID)
    end
    local wowClient = rawget(_G, "BNET_CLIENT_WOW") or "WoW"
    for i = 1, (bnGetNum() or 0) do
        local acc = cbn.GetFriendAccountInfo(i)
        if acc then
            local accName = safeStr(acc.accountName)
            local g = acc.gameAccountInfo
            if g and g.gameAccountID == gameAccountID then
                local prog = safeStr(g.clientProgram)
                if not prog or prog == wowClient then
                    local nm = stripRealm(safeStr(g.characterName)) or stripRealm(accName)
                    return nm or ("BNet#" .. tostring(gameAccountID))
                end
            end
            if cbn.GetFriendNumGameAccounts and cbn.GetFriendGameAccountInfo then
                for j = 1, (cbn.GetFriendNumGameAccounts(i) or 0) do
                    local gj = cbn.GetFriendGameAccountInfo(i, j)
                    if gj and gj.gameAccountID == gameAccountID then
                        local prog = safeStr(gj.clientProgram)
                        if not prog or prog == wowClient then
                            local nm = stripRealm(safeStr(gj.characterName)) or stripRealm(accName)
                            return nm or ("BNet#" .. tostring(gameAccountID))
                        end
                    end
                end
            end
        end
    end
    return "BNet#" .. tostring(gameAccountID)
end

function Transport:StartBNetProbe(gameAccountID)
    if not gameAccountID or not bnetSendFn() then return end
    local bp = self.bnetPeers[gameAccountID]
    local t = now()
    if bp and bp.probed and (bp.enc == "8bit" or (t - (bp.probedAt or 0)) < 120) then return end
    if bp then
        bp.probed = true
        bp.probedAt = t
    end
    local rid = newRid()
    bnetProbes[rid] = { gid = gameAccountID, passed = false, timedOut = false, at = t }
    local msg = "E1," .. AS:MarketTag() .. "," .. rid .. "," .. self.PROBE_BYTES
    self:EnqueueBNet(gameAccountID, msg, true)
    self:FlushBNetBurst(2)
    if C_Timer and C_Timer.After then
        C_Timer.After(4, function()
            local pr = bnetProbes[rid]
            if pr and not pr.passed and not pr.timedOut then
                pr.timedOut = true
                local p = Transport.bnetPeers[pr.gid]
                if p and not p.enc then
                    p.enc = "ascii"
                    Transport.stats.probesFailed = Transport.stats.probesFailed + 1
                    AS:Debug("BNet probe timed out – using Base91 for " .. tostring(p.name) .. ".")
                    AS:Fire("STATS_UPDATED")
                end
            end
        end)
    end
end

local function handleBNetProbeEcho(rid, body, senderGameAccountID)
    local pr = bnetProbes[rid]
    if not pr or pr.passed or pr.gid ~= senderGameAccountID then return end
    local p = Transport.bnetPeers[senderGameAccountID]
    if not p then
        p = { name = resolveBNetSenderName(senderGameAccountID), lastSeen = now(), probed = true, probedAt = now() }
        Transport.bnetPeers[senderGameAccountID] = p
    end
    if body == Transport.PROBE_BYTES then
        pr.passed = true
        bnetProbes[rid] = nil
        local wasFallback = pr.timedOut or p.enc == "ascii"
        p.enc = "8bit"
        Transport.stats.probesPassed = Transport.stats.probesPassed + 1
        if wasFallback then
            AS:Debug("Late BNet probe passed – upgraded " .. tostring(p.name) .. " to 8-bit.")
        else
            AS:Debug("BNet 8-bit probe passed for " .. tostring(p.name) .. ".")
        end
    elseif not pr.timedOut then
        pr.passed = true
        bnetProbes[rid] = nil
        p.enc = "ascii"
        Transport.stats.probesFailed = Transport.stats.probesFailed + 1
        AS:Debug("BNet high bytes filtered – using Base91 for " .. tostring(p.name) .. ".")
    end
    AS:Fire("PEERS_UPDATED")
    AS:Fire("STATS_UPDATED")
end

local function buildBNetH1(gid, count, flag, myName)
    return "H1," .. AS:MarketTag() .. "," .. AS.version .. "," .. encCharOf(bnetEncodingFor(gid)) .. "," .. Codec.B36(count) .. "," .. flag .. "," .. myName
end

local function isWrongProject(friendProj, myProj)
    if not friendProj or not myProj or friendProj == myProj then return false end
    if not AS.isForever then return true end
    local nonForever = {
        [rawget(_G, "WOW_PROJECT_MAINLINE") or 1] = true,
        [rawget(_G, "WOW_PROJECT_CLASSIC") or 2] = true,
        [rawget(_G, "WOW_PROJECT_BURNING_CRUSADE_CLASSIC") or 5] = true,
        [rawget(_G, "WOW_PROJECT_WRATH_CLASSIC") or 11] = true,
        [rawget(_G, "WOW_PROJECT_CATACLYSM_CLASSIC") or 14] = true,
    }
    return nonForever[friendProj] == true and friendProj ~= myProj
end

function Transport:ScanBNetFriends(wantReply, forceFull)
    local m = mode()
    if m == "off" or m == "guild" or pausedReason() or not bnetSendFn() then return 0 end
    local count = AS.Bridge and AS.Bridge:GetDBItemCount() or 0
    local myName = AS:PlayerName()
    local flag = wantReply and "1" or "0"
    local t = now()
    local doFull = forceFull or (lastBNetFullScan == 0) or ((t - lastBNetFullScan) >= self.BNET_DISCOVERY_EVERY)

    local sent = 0
    if not doFull then
        local confirmed = self:ConfirmedBNetPeerIDs()
        for _, gid in ipairs(confirmed) do
            self:EnqueueBNet(gid, buildBNetH1(gid, count, flag, myName), false)
            sent = sent + 1
        end
        if sent > 0 then self:FlushBNetOne() end
        return sent
    end

    local cbn = rawget(_G, "C_BattleNet")
    local bnGetNum = rawget(_G, "BNGetNumFriends")
    if not (cbn and type(bnGetNum) == "function" and cbn.GetFriendAccountInfo) then return 0 end
    lastBNetFullScan = t
    local wowClient = rawget(_G, "BNET_CLIENT_WOW") or "WoW"
    local myProject = rawget(_G, "WOW_PROJECT_ID")
    local seen = {}
    local cutoff = t - self.PEER_TTL
    for i = 1, (bnGetNum() or 0) do
        local acc = cbn.GetFriendAccountInfo(i)
        if acc then
            local function pingGame(g)
                if not g or not g.isOnline or not g.gameAccountID or seen[g.gameAccountID] then return end
                local prog = safeStr(g.clientProgram)
                if prog and prog ~= wowClient then return end
                if isWrongProject(g.wowProjectID, myProject) then return end
                seen[g.gameAccountID] = true
                local bp = self.bnetPeers[g.gameAccountID]
                local isConfirmed = bp and (bp.lastSeen or 0) >= cutoff
                self:EnqueueBNet(g.gameAccountID, buildBNetH1(g.gameAccountID, count, flag, myName), isConfirmed and true or false)
                sent = sent + 1
            end
            pingGame(acc.gameAccountInfo)
            if cbn.GetFriendNumGameAccounts and cbn.GetFriendGameAccountInfo then
                for j = 1, (cbn.GetFriendNumGameAccounts(i) or 0) do
                    pingGame(cbn.GetFriendGameAccountInfo(i, j))
                end
            end
        end
    end
    if sent > 0 then self:FlushBNetOne() end
    return sent
end

function Transport:ConfirmedBNetPeerIDs()
    local ids = {}
    local cutoff = now() - self.PEER_TTL
    for gid, p in pairs(self.bnetPeers) do
        if (p.lastSeen or 0) >= cutoff then
            ids[#ids + 1] = gid
        else
            self.bnetPeers[gid] = nil
        end
    end
    return ids
end

function Transport:QueueInfo()
    return {
        queued = #queue + #bnetQueue,
        bnetQueued = #bnetQueue,
        batchTotal = batchTotal,
        batchSent = batchSent,
        activeEncoding = effectiveEncoding(),
        channel = self.channelName,
    }
end

---------------------------------------------------------------------------
-- 8-bit transport self-probe (E1) & H1 presence
---------------------------------------------------------------------------
function Transport:StartProbe()
    local dist = targetDist()
    if not dist then return end
    local rid = newRid()
    probeState = { rid = rid, resolved = false }
    local msg = "E1," .. AS:MarketTag() .. "," .. rid .. "," .. self.PROBE_BYTES
    self:Enqueue(msg, { priority = true, force = true })
    self:FlushOne()
    if C_Timer and C_Timer.After then
        C_Timer.After(5, function()
            if probeState and probeState.rid == rid and not probeState.resolved then
                probeState.resolved = true
                Transport.activeEncoding = "ascii"
                Transport.stats.probesFailed = Transport.stats.probesFailed + 1
                AS:Debug("Probe timed out – using Base91 ASCII.")
                AS:Fire("STATS_UPDATED")
            end
        end)
    end
end

local function handleProbeEcho(rid, body)
    if not probeState or probeState.rid ~= rid or probeState.resolved then return end
    probeState.resolved = true
    if body == Transport.PROBE_BYTES then
        Transport.activeEncoding = "8bit"
        Transport.stats.probesPassed = Transport.stats.probesPassed + 1
        AS:Debug("Probe passed – using 8-bit binary mode.")
    else
        Transport.activeEncoding = "ascii"
        Transport.stats.probesFailed = Transport.stats.probesFailed + 1
        AS:Debug("High bytes filtered – fell back to Base91.")
    end
    AS:Fire("STATS_UPDATED")
end

function Transport:SendPresence(wantReply, skipBNet)
    if pausedReason() then return end
    if not skipBNet then
        self:ScanBNetFriends(wantReply, wantReply)
    end
    local dist = targetDist()
    if not dist then return end
    local count = AS.Bridge and AS.Bridge:GetDBItemCount() or 0
    local flag = wantReply and "1" or "0"
    local msg = "H1," .. AS:MarketTag() .. "," .. AS.version .. "," .. encCharOf(effectiveEncoding()) .. "," .. Codec.B36(count) .. "," .. flag
    self:Enqueue(msg, { priority = true })
    self:FlushOne()
end

---------------------------------------------------------------------------
-- 32-slice digest for S1 sync requests
---------------------------------------------------------------------------
local function hasChannelPriceQueued()
    for i = 1, #queue do
        if queue[i].isPrice then return true end
    end
    return false
end

local function hasBNetPriceQueued(gid)
    for i = 1, #bnetQueue do
        if bnetQueue[i].isPrice and bnetQueue[i].gameAccountID == gid then return true end
    end
    return false
end

-- Commutative order-independent 32-slice digest so digest building needs zero sorting.
function Transport.BuildDigest(records)
    local slices = {}
    local seen = {}
    for i = 1, Transport.DIGEST_SLICES do slices[i] = 0 end
    for i = 1, #records do
        local r = records[i]
        local idx = (r.id % Transport.DIGEST_SLICES) + 1
        local pCode = Codec.EncodePrice12(r.price)
        local h = ((r.id % 1291) * 31 + pCode * 17 + (r.keyKind or 0) * 13 + ((r.keyExtra or 0) % 251) * 7 + 1) % 1295
        slices[idx] = (slices[idx] + h) % 1295
        seen[idx] = true
        if i % 512 == 0 then AS.MaybeYield() end
    end
    local parts = {}
    for i = 1, Transport.DIGEST_SLICES do
        -- Non-empty slices map to 1..1295 so they never collide with empty ("00").
        local v = seen[i] and (slices[i] + 1) or 0
        local s = Codec.B36(v)
        if #s < 2 then s = "0" .. s end
        parts[i] = s
    end
    return table.concat(parts)
end

---------------------------------------------------------------------------
-- Public send APIs
---------------------------------------------------------------------------
function Transport:ClearQueue()
    local dropped = #queue + #bnetQueue
    queue = {}
    bnetQueue = {}
    bnetHoldUntil = 0
    bnetFailStreak = {}
    chanFailStreak = 0
    batchTotal, batchSent = 0, 0
    if dropped > 0 then
        AS:LogFeed(string.format("Stopped sending (%d messages cleared).", dropped), "warn")
    end
    AS:Fire("STATS_UPDATED")
    return dropped
end

function Transport:BroadcastScan(records, isFull, replyTo, opts)
    if pausedReason() or type(records) ~= "table" or #records == 0 then return 0 end
    opts = opts or {}
    local mMode = mode()
    local tag = AS:MarketTag()
    local rid = replyTo or newRid()
    local enc = effectiveEncoding()

    -- Offload large packs outside an existing coroutine so the frame stays smooth.
    if AS.USE_ASYNC and #records > 200 and not coroutine.running() then
        local onDone = opts.onDone
        AS:RunAsync("pack_" .. rid, function()
            local packOpts = {}
            for k, v in pairs(opts) do packOpts[k] = v end
            packOpts.onDone = nil
            local pkts = Transport:BroadcastScan(records, isFull, replyTo, packOpts)
            if onDone then onDone(pkts) end
        end)
        return 0
    end

    local packOpts = {
        alreadySorted = opts.alreadySorted,
    }

    local function buildFullMetaMsg()
        if not (isFull or replyTo) then return nil end
        local baseTs, _, baseItems = AS:FullScanBaselineAt()
        local tNow = now()
        if not (baseTs and baseTs <= tNow and (tNow - baseTs) <= AS.MAX_AGE_SECONDS) then
            return nil
        end
        local count = (baseItems and baseItems > 0) and baseItems or (isFull and #records or 0)
        if count < 25 then return nil end
        return "F1," .. tag .. "," .. rid .. "," .. Codec.B36(math.floor(baseTs / 60)) .. "," .. Codec.B36(count)
    end
    local f1Msg = buildFullMetaMsg()

    -- 1) Direct Battle.net-only reply (for Battle.net sync requests)
    if opts.bnetOnly then
        if mMode == "guild" then return 0 end
        local bEnc = bnetEncodingFor(opts.bnetOnly)
        local bnetPackets = Codec.PackBitstreamP4(records, tag, rid, bEnc, Codec.BNET_MAX_LEN, packOpts)
        if f1Msg then
            self:EnqueueBNet(opts.bnetOnly, f1Msg, true, replyTo)
        end
        for i = 1, #bnetPackets do
            self:EnqueueBNet(opts.bnetOnly, bnetPackets[i], false, replyTo)
        end
        self.stats.itemsSent = self.stats.itemsSent + #records
        local m = AS:Metrics()
        if m then m.totalItemsSent = (m.totalItemsSent or 0) + #records end
        recordSync("out", "Battle.net", #records, "Battle.net")
        AS:LogFeed(string.format("Shared %s prices via Battle.net.", AS.FmtCount(#records)), "tx")
        self:FlushBNetBurst(2)
        AS:Fire("STATS_UPDATED")
        return #bnetPackets
    end

    -- 2) Priority 1: Battle.net (4KB messages)
    local bnetPktsCount = 0
    local bnetIDs = (mMode ~= "guild" and not opts.channelOnly) and self:ConfirmedBNetPeerIDs() or {}
    if #bnetIDs > 0 then
        local ids8, idsA = {}, {}
        for _, gid in ipairs(bnetIDs) do
            if bnetEncodingFor(gid) == "8bit" then
                ids8[#ids8 + 1] = gid
            else
                idsA[#idsA + 1] = gid
            end
        end
        if f1Msg then
            for _, gid in ipairs(bnetIDs) do
                self:EnqueueBNet(gid, f1Msg, true)
            end
        end
        if #ids8 > 0 then
            local p8 = Codec.PackBitstreamP4(records, tag, rid, "8bit", Codec.BNET_MAX_LEN, packOpts)
            for _, gid in ipairs(ids8) do
                for i = 1, #p8 do self:EnqueueBNet(gid, p8[i], false) end
            end
            bnetPktsCount = bnetPktsCount + #p8
        end
        if #idsA > 0 then
            local pA = Codec.PackBitstreamP4(records, tag, rid, "ascii", Codec.BNET_MAX_LEN, packOpts)
            for _, gid in ipairs(idsA) do
                for i = 1, #pA do self:EnqueueBNet(gid, pA[i], false) end
            end
            bnetPktsCount = bnetPktsCount + #pA
        end
        recordSync("out", "Battle.net", #records, "Battle.net")
        AS:LogFeed(string.format("Shared %s prices via Battle.net (%d %s).", AS.FmtCount(#records), #bnetIDs, #bnetIDs == 1 and "friend" or "friends"), "tx")
        self:FlushBNetBurst(2)
    end

    -- Smart cascade: skip redundant Realm/Guild send if every online peer is already on Battle.net.
    local needChannel = (mMode == "guild") or (opts.channelOnly == true and mMode == "auto")
    if mMode == "auto" then
        local online = self:GetOnlinePeers()
        if #bnetIDs == 0 or #online == 0 then
            needChannel = true
        else
            for i = 1, #online do
                if not online[i].bnetID then
                    needChannel = true
                    break
                end
            end
        end
    end

    local chCount = 0
    if needChannel and targetDist() then
        local packets = Codec.PackBitstreamP4(records, tag, rid, enc, Codec.MAX_PACKET_LEN, packOpts)
        for i = 1, #packets do
            self:Enqueue(packets[i], { replyTo = replyTo })
        end
        chCount = #packets
        if f1Msg then
            self:Enqueue(f1Msg, { priority = true, replyTo = replyTo })
        end
        local viaLbl = (mMode == "guild") and "Guild" or "Channel"
        if #bnetIDs == 0 then
            recordSync("out", viaLbl, #records, viaLbl)
        end
        AS:LogFeed(string.format("Queued %s prices to share (%s).", AS.FmtCount(#records), viaLbl), "tx")
        self:FlushBurst(3)
    end

    local sentAny = (#bnetIDs > 0 or chCount > 0)
    if sentAny then
        self.stats.itemsSent = self.stats.itemsSent + #records
        local m = AS:Metrics()
        if m then
            m.totalItemsSent = (m.totalItemsSent or 0) + #records
        end
        AS:Fire("STATS_UPDATED")
    end
    return chCount + bnetPktsCount
end

function Transport:PushLocalSnapshot()
    if pausedReason() then return 0, 0 end
    if AS.USE_ASYNC and not coroutine.running() then
        AS:RunAsync("push", function()
            local recs = AS.Bridge and AS.Bridge:CollectSnapshot(0, nil, { todayOnly = true }) or {}
            if not recs or #recs == 0 then
                AS:LogFeed("No items scanned today to share.", "warn")
                AS:Fire("STATS_UPDATED")
                return
            end
            Transport:BroadcastScan(recs, #recs >= 25, nil, { alreadySorted = true })
            AS:Fire("STATS_UPDATED")
        end)
        AS:Fire("STATS_UPDATED")
        return nil, nil
    end
    local recs = AS.Bridge and AS.Bridge:CollectSnapshot(0, nil, { todayOnly = true }) or {}
    if #recs == 0 then
        AS:LogFeed("No items scanned today to share.", "warn")
        return 0, 0
    end
    local pkts = self:BroadcastScan(recs, #recs >= 25, nil, { alreadySorted = true })
    return #recs, pkts
end

function Transport:SchedulePeerSync(targetBNetID, delay, attempt)
    local key = targetBNetID and ("bn:" .. tostring(targetBNetID)) or "all"
    if pendingAutoSync[key] then return end
    pendingAutoSync[key] = true
    local function run()
        pendingAutoSync[key] = nil
        if pausedReason() then return end
        if mode() == "off" or #self:GetOnlinePeers() == 0 then return end
        if targetBNetID and not self.bnetPeers[targetBNetID] then return end
        if #queue > 0 or #bnetQueue > 0 or (clock() - lastPriceRxAt) < 5 then
            if (attempt or 0) < 3 and C_Timer and C_Timer.After then
                self:SchedulePeerSync(targetBNetID, 10.0, (attempt or 0) + 1)
            end
            return
        end
        local nowClk = clock()
        if (nowClk - (lastAutoSyncAt[key] or 0)) < self.AUTO_SYNC_COOLDOWN then return end
        lastAutoSyncAt[key] = nowClk
        self:RequestSync(nil, targetBNetID)
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(delay or 4.5, run)
    else
        run()
    end
end

function Transport:ScheduleAutoStart()
    local function run()
        if pausedReason() or mode() == "off" then return end
        local nowClk = clock()
        local ids = self:ConfirmedBNetPeerIDs()
        for i = 1, #ids do
            lastAutoSyncAt["bn:" .. tostring(ids[i])] = nowClk
        end
        lastAutoSyncAt["all"] = nowClk
        self:RequestSync()
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(5.5, run)
    else
        run()
    end
end

function Transport:QueueSingle(rec)
    if pausedReason() or not rec then return end
    singleBuf[#singleBuf + 1] = rec
    if singlePending then return end
    singlePending = true
    local function flush()
        singlePending = false
        if #singleBuf == 0 then return end
        local batch = singleBuf
        singleBuf = {}
        Transport:BroadcastScan(batch, false)
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(2, flush)
    else
        flush()
    end
end

local function currentDayKey(t)
    local Auc = AS.GetAuctionator()
    if Auc and Auc.Constants and Auc.Constants.SCAN_DAY_0 then
        return math.floor((t - Auc.Constants.SCAN_DAY_0) / 86400)
    end
    return math.floor(t / 86400)
end

local function emitSyncRequest(digest, effSince, targetBNetID, rid)
    activeSync = { rid = rid, at = now(), targetBNetID = targetBNetID }
    local sinceMin = math.floor(effSince / 60)
    local msg = "S1," .. AS:MarketTag() .. "," .. rid .. "," .. Codec.B36(sinceMin) .. "," .. digest
    local mMode = mode()
    if targetBNetID then
        if mMode ~= "guild" then
            Transport:EnqueueBNet(targetBNetID, msg, true)
            Transport:FlushBNetBurst(2)
        end
    else
        local bnetIDs = (mMode ~= "guild") and Transport:ConfirmedBNetPeerIDs() or {}
        if #bnetIDs > 0 then
            for _, gid in ipairs(bnetIDs) do
                Transport:EnqueueBNet(gid, msg, true)
            end
            Transport:FlushBNetBurst(2)
        end
        if mMode ~= "bnet" then
            Transport:Enqueue(msg, { priority = true })
            Transport:FlushOne()
        end
    end
    AS:LogFeed("Checked online players for newer prices.", "tx")
end

-- Notify peers mid-send to abort any queued S1 reply packets when we run a local Full Scan.
function Transport:AbortActiveSync(_reason)
    if not activeSync or not activeSync.rid then return false end
    local age = now() - (activeSync.at or 0)
    local recentRx = lastPriceRxAt > 0 and (clock() - lastPriceRxAt) < 45
    if age > 180 and not recentRx then
        activeSync = nil
        return false
    end
    local rid = activeSync.rid
    local targetBNetID = activeSync.targetBNetID
    activeSync = nil
    if mode() == "off" or AS:IsNeutralAH() then return false end

    local msg = "X1," .. AS:MarketTag() .. "," .. rid .. ",1"
    local mMode = mode()
    local sentAny = false
    if targetBNetID then
        if mMode ~= "guild" then
            self:EnqueueBNet(targetBNetID, msg, true)
            self:FlushBNetBurst(2)
            sentAny = true
        end
    else
        local bnetIDs = (mMode ~= "guild") and self:ConfirmedBNetPeerIDs() or {}
        if #bnetIDs > 0 then
            for _, gid in ipairs(bnetIDs) do
                self:EnqueueBNet(gid, msg, true)
            end
            self:FlushBNetBurst(2)
            sentAny = true
        end
        if mMode ~= "bnet" and targetDist() then
            self:Enqueue(msg, { priority = true, force = true })
            self:FlushOne()
            sentAny = true
        end
    end
    if sentAny then
        AS:Debug("Sent X1 sync abort for request " .. tostring(rid))
    end
    return sentAny
end

function Transport:RequestSync(sinceTs, targetBNetID)
    local why = pausedReason()
    if why then return false, why end
    local dbVer = AS.Bridge and AS.Bridge.dbVersion or 0
    local t = now()
    local dayKey = currentDayKey(t)
    local maxAge = AS.MAX_AGE_SECONDS
    local effSince = sinceTs or (t - maxAge)
    local rid = newRid()
    if not sinceTs and digestCache and digestCache.dbVersion == dbVer and digestCache.dayKey == dayKey then
        emitSyncRequest(digestCache.digest, effSince, targetBNetID, rid)
        return true, rid
    end
    local function computeAndSend()
        local snap = AS.Bridge and AS.Bridge:CollectSnapshot(effSince, maxAge, { todayOnly = true, includeDB = true, unsorted = true }) or {}
        local digest = Transport.BuildDigest(snap)
        if not sinceTs then
            digestCache = { digest = digest, dbVersion = AS.Bridge and AS.Bridge.dbVersion or dbVer, dayKey = dayKey }
        end
        if not pausedReason() then
            emitSyncRequest(digest, effSince, targetBNetID, rid)
        end
    end
    if AS.USE_ASYNC and not coroutine.running() then
        AS:RunAsync("digest", computeAndSend)
    else
        computeAndSend()
    end
    return true, rid
end

local function computeSyncDiff(sinceStr, digest, senderKey)
    local sinceMin = Codec.N36(sinceStr)
    if not sinceMin then return nil, nil end
    local maxAge = AS.MAX_AGE_SECONDS
    local snap = AS.Bridge and AS.Bridge:CollectSnapshot(sinceMin * 60, maxAge, { todayOnly = true, includeDB = true, unsorted = true }) or {}
    if #snap == 0 then return nil, nil end
    local mine = Transport.BuildDigest(snap)
    if digest == mine then return nil, mine end
    if senderKey then
        local prev = s1Answered[senderKey]
        if prev and prev.reqDigest == digest and prev.myDigest == mine and (now() - prev.at) < Transport.S1_REPEAT_TTL then
            return nil, mine
        end
    end
    local diff = {}
    local useDigest = (#digest == Transport.DIGEST_SLICES * 2 and #mine == Transport.DIGEST_SLICES * 2)
    for i = 1, #snap do
        local r = snap[i]
        if not useDigest then
            diff[#diff + 1] = r
        else
            local sIdx = ((r.id % Transport.DIGEST_SLICES) * 2) + 1
            if digest:sub(sIdx, sIdx + 1) ~= mine:sub(sIdx, sIdx + 1) then
                diff[#diff + 1] = r
            end
        end
        if i % 400 == 0 then AS.MaybeYield() end
    end
    return (#diff > 0 and diff or nil), mine
end

local function touchBNetPeer(gid, peerName)
    local bp = Transport.bnetPeers[gid]
    if not bp then
        bp = { name = peerName, lastSeen = now() }
        Transport.bnetPeers[gid] = bp
    else
        if peerName and peerName ~= "" then bp.name = peerName end
        bp.lastSeen = now()
    end
    return bp
end

local function handleInboundFullMeta(sender, rid, scanMinStr, countStr)
    local scanMin = Codec.N36(scanMinStr)
    local n = Codec.N36(countStr) or 0
    local tNow = now()
    if n > 0 and n <= 250000 then touchPeer(sender, { items = n }) end
    if scanMin and scanMin > 0 and n >= 25 and n <= 250000 then
        local peerScanTs = scanMin * 60
        if peerScanTs <= (tNow + 600) and (tNow - peerScanTs) <= AS.MAX_AGE_SECONDS then
            local myBaseTs, _, myBaseItems = AS:FullScanBaselineAt()
            myBaseTs = myBaseTs or 0
            myBaseItems = myBaseItems or 0
            local isSliceReply = type(rid) == "string" and rid:match("r%d+$") ~= nil
            if not isSliceReply and peerScanTs > (myBaseTs + 60)
                and (myBaseItems <= 0 or n >= math.floor(myBaseItems * 0.25)) then
                local dropped = dropQueuedReplies(nil)
                if dropped > 0 then
                    AS:Debug(string.format("Superseded %d queued sync-reply packets due to newer F1 from %s.", dropped, tostring(sender)))
                end
            end
            if AS.Bridge and AS.Bridge.OnPeerFullScanMeta then
                AS.Bridge:OnPeerFullScanMeta(sender, peerScanTs, n)
            end
        end
    end
    AS:Fire("NET_FX", "rx", sender, "F1", n)
    AS:LogFeed(string.format("%s is sharing %s prices.", sender, AS.FmtCount(n)), "rx")
end

---------------------------------------------------------------------------
-- Shared inbound price batch handler (FIFO async so bursts never drop)
---------------------------------------------------------------------------
local function handleInboundPrices(sender, text, pkt, viaLbl, bnetID, isChannel)
    lastPriceRxAt = clock()
    Transport.stats.pricePktsRecv = Transport.stats.pricePktsRecv + 1
    if isChannel then
        answeredRids[pkt.rid] = clock()
        pendingReplies[pkt.rid] = nil
    end
    local function applyBatch()
        local applied = AS.Bridge and AS.Bridge:ApplyPeerRecords(sender, pkt.records) or 0
        local rxAt = now()
        Transport.stats.applied = Transport.stats.applied + applied
        local m = AS:Metrics()
        if m then
            m.totalPacketsRecv = (m.totalPacketsRecv or 0) + 1
            m.lastRecv = {
                ts = rxAt,
                sender = sender,
                applied = applied,
                total = #pkt.records,
                bytes = #text,
                enc = bnetID and "Battle.net" or pkt.enc,
            }
        end
        local fields = {
            enc = pkt.enc,
            addShared = applied,
            dataAt = applied > 0 and rxAt or nil,
        }
        if bnetID then
            fields.bnetID = bnetID
            fields.via = "bnet"
        end
        touchPeer(sender, fields)
        if applied > 0 then
            AS:Fire("NET_FX", "rx", sender, bnetID and "BNET" or (pkt.proto or "P2"), applied)
            recordSync("in", sender, applied, viaLbl)
            AS:LogFeed(string.format("Received +%s prices from %s (%s).", AS.FmtCount(applied), sender, viaLbl), "rx")
        end
        AS:Fire("STATS_UPDATED")
    end
    if AS.USE_ASYNC and #pkt.records > 200 then
        AS:RunAsync(nil, applyBatch)
    else
        applyBatch()
    end
end

---------------------------------------------------------------------------
-- Inbound message handler
---------------------------------------------------------------------------
local function onAddonMessage(prefix, text, dist, sender)
    if prefix ~= Transport.PREFIX or type(text) ~= "string" then return end
    if AS.IsSecret(text) or AS.IsSecret(sender) then return end

    -- Check E1 probe echo before skipping self-sent messages.
    local eTag, eRid, eBody = text:match("^E1,([^,]+),([^,]+),(.*)$")
    if eTag then
        if isMe(sender) and eTag == AS:MarketTag() then
            handleProbeEcho(eRid, eBody)
        end
        return
    end

    sender = stripRealm(sender)
    if not sender or isMe(sender) then return end
    local curMode = mode()
    if curMode == "off" or curMode == "bnet" or AS:IsNeutralAH() then return end
    if dist == "CHANNEL" and curMode ~= "auto" then return end
    if Transport:IsMuted(sender) then return end

    local myTag = AS:MarketTag()
    Transport.stats.received = Transport.stats.received + 1

    -- H1 presence
    local hTag, hVer, hEnc, hItems, hReply = text:match("^H1,([^,]+),([^,]+),([^,]+),([^,]+),([01])$")
    if hTag then
        if hTag ~= myTag then return end
        local encLabel = hEnc == "8" and "8bit" or (hEnc == "a" and "ascii" or "?")
        touchPeer(sender, { version = hVer, enc = encLabel, items = Codec.N36(hItems) or 0 })
        AS:Fire("NET_FX", "rx", sender, "H1", 0)
        if hReply == "1" and not pausedReason() then
            local wait = 0.4 + math.random() * 1.4
            if C_Timer and C_Timer.After then
                C_Timer.After(wait, function() Transport:SendPresence(false, true) end)
            else
                Transport:SendPresence(false, true)
            end
        end
        return
    end

    -- P1 / P2 / P4 packed price batch
    if isPricePacket(text) then
        local pkt = Codec.UnpackPacket(text)
        if not pkt or pkt.tag ~= myTag then return end
        local viaLbl = (dist == "GUILD") and "Guild" or "Channel"
        handleInboundPrices(sender, text, pkt, viaLbl, nil, true)
        return
    end

    local kind, tag, rid, body = text:match("^(%a%d),([^,]+),([^,]+),(.*)$")
    if not kind or tag ~= myTag then return end
    touchPeer(sender)

    if kind == "F1" then
        local minStr, countStr = body:match("^([^,]+),([^,]+)$")
        handleInboundFullMeta(sender, rid, minStr, countStr)
    elseif kind == "X1" then
        local owner = s1Requesters[rid]
        local senderKey = normName(sender)
        if not owner or not senderKey or owner.senderKey ~= senderKey then
            return
        end
        local dropped = dropQueuedReplies(rid)
        if dropped > 0 then
            AS:Debug(string.format("Aborted %d queued sync packets for %s (%s).", dropped, tostring(sender), tostring(rid)))
            AS:Fire("STATS_UPDATED")
        end
    elseif kind == "S1" then
        AS:Fire("NET_FX", "rx", sender, "S1", 0)
        local senderKey = normName(sender)
        if senderKey and rid then
            s1Requesters[rid] = { senderKey = senderKey, at = clock() }
        end
        if pausedReason() or answeredRids[rid] or hasChannelPriceQueued() then return end
        local sinceStr, digest = body:match("^([^,]+),(.*)$")
        local function handleS1()
            if pausedReason() or answeredRids[rid] then return end
            local diff, mine = nil, nil
            if sinceStr then
                diff, mine = computeSyncDiff(sinceStr, digest, senderKey)
            end
            if diff and not pausedReason() then
                local pInfo = Transport.peers[sender]
                if pInfo and pInfo.bnetID then
                    if hasBNetPriceQueued(pInfo.bnetID) then return end
                    answeredRids[rid] = clock()
                    pendingReplies[rid] = nil
                    local pkts = Transport:BroadcastScan(diff, false, rid, { bnetOnly = pInfo.bnetID })
                    if pkts > 0 and senderKey then
                        s1Answered[senderKey] = { reqDigest = digest, myDigest = mine, at = now() }
                    end
                    return
                end

                -- Multi-peer parallel S1 slice relay: only count freshly seen (< 90s) peers.
                local seenResp = {}
                local responders = {}
                local function addResp(nm)
                    local nk = normName(nm)
                    if nk and not seenResp[nk] then
                        seenResp[nk] = true
                        responders[#responders + 1] = { key = nk, name = nm }
                    end
                end
                local myName = AS:PlayerName()
                local myKey = normName(myName)
                addResp(myName)
                local freshCutoff = now() - Transport.RELAY_FRESH_TTL
                local online = Transport:GetOnlinePeers()
                for i = 1, #online do
                    local okPeer = normName(online[i].name)
                    if okPeer and okPeer ~= senderKey and (online[i].lastSeen or 0) >= freshCutoff then
                        addResp(online[i].name)
                    end
                end
                table.sort(responders, function(a, b) return a.key < b.key end)
                local numResp = #responders
                local myRank = 0
                for i = 1, numResp do
                    if responders[i].key == myKey then
                        myRank = i - 1
                        break
                    end
                end

                local sendDiff, sendRid, wait = diff, rid, 0.5 + math.random() * 3.0
                if numResp > 1 then
                    local myDiff = {}
                    for i = 1, #diff do
                        local r = diff[i]
                        if ((r.id % Transport.DIGEST_SLICES) % numResp) == myRank then
                            myDiff[#myDiff + 1] = r
                        end
                    end
                    sendDiff = myDiff
                    sendRid = rid .. "r" .. myRank
                    wait = 0.25 + myRank * 0.25
                end
                if #sendDiff > 0 then
                    pendingReplies[sendRid] = true
                    local function send()
                        if not pendingReplies[sendRid] or answeredRids[sendRid] then return end
                        pendingReplies[sendRid] = nil
                        local function markAnswered(sentPkts)
                            if sentPkts and sentPkts > 0 and senderKey then
                                s1Answered[senderKey] = { reqDigest = digest, myDigest = mine, at = now() }
                            end
                        end
                        local pkts = Transport:BroadcastScan(sendDiff, false, sendRid, { channelOnly = true, onDone = markAnswered })
                        markAnswered(pkts)
                    end
                    if C_Timer and C_Timer.After then C_Timer.After(wait, send) else send() end
                end
            end
        end
        if AS.USE_ASYNC then
            AS:RunAsync("s1_" .. tostring(senderKey or rid), handleS1)
        else
            handleS1()
        end
    end
end

function Transport:Report()
    local s = self.stats
    local lastTs = AS:LastSyncAt()
    local lastStr = lastTs and (AS.ClockText(lastTs, true) .. " (" .. AS.RelAge(lastTs, true) .. ")") or "never"
    AS:Print(string.format("peers=%d sent=%d recv=%d applied=%d outliers=%d muted=%d probes=%d/%d | lastSync=%s",
        #self:GetOnlinePeers(), s.sent, s.received, s.applied, s.droppedOutlier, s.muted,
        s.probesPassed, s.probesFailed, lastStr))
end

AS:On("PLAYER_LOGIN", function()
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
        pcall(C_ChatInfo.RegisterAddonMessagePrefix, Transport.PREFIX)
    end
    -- Delay joining the hidden channel so default zone channels (General/Trade) take slots 1-4 first.
    if C_Timer and C_Timer.After then
        joinPending = true
        joinAttempt = 0
        C_Timer.After(3.5, tryJoinChannel)
    else
        Transport:JoinChannel(false)
    end
    if mode() == "guild" then
        Transport:SendPresence(true)
    end
    if C_Timer and C_Timer.NewTicker then
        if flushTicker then flushTicker:Cancel() end
        flushTicker = C_Timer.NewTicker(0.15, function()
            Transport:FlushBurst(3)
            Transport:FlushBNetBurst(2)
        end)
        if presenceTicker then presenceTicker:Cancel() end
        presenceTicker = C_Timer.NewTicker(Transport.PRESENCE_EVERY, function()
            pruneCaches()
            Transport:SendPresence(false)
            if AS.UI and AS.UI.UpdateMinimapButton then
                AS.UI:UpdateMinimapButton()
            end
        end)
        if autoSyncTicker then autoSyncTicker:Cancel() end
        autoSyncTicker = C_Timer.NewTicker(Transport.AUTO_SYNC_EVERY, function()
            Transport:SchedulePeerSync(nil, 0.5)
        end)
    end
    Transport:ScanBNetFriends(true, true)
    Transport:ScheduleAutoStart()
end)

AS:On("PLAYER_ENTERING_WORLD", function()
    inWorld = true
    byteTokens = math.min(byteTokens, 600)
    holdUntil = math.max(holdUntil, clock() + 2.5)
    ensureChannelBelowZoneChannels()
end)

local function onBNAddonMessage(prefix, text, _, senderGameAccountID)
    if prefix ~= Transport.PREFIX or type(text) ~= "string" or not senderGameAccountID then return end
    local curMode = mode()
    if AS.IsSecret(text) or curMode == "off" or curMode == "guild" or AS:IsNeutralAH() then return end

    local myTag = AS:MarketTag()
    Transport.stats.received = Transport.stats.received + 1

    -- E1/E2 8-bit probe ping/pong over Battle.net
    local eTag, eRid, eBody = text:match("^E1,([^,]+),([^,]+),(.*)$")
    if eTag then
        if eTag == myTag then
            local echo = "E2," .. myTag .. "," .. eRid .. "," .. eBody
            Transport:EnqueueBNet(senderGameAccountID, echo, true)
            Transport:FlushBNetBurst(2)
        end
        return
    end
    local e2Tag, e2Rid, e2Body = text:match("^E2,([^,]+),([^,]+),(.*)$")
    if e2Tag then
        if e2Tag == myTag then
            handleBNetProbeEcho(e2Rid, e2Body, senderGameAccountID)
        end
        return
    end

    -- H1 presence over Battle.net (may include trailing sender full name)
    local hTag, hVer, hEnc, hItems, hReply, hName = text:match("^H1,([^,]+),([^,]+),([^,]+),([^,]+),([01]),?(.*)$")
    if hTag then
        if hTag ~= myTag then return end
        local peerName = stripRealm(safeStr(hName)) or resolveBNetSenderName(senderGameAccountID)
        if isMe(peerName) or Transport:IsMuted(peerName) then return end
        local bp = touchBNetPeer(senderGameAccountID, peerName)
        touchPeer(peerName, {
            version = hVer,
            enc = hEnc == "8" and "8bit" or "ascii",
            items = Codec.N36(hItems) or 0,
            bnetID = senderGameAccountID,
            via = "bnet",
        })
        AS:Fire("NET_FX", "rx", peerName, "BNET", 0)
        if hReply == "1" and not pausedReason() then
            local count = AS.Bridge and AS.Bridge:GetDBItemCount() or 0
            local reply = buildBNetH1(senderGameAccountID, count, "0", AS:PlayerName())
            Transport:EnqueueBNet(senderGameAccountID, reply, true)
            Transport:FlushBNetOne()
        end
        if (not bp.probed or (bp.enc ~= "8bit" and (now() - (bp.probedAt or 0)) >= 120)) and not pausedReason() then
            Transport:StartBNetProbe(senderGameAccountID)
        end
        return
    end

    -- X1 sync abort over Battle.net
    local xTag, xRid = text:match("^X1,([^,]+),([^,]+)")
    if xTag then
        if xTag ~= myTag then return end
        local existingBp = Transport.bnetPeers[senderGameAccountID]
        local peerName = (existingBp and existingBp.name) or resolveBNetSenderName(senderGameAccountID)
        if isMe(peerName) or Transport:IsMuted(peerName) then return end
        local owner = s1Requesters[xRid]
        if not owner or owner.bnetID ~= senderGameAccountID then return end
        local dropped = dropQueuedReplies(xRid, senderGameAccountID)
        if dropped > 0 then
            AS:Debug(string.format("Aborted %d queued BNet sync packets for %s (%s).", dropped, tostring(peerName), tostring(xRid)))
            AS:Fire("STATS_UPDATED")
        end
        return
    end

    -- F1 full-scan metadata over Battle.net
    local fTag, fRid, fMin, fCount = text:match("^F1,([^,]+),([^,]+),([^,]+),([^,]+)$")
    if fTag then
        if fTag ~= myTag then return end
        local existingBp = Transport.bnetPeers[senderGameAccountID]
        local peerName = (existingBp and existingBp.name) or resolveBNetSenderName(senderGameAccountID)
        if isMe(peerName) or Transport:IsMuted(peerName) then return end
        touchBNetPeer(senderGameAccountID, peerName)
        handleInboundFullMeta(peerName, fRid, fMin, fCount)
        return
    end

    -- S1 sync request over Battle.net
    local sTag, sRid, sSince, sDigest = text:match("^S1,([^,]+),([^,]+),([^,]+),(.*)$")
    if sTag then
        if sTag ~= myTag or pausedReason() or answeredRids[sRid] or hasBNetPriceQueued(senderGameAccountID) then return end
        local existingBp = Transport.bnetPeers[senderGameAccountID]
        local peerName = (existingBp and existingBp.name) or resolveBNetSenderName(senderGameAccountID)
        if isMe(peerName) or Transport:IsMuted(peerName) then return end
        touchBNetPeer(senderGameAccountID, peerName)
        answeredRids[sRid] = clock()
        local senderKey = normName(peerName)
        if senderKey and sRid then
            s1Requesters[sRid] = { senderKey = senderKey, bnetID = senderGameAccountID, at = clock() }
        end
        local function handleBNetS1()
            local diff, mine = computeSyncDiff(sSince, sDigest, senderKey)
            if diff and not pausedReason() then
                local pkts = Transport:BroadcastScan(diff, false, sRid, { bnetOnly = senderGameAccountID })
                if pkts > 0 and senderKey then
                    s1Answered[senderKey] = { reqDigest = sDigest, myDigest = mine, at = now() }
                end
            end
        end
        if AS.USE_ASYNC then
            AS:RunAsync("s1bn_" .. tostring(senderGameAccountID), handleBNetS1)
        else
            handleBNetS1()
        end
        return
    end

    -- P1 / P2 / P4 packed price batch over Battle.net
    if isPricePacket(text) then
        local pkt = Codec.UnpackPacket(text)
        if not pkt or pkt.tag ~= myTag then return end
        local existingBp = Transport.bnetPeers[senderGameAccountID]
        local peerName = (existingBp and existingBp.name) or resolveBNetSenderName(senderGameAccountID)
        if isMe(peerName) or Transport:IsMuted(peerName) then return end
        touchBNetPeer(senderGameAccountID, peerName)
        handleInboundPrices(peerName, text, pkt, "Battle.net", senderGameAccountID, false)
    end
end

AS:On("CHAT_MSG_ADDON", onAddonMessage)
AS:On("BN_CHAT_MSG_ADDON", onBNAddonMessage)
AS:On("CHAT_MSG_CHANNEL_NOTICE", onChannelNotice)
AS:On("CHAT_MSG_CHANNEL_NOTICE_USER", onNoticeUser)
AS:On("CHANNEL_UI_UPDATE", function()
    if Transport.channelName then
        local prev = Transport.channelID
        Transport.channelID = resolveChannelID(Transport.channelName)
        if Transport.channelID then
            hideChannelFromChat(Transport.channelName)
            ensureChannelBelowZoneChannels()
        end
        if Transport.channelID ~= prev then
            AS:Fire("STATS_UPDATED")
        end
    end
end)

AS:RegisterCallback("SETTINGS_CHANGED", function()
    local curMode = mode()
    if curMode == "auto" then
        if not Transport.channelBlocked and not Transport.channelID then Transport:JoinChannel(false) end
        if Transport.channelID then Transport:StartProbe() end
        Transport:SendPresence(true)
    elseif curMode == "bnet" then
        Transport:LeaveChannel()
        clearQueueList(queue)
        Transport:ScanBNetFriends(true, true)
    elseif curMode == "guild" then
        Transport:LeaveChannel()
        clearQueueList(bnetQueue)
        Transport:SendPresence(true)
    elseif curMode == "off" then
        Transport:LeaveChannel()
        Transport:ClearQueue()
    end
    AS:Fire("STATS_UPDATED")
end)
