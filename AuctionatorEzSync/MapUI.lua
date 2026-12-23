-- AuctionatorEzSync: lightweight pseudo-3D rotating Arcane Globe (armillary sphere).
-- Fibonacci-sphere peer layout for up to 32 simultaneous connections, throttled to ~20 Hz so it never lags.
local _, AS = ...

local MapUI = {
    frame = nil,
    canvas = nil,
    center = nil,
    horizonLines = {},
    arcLines = {},      -- 3 rotating great-circle rings (equator + 2 tilted meridians)
    peerNodes = {},
    peerLinks = {},
    peerByName = {},
    linkFlash = {},     -- peerName -> { t, dur, r, g, b }
    orbs = {},
    ripples = {},
    popups = {},
    emptyText = nil,
    animTime = 0,
    accumDt = 0,
    yaw = 0.45,
    pitch = 0.28,
    dragging = false,
    dragX = 0,
    dragY = 0,
    layoutW = 0,
    layoutH = 0,
    radius = 120,
    baseLevel = 2,
    overflowCount = 0,
}
AS.MapUI = MapUI

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local MAX_NODES = 32
local MAX_ORBS = 20
local MAX_RIPPLES = 6
local MAX_POPUPS = 6
local HORIZON_SEGS = 28
local ARC_SEGS = 18
local TWO_PI = math.pi * 2
local GOLDEN_ANGLE = math.pi * (3 - math.sqrt(5))
local ANIM_INTERVAL = 0.05 -- 20 Hz cap: negligible CPU overhead

local PEER_ICONS = {
    "Interface\\Icons\\INV_Misc_Coin_01",
    "Interface\\Icons\\INV_Misc_Bag_10_Green",
    "Interface\\Icons\\INV_Misc_Book_09",
    "Interface\\Icons\\INV_Misc_Gem_Pearl_04",
}

local TEX_STAR = "Interface\\Cooldown\\star4"
local TEX_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local TEX_CENTER_ICON = "Interface\\Icons\\INV_Misc_Coin_02"
local TEX_MARBLE = "Interface\\FrameGeneral\\UI-Background-Marble"
local TEX_BORDER = "Interface\\Tooltips\\UI-Tooltip-Border"

-- Precomputed unit-circle unit vectors for the 3 rotating armillary arcs.
local ARC_POINTS = {}
do
    local cos, sin = math.cos, math.sin
    -- Ring 1: Equator (y = 0)
    local r1 = {}
    for i = 0, ARC_SEGS do
        local a = (i / ARC_SEGS) * TWO_PI
        r1[i + 1] = { cos(a), 0, sin(a) }
    end
    -- Ring 2: Prime meridian (x = 0)
    local r2 = {}
    for i = 0, ARC_SEGS do
        local a = (i / ARC_SEGS) * TWO_PI
        r2[i + 1] = { 0, sin(a), cos(a) }
    end
    -- Ring 3: Tilted meridian (z = 0, rotated 60 deg around Y)
    local r3 = {}
    local c60, s60 = cos(math.pi / 3), sin(math.pi / 3)
    for i = 0, ARC_SEGS do
        local a = (i / ARC_SEGS) * TWO_PI
        local px, py = cos(a), sin(a)
        r3[i + 1] = { px * c60, py, px * s60 }
    end
    ARC_POINTS = { r1, r2, r3 }
end

local function applyCircleMask(parent, icon)
    if parent.CreateMaskTexture and icon.AddMaskTexture then
        local mask = parent:CreateMaskTexture()
        mask:SetTexture(TEX_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        mask:SetAllPoints(icon)
        icon:AddMaskTexture(mask)
    end
end

local function addMedallionRings(parent, iconSize, rimR, rimG, rimB)
    local outer = parent:CreateTexture(nil, "BORDER", nil, 0)
    outer:SetTexture(TEX_MASK)
    outer:SetSize(iconSize + 6, iconSize + 6)
    outer:SetPoint("CENTER", parent, "CENTER", 0, 0)
    outer:SetVertexColor(rimR, rimG, rimB, 1)

    local inner = parent:CreateTexture(nil, "BORDER", nil, 1)
    inner:SetTexture(TEX_MASK)
    inner:SetSize(iconSize + 2, iconSize + 2)
    inner:SetPoint("CENTER", parent, "CENTER", 0, 0)
    inner:SetVertexColor(0.14, 0.10, 0.06, 1)
    return outer, inner
end

local function hashStr(s)
    local h = 17
    s = tostring(s or "")
    for i = 1, #s do
        h = (h * 31 + s:byte(i)) % 1000003
    end
    return h
end

local function relAge(ts)
    local d = math.max(0, time() - (ts or 0))
    if d < 5 then return "just now" end
    if d < 60 then return d .. "s ago" end
    if d < 3600 then return math.floor(d / 60) .. "m ago" end
    return math.floor(d / 3600) .. "h ago"
end

local function fmtCount(n)
    n = math.floor(n or 0)
    if n >= 1000 then
        return (string.format("%.1fk", n / 1000):gsub("%.0k", "k"))
    end
    return tostring(n)
end

local function makeLine(parent, layer, thick, r, g, b, a)
    if type(parent.CreateLine) ~= "function" then return nil end
    local l = parent:CreateLine(nil, layer)
    if l.SetThickness then l:SetThickness(thick or 1) end
    if l.SetColorTexture then l:SetColorTexture(r, g, b, a) end
    return l
end

-- Fast 3D rotation around Y (yaw) then X (pitch).
local function project3D(x, y, z, cy, sy, cp, sp, rad)
    local x1 = x * cy + z * sy
    local z1 = -x * sy + z * cy
    local y2 = y * cp - z1 * sp
    local z2 = y * sp + z1 * cp
    local persp = 0.88 + 0.18 * z2
    return x1 * rad * persp, y2 * rad * persp, z2
end

-- Evenly distribute n points on a unit sphere via Fibonacci spiral.
local function spherePoint(idx, total)
    if total <= 1 then return 0.72, 0.28, 0.63 end
    local y = 1 - ((idx - 0.5) / total) * 1.65 -- keep slightly away from exact poles for clean labels
    if y > 0.82 then y = 0.82 elseif y < -0.82 then y = -0.82 end
    local r = math.sqrt(math.max(0, 1 - y * y))
    local theta = GOLDEN_ANGLE * idx
    return math.cos(theta) * r, y, math.sin(theta) * r
end

---------------------------------------------------------------------------
-- Pool constructors
---------------------------------------------------------------------------
local function buildSphereWireframe(canvas)
    MapUI.horizonLines = {}
    for i = 1, HORIZON_SEGS do
        local l = makeLine(canvas, "BACKGROUND", 1.3, 0.82, 0.68, 0.34, 0.28)
        if l then MapUI.horizonLines[i] = l end
    end

    MapUI.arcLines = {}
    for rIdx = 1, 3 do
        local segs = {}
        for i = 1, ARC_SEGS do
            local l = makeLine(canvas, "BACKGROUND", 1.0, 0.76, 0.62, 0.30, 0.14)
            if l then segs[i] = l end
        end
        MapUI.arcLines[rIdx] = segs
    end
end

local function buildCenter(canvas)
    local c = CreateFrame("Frame", nil, canvas)
    c:SetSize(60, 60)
    c:SetPoint("CENTER", canvas, "CENTER", 0, 0)

    local glow = c:CreateTexture(nil, "BACKGROUND")
    glow:SetTexture(TEX_STAR)
    if glow.SetBlendMode then glow:SetBlendMode("ADD") end
    glow:SetSize(88, 88)
    glow:SetPoint("CENTER", c, "CENTER", 0, 0)
    glow:SetVertexColor(1.0, 0.82, 0.36, 0.40)

    addMedallionRings(c, 40, 0.92, 0.75, 0.32)

    local icon = c:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(TEX_CENTER_ICON)
    icon:SetSize(40, 40)
    icon:SetPoint("CENTER", c, "CENTER", 0, 0)
    if icon.SetTexCoord then icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
    applyCircleMask(c, icon)

    local nameLbl = c:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameLbl:SetPoint("TOP", c, "BOTTOM", 0, -2)
    nameLbl:SetText(AS:PlayerName())

    local subLbl = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subLbl:SetPoint("TOP", nameLbl, "BOTTOM", 0, -1)
    subLbl:SetTextColor(0.95, 0.88, 0.70, 0.9)
    subLbl:SetText("0 items")

    c._glow = glow
    c._icon = icon
    c._name = nameLbl
    c._sub = subLbl
    MapUI.center = c
end

local function buildPeerPools(canvas)
    MapUI.peerLinks = {}
    MapUI.peerNodes = {}
    for i = 1, MAX_NODES do
        local link = makeLine(canvas, "ARTWORK", 1.5, 0.68, 0.54, 0.28, 0.36)
        if link then link:Hide() end
        MapUI.peerLinks[i] = link

        local node = CreateFrame("Button", nil, canvas)
        node:SetSize(34, 34)
        node:EnableMouse(true)

        local glow = node:CreateTexture(nil, "BACKGROUND")
        glow:SetTexture(TEX_STAR)
        if glow.SetBlendMode then glow:SetBlendMode("ADD") end
        glow:SetSize(50, 50)
        glow:SetPoint("CENTER", node, "CENTER", 0, 0)
        glow:SetVertexColor(0.32, 0.88, 0.60, 0.20)

        local outer, _ = addMedallionRings(node, 24, 0.82, 0.66, 0.30)

        local icon = node:CreateTexture(nil, "ARTWORK")
        icon:SetSize(24, 24)
        icon:SetPoint("CENTER", node, "CENTER", 0, 0)
        if icon.SetTexCoord then icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
        applyCircleMask(node, icon)

        local nameLbl = node:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        nameLbl:SetPoint("TOP", node, "BOTTOM", 0, -1)
        nameLbl:SetTextColor(1.0, 0.93, 0.72, 1)

        local subLbl = node:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        subLbl:SetPoint("TOP", nameLbl, "BOTTOM", 0, -1)
        subLbl:SetTextColor(0.55, 0.92, 0.68, 0.95)

        node:SetScript("OnEnter", function(selfNode)
            local p = selfNode._peer
            if not p or not GameTooltip or not GameTooltip.SetOwner then return end
            GameTooltip:SetOwner(selfNode, "ANCHOR_RIGHT")
            GameTooltip:AddLine(tostring(p.name), 1.0, 0.82, 0.0)
            local encText = p.enc == "8bit" and "8-bit Binary" or (p.enc == "ascii" and "Base91 ASCII" or "Auto")
            local viaText = p.via == "bnet" and "BNet Turbo (4KB)" or "Realm / Guild"
            GameTooltip:AddDoubleLine("Transport:", viaText, 0.82, 0.76, 0.62, p.via == "bnet" and 0.72 or 0.95, p.via == "bnet" and 0.52 or 0.88, p.via == "bnet" and 1.0 or 0.70)
            GameTooltip:AddDoubleLine("Version:", "v" .. tostring(p.version or "?"), 0.82, 0.76, 0.62, 1, 1, 1)
            GameTooltip:AddDoubleLine("Encoding:", encText, 0.82, 0.76, 0.62, 0.50, 0.90, 0.70)
            GameTooltip:AddDoubleLine("Items Known:", fmtCount(p.items or 0), 0.82, 0.76, 0.62, 1, 1, 1)
            GameTooltip:AddDoubleLine("Received From:", fmtCount(p.shared or 0), 0.82, 0.76, 0.62, 0.36, 0.92, 0.54)
            GameTooltip:AddDoubleLine("Last Seen:", relAge(p.lastSeen), 0.82, 0.76, 0.62, 0.95, 0.88, 0.70)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Click to pulse sync with this ally.", 0.62, 0.80, 1.0)
            GameTooltip:Show()
        end)
        node:SetScript("OnLeave", function()
            if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
        end)
        node:SetScript("OnClick", function(selfNode)
            local p = selfNode._peer
            if not p then return end
            MapUI:FlashLink(p.name, 0.52, 0.76, 1.0, 1.3)
            MapUI:SpawnRipple(selfNode._x or 0, selfNode._y or 0, 0.52, 0.76, 1.0, 1.0)
            if AS.Transport then
                AS.Transport:SendPresence(true)
                AS.Transport:RequestSync()
            end
        end)

        node._glow = glow
        node._rim = outer
        node._icon = icon
        node._name = nameLbl
        node._sub = subLbl
        node._x, node._y, node._z = 0, 0, 0
        node._sx, node._sy, node._sz = 0, 0, 1
        node:Hide()
        MapUI.peerNodes[i] = node
    end
end

local function buildFxPools(canvas)
    MapUI.orbs = {}
    for i = 1, MAX_ORBS do
        local o = canvas:CreateTexture(nil, "OVERLAY")
        o:SetTexture(TEX_STAR)
        if o.SetBlendMode then o:SetBlendMode("ADD") end
        o:SetSize(18, 18)
        o:Hide()
        MapUI.orbs[i] = { tex = o, active = false, t = 0, dur = 0.8, peerName = nil, toCenter = false, x0 = 0, y0 = 0, x1 = 0, y1 = 0, r = 1, g = 0.85, b = 0.35 }
    end

    MapUI.ripples = {}
    for i = 1, MAX_RIPPLES do
        local r = canvas:CreateTexture(nil, "ARTWORK")
        r:SetTexture(TEX_STAR)
        if r.SetBlendMode then r:SetBlendMode("ADD") end
        r:SetSize(28, 28)
        r:Hide()
        MapUI.ripples[i] = { tex = r, active = false, t = 0, dur = 1.0, x = 0, y = 0, maxSize = 100 }
    end

    MapUI.popups = {}
    for i = 1, MAX_POPUPS do
        local fs = canvas:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        fs:Hide()
        MapUI.popups[i] = { fs = fs, active = false, t = 0, dur = 1.25, x = 0, y = 0 }
    end
end

---------------------------------------------------------------------------
-- FX spawners
---------------------------------------------------------------------------
function MapUI:FlashLink(peerName, r, g, b, dur)
    if not peerName then return end
    self.linkFlash[peerName] = { t = 0, dur = dur or 1.4, r = r, g = g, b = b }
end

function MapUI:SpawnOrb(x0, y0, x1, y1, r, g, b, dur, peerName, toCenter)
    for i = 1, MAX_ORBS do
        local o = self.orbs[i]
        if o and not o.active then
            o.active = true
            o.t = 0
            o.dur = dur or 0.82
            o.x0, o.y0, o.x1, o.y1 = x0, y0, x1, y1
            o.peerName = peerName
            o.toCenter = toCenter == true
            o.r, o.g, o.b = r, g, b
            o.tex:SetVertexColor(r, g, b, 0.95)
            o.tex:ClearAllPoints()
            o.tex:SetPoint("CENTER", self.canvas, "CENTER", x0, y0)
            o.tex:Show()
            return
        end
    end
end

function MapUI:SpawnRipple(x, y, r, g, b, dur)
    for i = 1, MAX_RIPPLES do
        local rp = self.ripples[i]
        if rp and not rp.active then
            rp.active = true
            rp.t = 0
            rp.dur = dur or 1.0
            rp.x, rp.y = x, y
            rp.tex:SetVertexColor(r, g, b, 0.65)
            rp.tex:ClearAllPoints()
            rp.tex:SetPoint("CENTER", self.canvas, "CENTER", x, y)
            rp.tex:SetSize(22, 22)
            rp.tex:Show()
            return
        end
    end
end

function MapUI:SpawnPopup(text, x, y, r, g, b)
    for i = 1, MAX_POPUPS do
        local p = self.popups[i]
        if p and not p.active then
            p.active = true
            p.t = 0
            p.dur = 1.25
            p.x, p.y = x, y
            p.fs:SetTextColor(r, g, b, 1)
            p.fs:SetText(text)
            p.fs:ClearAllPoints()
            p.fs:SetPoint("CENTER", self.canvas, "CENTER", x, y)
            p.fs:Show()
            return
        end
    end
end

function MapUI:OnNetFX(dir, peerName, kind, count)
    if not self.canvas or not self.canvas:IsVisible() then return end

    if dir == "tx" then
        local r, g, b = 1.0, 0.80, 0.25
        if kind == "BNET" then
            r, g, b = 0.68, 0.48, 1.0
        elseif kind == "S1" or kind == "H1" then
            r, g, b = 0.45, 0.78, 1.0
        end
        local spawned = 0
        for name, node in pairs(self.peerByName) do
            if node and node:IsShown() then
                if kind ~= "BNET" or (node._peer and node._peer.via == "bnet") then
                    self:SpawnOrb(0, 0, node._x or 0, node._y or 0, r, g, b, 0.85, name, false)
                    self:FlashLink(name, r, g, b, 1.4)
                    spawned = spawned + 1
                    if spawned >= 8 then break end -- cap simultaneous orb spawns on huge realms
                end
            end
        end
        if spawned == 0 or kind == "S1" or kind == "H1" then
            self:SpawnRipple(0, 0, r, g, b, 1.05)
        end
    elseif dir == "rx" then
        local r, g, b = 0.28, 0.94, 0.56
        if kind == "BNET" then
            r, g, b = 0.68, 0.48, 1.0
        elseif kind == "H1" or kind == "S1" then
            r, g, b = 0.55, 0.78, 1.0
        end
        local node = peerName and self.peerByName[peerName]
        if node and node:IsShown() then
            self:SpawnOrb(node._x or 0, node._y or 0, 0, 0, r, g, b, 0.80, peerName, true)
            self:FlashLink(peerName, r, g, b, 1.4)
        else
            self:SpawnRipple(0, 0, r, g, b, 0.95)
        end
        if (kind == "P1" or kind == "P2" or kind == "P3" or kind == "P4" or kind == "BNET") and (count or 0) > 0 then
            self:SpawnRipple(0, 0, r, g, b, 0.9)
            self:SpawnPopup("+" .. tostring(count), 0, 36, r, math.min(1, g + 0.15), math.min(1, b + 0.15))
        end
    end
end

---------------------------------------------------------------------------
-- 3D projection pass (throttled ~20 Hz)
---------------------------------------------------------------------------
function MapUI:RenderSphere(dt)
    local canvas = self.canvas
    if not canvas then return end
    local rad = self.radius
    local cy, sy = math.cos(self.yaw), math.sin(self.yaw)
    local cp, sp = math.cos(self.pitch), math.sin(self.pitch)

    -- 1) Rotate 3 armillary great-circle arcs
    for rIdx = 1, 3 do
        local segs = self.arcLines[rIdx]
        local pts = ARC_POINTS[rIdx]
        if segs and pts then
            local p0x, p0y, p0z = project3D(pts[1][1], pts[1][2], pts[1][3], cy, sy, cp, sp, rad)
            for i = 1, ARC_SEGS do
                local p1 = pts[i + 1]
                local p1x, p1y, p1z = project3D(p1[1], p1[2], p1[3], cy, sy, cp, sp, rad)
                local l = segs[i]
                if l and l.SetStartPoint and l.SetEndPoint then
                    l:SetStartPoint("CENTER", canvas, p0x, p0y)
                    l:SetEndPoint("CENTER", canvas, p1x, p1y)
                    if l.SetColorTexture then
                        local avgDepth = ((p0z + p1z) * 0.5 + 1) * 0.5
                        l:SetColorTexture(0.76, 0.62, 0.30, 0.06 + avgDepth * 0.20)
                    end
                end
                p0x, p0y, p0z = p1x, p1y, p1z
            end
        end
    end

    -- 2) Project peer nodes onto the rotating Fibonacci sphere with depth cueing
    local baseLvl = self.baseLevel
    for i = 1, MAX_NODES do
        local node = self.peerNodes[i]
        local link = self.peerLinks[i]
        if node and node:IsShown() and node._peer then
            local x, y, z = project3D(node._sx, node._sy, node._sz, cy, sy, cp, sp, rad)
            node._x, node._y, node._z = x, y, z
            local depth = (z + 1) * 0.5 -- 0 = back, 1 = front
            local scale = 0.78 + depth * 0.28
            local alpha = 0.42 + depth * 0.58

            node:ClearAllPoints()
            node:SetPoint("CENTER", canvas, "CENTER", x, y)
            if node.SetScale then node:SetScale(scale) end
            if node.SetAlpha then node:SetAlpha(alpha) end
            if node.SetFrameLevel then
                node:SetFrameLevel(z >= 0 and (baseLvl + 6) or (baseLvl + 1))
            end

            if link and link.SetEndPoint then
                link:SetEndPoint("CENTER", canvas, x, y)
                local fl = self.linkFlash[node._peer.name]
                if fl then
                    fl.t = fl.t + dt
                    local frac = 1 - (fl.t / fl.dur)
                    if frac <= 0 then
                        self.linkFlash[node._peer.name] = nil
                        if link.SetThickness then link:SetThickness(1.0 + depth * 0.9) end
                        if link.SetColorTexture then link:SetColorTexture(0.68, 0.54, 0.28, 0.14 + depth * 0.30) end
                    else
                        if link.SetThickness then link:SetThickness(1.6 + frac * 1.9) end
                        if link.SetColorTexture then link:SetColorTexture(fl.r, fl.g, fl.b, 0.35 + frac * 0.62) end
                    end
                else
                    local isBn = node._peer.via == "bnet"
                    if link.SetThickness then link:SetThickness(0.9 + depth * 0.9) end
                    if link.SetColorTexture then
                        if isBn then
                            link:SetColorTexture(0.68, 0.48, 1.0, 0.18 + depth * 0.36)
                        else
                            link:SetColorTexture(0.68, 0.54, 0.28, 0.14 + depth * 0.30)
                        end
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Layout & peer binding
---------------------------------------------------------------------------
function MapUI:Layout()
    local canvas = self.canvas
    if not canvas then return end
    local w = canvas.GetWidth and canvas:GetWidth() or 540
    local h = canvas.GetHeight and canvas:GetHeight() or 320
    if w < 100 or h < 100 then w, h = 540, 320 end
    self.layoutW, self.layoutH = w, h
    self.radius = math.min(w, h) * 0.40
    if canvas.GetFrameLevel then
        self.baseLevel = canvas:GetFrameLevel() or 2
    end
    if self.center and self.center.SetFrameLevel then
        self.center:SetFrameLevel(self.baseLevel + 4)
    end

    -- Static outer horizon circle
    local rad = self.radius
    for i = 1, HORIZON_SEGS do
        local l = self.horizonLines[i]
        if l and l.SetStartPoint and l.SetEndPoint then
            local a0 = ((i - 1) / HORIZON_SEGS) * TWO_PI
            local a1 = (i / HORIZON_SEGS) * TWO_PI
            l:SetStartPoint("CENTER", canvas, math.cos(a0) * rad, math.sin(a0) * rad)
            l:SetEndPoint("CENTER", canvas, math.cos(a1) * rad, math.sin(a1) * rad)
        end
    end

    self:SyncPeers()
    self:RenderSphere(0)
end

function MapUI:SyncPeers()
    local canvas = self.canvas
    if not canvas then return end
    local peers = AS.Transport and AS.Transport:GetOnlinePeers() or {}
    local myCount = AS.Bridge and AS.Bridge:GetDBItemCount() or 0
    if self.center then
        self.center._name:SetText(AS:PlayerName())
        self.center._sub:SetText(fmtCount(myCount) .. " items")
    end

    self.peerByName = {}
    local total = #peers
    local n = math.min(total, MAX_NODES)
    self.overflowCount = math.max(0, total - n)

    for i = 1, MAX_NODES do
        local node = self.peerNodes[i]
        local link = self.peerLinks[i]
        local p = i <= n and peers[i] or nil
        if p then
            local sx, sy, sz = spherePoint(i, n)
            node._peer = p
            node._sx, node._sy, node._sz = sx, sy, sz
            local iconIdx = (hashStr(p.name) % #PEER_ICONS) + 1
            node._icon:SetTexture(PEER_ICONS[iconIdx])
            if node._rim then
                if p.via == "bnet" then
                    node._rim:SetVertexColor(0.70, 0.48, 1.0, 1)
                else
                    node._rim:SetVertexColor(0.82, 0.66, 0.30, 1)
                end
            end
            node._name:SetText(p.name)
            if (p.shared or 0) > 0 then
                node._sub:SetText("+" .. fmtCount(p.shared))
            else
                node._sub:SetText("v" .. tostring(p.version or "?"))
            end
            node:Show()

            if link and link.SetStartPoint then
                link:SetStartPoint("CENTER", canvas, 0, 0)
                link:Show()
            end
            self.peerByName[p.name] = node
        else
            node._peer = nil
            node:Hide()
            if link then link:Hide() end
        end
    end

    if self.emptyText then
        if n == 0 then
            local lbl = AS.Transport and (AS.Transport:StatusLabel()) or "network"
            self.emptyText:SetText("Awaiting allies on " .. tostring(lbl) .. "... Drag globe to spin or click Ping Allies.")
            self.emptyText:Show()
        elseif self.overflowCount > 0 then
            self.emptyText:SetText(string.format("Showing %d of %d allies (+%d more) – drag globe to spin", n, total, self.overflowCount))
            self.emptyText:Show()
        else
            self.emptyText:SetText("Drag globe to spin · Click an ally to sync")
            self.emptyText:Show()
        end
    end
end

---------------------------------------------------------------------------
-- Animation loop (runs only while visible, capped at ~20 Hz)
---------------------------------------------------------------------------
function MapUI:Step(dt)
    if not self.canvas or not self.canvas:IsVisible() then return end
    if dt > 0.1 then dt = 0.1 end
    self.animTime = self.animTime + dt
    self.accumDt = self.accumDt + dt
    if self.accumDt < ANIM_INTERVAL then return end
    local stepDt = self.accumDt
    self.accumDt = 0

    if self.dragging and GetCursorPosition then
        local cx, cy = GetCursorPosition()
        local dx = cx - self.dragX
        local dy = cy - self.dragY
        self.dragX, self.dragY = cx, cy
        self.yaw = self.yaw + dx * 0.012
        self.pitch = math.max(-1.1, math.min(1.1, self.pitch + dy * 0.010))
    else
        self.yaw = self.yaw + stepDt * 0.14
        self.pitch = 0.28 + 0.09 * math.sin(self.animTime * 0.35)
    end

    -- Soft center medallion glow breathing
    if self.center and self.center._glow then
        local pulse = 0.36 + 0.12 * math.sin(self.animTime * 2.0)
        self.center._glow:SetVertexColor(1.0, 0.82, 0.36, pulse)
    end

    self:RenderSphere(stepDt)

    -- Animate streaking orbs (tracking live 3D peer coords)
    for i = 1, MAX_ORBS do
        local o = self.orbs[i]
        if o and o.active then
            o.t = o.t + stepDt
            local f = o.t / o.dur
            if f >= 1 then
                o.active = false
                o.tex:Hide()
            else
                local node = o.peerName and self.peerByName[o.peerName]
                if node and node:IsShown() then
                    if o.toCenter then
                        o.x0, o.y0 = node._x or o.x0, node._y or o.y0
                    else
                        o.x1, o.y1 = node._x or o.x1, node._y or o.y1
                    end
                end
                local x = o.x0 + (o.x1 - o.x0) * f
                local y = o.y0 + (o.y1 - o.y0) * f
                local sz = 14 + math.sin(f * math.pi) * 8
                o.tex:SetSize(sz, sz)
                o.tex:SetVertexColor(o.r, o.g, o.b, 0.95 - f * 0.25)
                o.tex:ClearAllPoints()
                o.tex:SetPoint("CENTER", self.canvas, "CENTER", x, y)
            end
        end
    end

    -- Animate expanding rune ripples
    for i = 1, MAX_RIPPLES do
        local rp = self.ripples[i]
        if rp and rp.active then
            rp.t = rp.t + stepDt
            local f = rp.t / rp.dur
            if f >= 1 then
                rp.active = false
                rp.tex:Hide()
            else
                local sz = 22 + f * rp.maxSize
                rp.tex:SetSize(sz, sz)
                rp.tex:SetAlpha(0.65 * (1 - f))
            end
        end
    end

    -- Animate floating "+N" text popups
    for i = 1, MAX_POPUPS do
        local p = self.popups[i]
        if p and p.active then
            p.t = p.t + stepDt
            local f = p.t / p.dur
            if f >= 1 then
                p.active = false
                p.fs:Hide()
            else
                p.fs:ClearAllPoints()
                p.fs:SetPoint("CENTER", self.canvas, "CENTER", p.x, p.y + f * 28)
                p.fs:SetAlpha(1 - f)
            end
        end
    end
end

---------------------------------------------------------------------------
-- Create mounted inside parent page frame
---------------------------------------------------------------------------
function MapUI:Create(parent)
    if self.frame then return self.frame end

    local holder = CreateFrame("Frame", nil, parent)
    holder:SetPoint("TOPLEFT", 12, -2)
    holder:SetPoint("BOTTOMRIGHT", -12, 8)
    self.frame = holder

    local canvas = CreateFrame("Frame", "AuctionatorEzSyncLeylineCanvas", holder, BACKDROP_TEMPLATE)
    canvas:SetPoint("TOPLEFT", 0, 0)
    canvas:SetPoint("BOTTOMRIGHT", 0, 28)
    canvas:EnableMouse(true)
    if canvas.SetBackdrop then
        canvas:SetBackdrop({
            bgFile = TEX_MARBLE,
            edgeFile = TEX_BORDER,
            tile = true,
            tileSize = 256,
            edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        canvas:SetBackdropColor(0.24, 0.20, 0.27, 0.96)
        canvas:SetBackdropBorderColor(0.72, 0.58, 0.30, 1.0)
    end
    canvas:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" and GetCursorPosition then
            MapUI.dragging = true
            MapUI.dragX, MapUI.dragY = GetCursorPosition()
        end
    end)
    canvas:SetScript("OnMouseUp", function()
        MapUI.dragging = false
    end)
    canvas:SetScript("OnHide", function()
        MapUI.dragging = false
    end)
    self.canvas = canvas

    buildSphereWireframe(canvas)
    buildCenter(canvas)
    buildPeerPools(canvas)
    buildFxPools(canvas)

    local emptyText = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    emptyText:SetPoint("BOTTOM", canvas, "BOTTOM", 0, 10)
    emptyText:SetTextColor(0.88, 0.80, 0.60, 0.88)
    emptyText:SetText("Awaiting allies...")
    self.emptyText = emptyText

    local legend = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    legend:SetPoint("BOTTOMLEFT", 4, 6)
    legend:SetText("|cffffcc33Gold:|r Sent   |cff48ef8eEmerald:|r Recv   |cffad7affViolet:|r BNet Turbo   |cff73c2ffBlue:|r Sync")

    local okBtn, pingBtn = pcall(CreateFrame, "Button", nil, holder, "UIPanelButtonTemplate")
    if not okBtn or not pingBtn then
        pingBtn = CreateFrame("Button", nil, holder, BACKDROP_TEMPLATE)
    end
    pingBtn:SetSize(96, 22)
    pingBtn:SetPoint("BOTTOMRIGHT", 0, 2)
    if pingBtn.SetText then pingBtn:SetText("Ping Allies") end
    pingBtn:SetScript("OnClick", function()
        MapUI:SpawnRipple(0, 0, 0.52, 0.78, 1.0, 1.05)
        if AS.Transport then
            AS.Transport:SendPresence(true)
        end
    end)

    canvas:SetScript("OnUpdate", function(_, dt)
        MapUI:Step(dt)
    end)
    canvas:SetScript("OnShow", function()
        MapUI:Layout()
    end)

    self:Layout()
    return holder
end

AS:RegisterCallback("NET_FX", function(dir, peerName, kind, count)
    MapUI:OnNetFX(dir, peerName, kind, count)
end)

AS:RegisterCallback("PEERS_UPDATED", function()
    if MapUI.canvas and MapUI.canvas:IsVisible() then
        MapUI:SyncPeers()
    end
end)
