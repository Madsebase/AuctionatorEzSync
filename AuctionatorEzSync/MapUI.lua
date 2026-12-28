-- AuctionatorEzSync: CurseForge-style pseudo-3D rotating Brass Armillary Globe.
-- Zero per-frame allocations, capped at 20 Hz, adaptive LOD for up to 32 simultaneous allies.
local _, AS = ...

local MapUI = {
    frame = nil,
    canvas = nil,
    center = nil,
    ambientGlow = nil,
    horizonLines = {},
    compassTicks = {},
    arcLines = {},      -- 3 gilded armillary rings (depth-shaded brass -> bronze)
    spindleLine = nil,  -- central polar spindle axis
    finials = {},       -- north/south glowing brass pole tips
    ringBeads = {},     -- 6 brass beads riding the 3 armillary rings
    motes = {},         -- 10 drifting ambient stardust motes
    peerNodes = {},
    peerLinks = {},     -- [i] = { l1, l2, l3 } curved Bezier arc segments (adaptive LOD)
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
    armRadius = 70,
    baseLevel = 2,
    activeCount = 0,
    overflowCount = 0,
}
AS.MapUI = MapUI

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local MAX_NODES = 32
local MAX_ORBS = 18
local MAX_RIPPLES = 6
local MAX_POPUPS = 6
local HORIZON_SEGS = 28
local ARC_SEGS = 20
local LINK_SEGS = 3
local LOD_CURVE_THRESHOLD = 16
local NUM_BEADS = 6
local NUM_MOTES = 10
local TWO_PI = math.pi * 2
local GOLDEN_ANGLE = math.pi * (3 - math.sqrt(5))
local ANIM_INTERVAL = 0.05 -- 20 Hz cap: negligible CPU overhead

-- 8 classic Warcraft trade & guild emblems matching the CurseForge globe art.
local PEER_ICONS = {
    "Interface\\Icons\\INV_Misc_Coin_01",
    "Interface\\Icons\\Trade_BlackSmithing",
    "Interface\\Icons\\INV_Shield_04",
    "Interface\\Icons\\INV_Drink_05",
    "Interface\\Icons\\INV_Misc_Gem_Diamond_02",
    "Interface\\Icons\\Trade_Engineering",
    "Interface\\Icons\\INV_Feather_05",
    "Interface\\Icons\\INV_Crown_01",
}

local TEX_STAR = "Interface\\Cooldown\\star4"
local TEX_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local TEX_CENTER_ICON = "Interface\\Icons\\INV_Misc_Coin_02"
local TEX_MARBLE = "Interface\\FrameGeneral\\UI-Background-Marble"
local TEX_BORDER = "Interface\\Tooltips\\UI-Tooltip-Border"

-- Precomputed unit vectors for the 3 armillary rings.
local ARC_POINTS = {}
do
    local cos, sin = math.cos, math.sin
    local r1, r2, r3 = {}, {}, {}
    local c55, s55 = cos(math.rad(55)), sin(math.rad(55))
    for i = 0, ARC_SEGS do
        local a = (i / ARC_SEGS) * TWO_PI
        local ca, sa = cos(a), sin(a)
        r1[i + 1] = { ca, 0, sa }            -- Equatorial brass band
        r2[i + 1] = { 0, sa, ca }            -- Prime meridian
        r3[i + 1] = { ca * c55, sa, ca * s55 } -- Tilted ecliptic band
    end
    ARC_POINTS = { r1, r2, r3 }
end

-- Precomputed 3D ring-bead phase descriptors: { ringIdx, speed, phase }.
local BEAD_SPECS = {
    { 1,  0.42, 0.00 },
    { 1,  0.42, math.pi },
    { 2, -0.34, 0.65 },
    { 2, -0.34, 0.65 + math.pi },
    { 3,  0.29, 1.40 },
    { 3,  0.29, 1.40 + math.pi },
}

-- Precomputed ambient stardust mote orbits (deterministic, zero runtime alloc).
local MOTE_SPECS = {}
do
    for i = 1, NUM_MOTES do
        local rMult = 0.72 + ((i * 37) % 100) / 210
        local isEmerald = (i % 3 == 0)
        local isViolet = (i % 5 == 0)
        MOTE_SPECS[i] = {
            y = -0.78 + ((i - 1) / (NUM_MOTES - 1)) * 1.56,
            rMult = rMult,
            speed = (i % 2 == 0 and 1 or -1) * (0.14 + (i % 4) * 0.045),
            phase = i * 1.91,
            size = 6 + (i % 3) * 2,
            r = isViolet and 0.74 or (isEmerald and 0.34 or 1.00),
            g = isViolet and 0.52 or (isEmerald and 0.94 or 0.84),
            b = isViolet and 1.00 or (isEmerald and 0.60 or 0.42),
        }
    end
end

local function applyCircleMask(parent, icon)
    if parent.CreateMaskTexture and icon.AddMaskTexture then
        local mask = parent:CreateMaskTexture()
        mask:SetTexture(TEX_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        mask:SetAllPoints(icon)
        icon:AddMaskTexture(mask)
    end
end

local function addMedallionRings(parent, iconSize, rimR, rimG, rimB, outerPad)
    local pad = outerPad or 6
    local outer = parent:CreateTexture(nil, "BORDER", nil, 0)
    outer:SetTexture(TEX_MASK)
    outer:SetSize(iconSize + pad, iconSize + pad)
    outer:SetPoint("CENTER", parent, "CENTER", 0, 0)
    outer:SetVertexColor(rimR, rimG, rimB, 1)

    local inner = parent:CreateTexture(nil, "BORDER", nil, 1)
    inner:SetTexture(TEX_MASK)
    inner:SetSize(iconSize + 2, iconSize + 2)
    inner:SetPoint("CENTER", parent, "CENTER", 0, 0)
    inner:SetVertexColor(0.12, 0.09, 0.06, 1)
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

-- Quadratic Bezier interpolation from (0,0) via (cx,cy) to (tx,ty) at t in [0,1].
local function quadBezier(cx, cy, tx, ty, t)
    local inv = 1 - t
    local b1 = 2 * inv * t
    local b2 = t * t
    return b1 * cx + b2 * tx, b1 * cy + b2 * ty
end

-- Subtle perpendicular bowed control point for a peer's curved leyline arc.
local function arcControl(tx, ty, sign, sway)
    local mx, my = tx * 0.5, ty * 0.5
    local len = math.sqrt(tx * tx + ty * ty)
    if len < 1 then return 0, 0 end
    local bow = (len * 0.24 + sway) * sign
    return mx + (-ty / len) * bow, my + (tx / len) * bow
end

-- Point on armillary ring index (1..3) at angle a.
local function ringVec(ringIdx, a)
    local ca, sa = math.cos(a), math.sin(a)
    if ringIdx == 1 then
        return ca, 0, sa
    elseif ringIdx == 2 then
        return 0, sa, ca
    else
        return ca * 0.573576, sa, ca * 0.819152 -- cos/sin(55 deg)
    end
end

-- Evenly distribute n points on a unit sphere via Fibonacci spiral.
local function spherePoint(idx, total)
    if total <= 1 then return 0.80, 0.18, 0.57 end
    local y = 1 - ((idx - 0.5) / total) * 1.58
    if y > 0.78 then y = 0.78 elseif y < -0.78 then y = -0.78 end
    local r = math.sqrt(math.max(0, 1 - y * y))
    local theta = GOLDEN_ANGLE * idx
    return math.cos(theta) * r, y, math.sin(theta) * r
end

---------------------------------------------------------------------------
-- Pool constructors (allocated once)
---------------------------------------------------------------------------
local function buildSphereWireframe(canvas)
    -- Soft warm amber tavern-lantern glow behind the armillary core
    local amb = canvas:CreateTexture(nil, "BACKGROUND", nil, -1)
    amb:SetTexture(TEX_STAR)
    if amb.SetBlendMode then amb:SetBlendMode("ADD") end
    amb:SetPoint("CENTER", canvas, "CENTER", 0, 0)
    amb:SetSize(240, 240)
    amb:SetVertexColor(0.95, 0.68, 0.24, 0.16)
    MapUI.ambientGlow = amb

    -- Static outer bronze compass bezel + 4 cardinal ticks
    MapUI.horizonLines = {}
    for i = 1, HORIZON_SEGS do
        local l = makeLine(canvas, "BACKGROUND", 1.2, 0.72, 0.56, 0.26, 0.22)
        if l then MapUI.horizonLines[i] = l end
    end
    MapUI.compassTicks = {}
    for i = 1, 4 do
        local l = makeLine(canvas, "BACKGROUND", 1.8, 0.90, 0.72, 0.32, 0.38)
        if l then MapUI.compassTicks[i] = l end
    end

    -- Inner 3D rotating brass armillary cage
    MapUI.arcLines = {}
    for rIdx = 1, 3 do
        local segs = {}
        for i = 1, ARC_SEGS do
            local l = makeLine(canvas, "BORDER", 1.4, 0.92, 0.74, 0.32, 0.32)
            if l then segs[i] = l end
        end
        MapUI.arcLines[rIdx] = segs
    end

    -- Central polar spindle axis + north/south brass finial orbs
    MapUI.spindleLine = makeLine(canvas, "BACKGROUND", 1.3, 0.86, 0.68, 0.30, 0.34)
    MapUI.finials = {}
    for i = 1, 2 do
        local f = canvas:CreateTexture(nil, "ARTWORK")
        f:SetTexture(TEX_STAR)
        if f.SetBlendMode then f:SetBlendMode("ADD") end
        f:SetSize(14, 14)
        f:SetVertexColor(1.0, 0.84, 0.38, 0.85)
        MapUI.finials[i] = f
    end

    -- 6 orbiting glowing brass beads gliding along the 3 armillary rings
    MapUI.ringBeads = {}
    for i = 1, NUM_BEADS do
        local b = canvas:CreateTexture(nil, "ARTWORK")
        b:SetTexture(TEX_STAR)
        if b.SetBlendMode then b:SetBlendMode("ADD") end
        b:SetSize(10, 10)
        b:SetVertexColor(1.0, 0.86, 0.44, 0.82)
        MapUI.ringBeads[i] = b
    end

    -- 10 ambient drifting gold/emerald/violet stardust motes
    MapUI.motes = {}
    for i = 1, NUM_MOTES do
        local spec = MOTE_SPECS[i]
        local m = canvas:CreateTexture(nil, "BACKGROUND")
        m:SetTexture(TEX_STAR)
        if m.SetBlendMode then m:SetBlendMode("ADD") end
        m:SetSize(spec.size, spec.size)
        m:SetVertexColor(spec.r, spec.g, spec.b, 0.28)
        MapUI.motes[i] = m
    end
end

local function buildCenter(canvas)
    local c = CreateFrame("Frame", nil, canvas)
    c:SetSize(64, 64)
    c:SetPoint("CENTER", canvas, "CENTER", 0, 0)

    local outerAura = c:CreateTexture(nil, "BACKGROUND", nil, 0)
    outerAura:SetTexture(TEX_STAR)
    if outerAura.SetBlendMode then outerAura:SetBlendMode("ADD") end
    outerAura:SetSize(116, 116)
    outerAura:SetPoint("CENTER", c, "CENTER", 0, 0)
    outerAura:SetVertexColor(1.0, 0.72, 0.22, 0.32)

    local glow = c:CreateTexture(nil, "BACKGROUND", nil, 1)
    glow:SetTexture(TEX_STAR)
    if glow.SetBlendMode then glow:SetBlendMode("ADD") end
    glow:SetSize(78, 78)
    glow:SetPoint("CENTER", c, "CENTER", 0, 0)
    glow:SetVertexColor(1.0, 0.88, 0.46, 0.56)

    addMedallionRings(c, 40, 0.96, 0.78, 0.34, 8)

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
    subLbl:SetTextColor(0.95, 0.88, 0.70, 0.92)
    subLbl:SetText("0 items")

    c._outerAura = outerAura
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
        local segs = {}
        for s = 1, LINK_SEGS do
            local l = makeLine(canvas, "ARTWORK", 1.5, 0.88, 0.70, 0.32, 0.36)
            if l then l:Hide() end
            segs[s] = l
        end
        MapUI.peerLinks[i] = segs

        local node = CreateFrame("Button", nil, canvas)
        node:SetSize(38, 38)
        node:EnableMouse(true)

        local glow = node:CreateTexture(nil, "BACKGROUND")
        glow:SetTexture(TEX_STAR)
        if glow.SetBlendMode then glow:SetBlendMode("ADD") end
        glow:SetSize(56, 56)
        glow:SetPoint("CENTER", node, "CENTER", 0, 0)
        glow:SetVertexColor(0.90, 0.74, 0.34, 0.24)

        local outer, _ = addMedallionRings(node, 26, 0.88, 0.70, 0.32, 7)

        local icon = node:CreateTexture(nil, "ARTWORK")
        icon:SetSize(26, 26)
        icon:SetPoint("CENTER", node, "CENTER", 0, 0)
        if icon.SetTexCoord then icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
        applyCircleMask(node, icon)

        local nameLbl = node:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        nameLbl:SetPoint("TOP", node, "BOTTOM", 0, -1)
        nameLbl:SetTextColor(1.0, 0.93, 0.74, 1)

        local subLbl = node:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        subLbl:SetPoint("TOP", nameLbl, "BOTTOM", 0, -1)
        subLbl:SetTextColor(0.50, 0.94, 0.66, 0.95)

        node:SetScript("OnEnter", function(selfNode)
            local p = selfNode._peer
            if not p or not GameTooltip or not GameTooltip.SetOwner then return end
            GameTooltip:SetOwner(selfNode, "ANCHOR_RIGHT")
            GameTooltip:AddLine(tostring(p.name), 1.0, 0.82, 0.0)
            local viaText = p.via == "bnet" and "Battle.net" or "Hidden Channel"
            GameTooltip:AddDoubleLine("Connection:", viaText, 0.82, 0.76, 0.62, p.via == "bnet" and 0.74 or 0.95, p.via == "bnet" and 0.52 or 0.88, p.via == "bnet" and 1.0 or 0.70)
            GameTooltip:AddDoubleLine("Items Known:", AS.FmtCount(p.items or 0), 0.82, 0.76, 0.62, 1, 1, 1)
            GameTooltip:AddDoubleLine("Received From:", AS.FmtCount(p.shared or 0), 0.82, 0.76, 0.62, 0.36, 0.92, 0.54)
            local dataText = p.lastDataAt and (AS.ClockText(p.lastDataAt, true) .. " (" .. AS.RelAge(p.lastDataAt, true) .. ")") or "None yet"
            GameTooltip:AddDoubleLine("Latest Data:", dataText, 0.82, 0.76, 0.62, 0.52, 0.92, 0.70)
            GameTooltip:AddDoubleLine("Last Seen:", AS.RelAge(p.lastSeen, true), 0.82, 0.76, 0.62, 0.95, 0.88, 0.70)
            GameTooltip:AddDoubleLine("Version:", "v" .. tostring(p.version or "?"), 0.82, 0.76, 0.62, 0.82, 0.82, 0.82)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Click to sync prices with this player.", 0.62, 0.80, 1.0)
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
        node._cx, node._cy = 0, 0
        node._curveSign = (i % 2 == 0) and 1 or -1
        node._phase = i * 1.17
        node:Hide()
        MapUI.peerNodes[i] = node
    end
end

local function buildFxPools(canvas)
    MapUI.orbs = {}
    for i = 1, MAX_ORBS do
        local trail = canvas:CreateTexture(nil, "ARTWORK")
        trail:SetTexture(TEX_STAR)
        if trail.SetBlendMode then trail:SetBlendMode("ADD") end
        trail:SetSize(12, 12)
        trail:Hide()

        local o = canvas:CreateTexture(nil, "OVERLAY")
        o:SetTexture(TEX_STAR)
        if o.SetBlendMode then o:SetBlendMode("ADD") end
        o:SetSize(18, 18)
        o:Hide()

        MapUI.orbs[i] = {
            tex = o,
            trail = trail,
            active = false,
            t = 0,
            dur = 0.8,
            peerName = nil,
            toCenter = false,
            x0 = 0, y0 = 0,
            x1 = 0, y1 = 0,
            r = 1, g = 0.85, b = 0.35,
        }
    end

    MapUI.ripples = {}
    for i = 1, MAX_RIPPLES do
        local r = canvas:CreateTexture(nil, "ARTWORK")
        r:SetTexture(TEX_STAR)
        if r.SetBlendMode then r:SetBlendMode("ADD") end
        r:SetSize(28, 28)
        r:Hide()
        MapUI.ripples[i] = { tex = r, active = false, t = 0, dur = 1.0, x = 0, y = 0, maxSize = 112 }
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
            o.dur = dur or 0.85
            o.x0, o.y0, o.x1, o.y1 = x0, y0, x1, y1
            o.peerName = peerName
            o.toCenter = toCenter == true
            o.r, o.g, o.b = r, g, b
            o.tex:SetVertexColor(r, g, b, 0.98)
            o.tex:ClearAllPoints()
            o.tex:SetPoint("CENTER", self.canvas, "CENTER", x0, y0)
            o.tex:Show()
            o.trail:SetVertexColor(r, g, b, 0.50)
            o.trail:ClearAllPoints()
            o.trail:SetPoint("CENTER", self.canvas, "CENTER", x0, y0)
            o.trail:Show()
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
            rp.tex:SetSize(24, 24)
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
            r, g, b = 0.72, 0.50, 1.0
        elseif kind == "S1" or kind == "H1" then
            r, g, b = 0.45, 0.78, 1.0
        end
        local spawned = 0
        for name, node in pairs(self.peerByName) do
            if node and node:IsShown() then
                if kind ~= "BNET" or (node._peer and node._peer.via == "bnet") then
                    self:SpawnOrb(0, 0, node._x or 0, node._y or 0, r, g, b, 0.88, name, false)
                    self:FlashLink(name, r, g, b, 1.4)
                    spawned = spawned + 1
                    if spawned >= 8 then break end
                end
            end
        end
        if spawned == 0 or kind == "S1" or kind == "H1" then
            self:SpawnRipple(0, 0, r, g, b, 1.1)
        end
    elseif dir == "rx" then
        local r, g, b = 0.28, 0.94, 0.56
        if kind == "BNET" then
            r, g, b = 0.72, 0.50, 1.0
        elseif kind == "H1" or kind == "S1" then
            r, g, b = 0.55, 0.78, 1.0
        end
        local node = peerName and self.peerByName[peerName]
        if node and node:IsShown() then
            self:SpawnOrb(node._x or 0, node._y or 0, 0, 0, r, g, b, 0.82, peerName, true)
            self:FlashLink(peerName, r, g, b, 1.4)
        else
            self:SpawnRipple(0, 0, r, g, b, 0.95)
        end
        if (kind == "P1" or kind == "P2" or kind == "P4" or kind == "BNET") and (count or 0) > 0 then
            self:SpawnRipple(0, 0, r, g, b, 0.95)
            self:SpawnPopup("+" .. tostring(count), 0, 38, r, math.min(1, g + 0.15), math.min(1, b + 0.15))
        end
    end
end

---------------------------------------------------------------------------
-- 3D projection pass (throttled ~20 Hz, zero allocations)
---------------------------------------------------------------------------
function MapUI:RenderSphere(dt)
    local canvas = self.canvas
    if not canvas then return end
    local rad = self.radius
    local armR = self.armRadius
    local tNow = self.animTime
    local cy, sy = math.cos(self.yaw), math.sin(self.yaw)
    local cp, sp = math.cos(self.pitch), math.sin(self.pitch)

    -- 1) Rotate central polar spindle axis + north/south brass finials
    if self.spindleLine and self.spindleLine.SetStartPoint then
        local nx, ny, nz = project3D(0, 0.72, 0, cy, sy, cp, sp, rad)
        local sx, syP, sz = project3D(0, -0.72, 0, cy, sy, cp, sp, rad)
        self.spindleLine:SetStartPoint("CENTER", canvas, sx, syP)
        self.spindleLine:SetEndPoint("CENTER", canvas, nx, ny)
        if self.finials[1] then
            self.finials[1]:ClearAllPoints()
            self.finials[1]:SetPoint("CENTER", canvas, "CENTER", nx, ny)
            self.finials[1]:SetAlpha(0.55 + ((nz + 1) * 0.5) * 0.45)
        end
        if self.finials[2] then
            self.finials[2]:ClearAllPoints()
            self.finials[2]:SetPoint("CENTER", canvas, "CENTER", sx, syP)
            self.finials[2]:SetAlpha(0.55 + ((sz + 1) * 0.5) * 0.45)
        end
    end

    -- 2) Rotate 3 gilded brass armillary rings with true front-gold / back-bronze depth shading
    for rIdx = 1, 3 do
        local segs = self.arcLines[rIdx]
        local pts = ARC_POINTS[rIdx]
        if segs and pts then
            local p0x, p0y, p0z = project3D(pts[1][1], pts[1][2], pts[1][3], cy, sy, cp, sp, armR)
            for i = 1, ARC_SEGS do
                local p1 = pts[i + 1]
                local p1x, p1y, p1z = project3D(p1[1], p1[2], p1[3], cy, sy, cp, sp, armR)
                local l = segs[i]
                if l and l.SetStartPoint and l.SetEndPoint then
                    l:SetStartPoint("CENTER", canvas, p0x, p0y)
                    l:SetEndPoint("CENTER", canvas, p1x, p1y)
                    local d = ((p0z + p1z) * 0.5 + 1) * 0.5
                    if d > 0.5 then
                        local f = (d - 0.5) * 2
                        if l.SetThickness then l:SetThickness(1.6 + f * 1.1) end
                        if l.SetColorTexture then l:SetColorTexture(0.96, 0.78, 0.34, 0.28 + f * 0.42) end
                    else
                        local f = d * 2
                        if l.SetThickness then l:SetThickness(0.9 + f * 0.5) end
                        if l.SetColorTexture then l:SetColorTexture(0.52, 0.38, 0.16, 0.08 + f * 0.16) end
                    end
                end
                p0x, p0y, p0z = p1x, p1y, p1z
            end
        end
    end

    -- 3) Glide 6 brass beads along the rotating armillary rings
    for i = 1, NUM_BEADS do
        local b = self.ringBeads[i]
        local spec = BEAD_SPECS[i]
        if b and spec then
            local bx, by, bz = ringVec(spec[1], tNow * spec[2] + spec[3])
            local px, py, pz = project3D(bx, by, bz, cy, sy, cp, sp, armR)
            local d = (pz + 1) * 0.5
            local sz = 7 + d * 6
            b:SetSize(sz, sz)
            b:SetAlpha(0.32 + d * 0.62)
            b:ClearAllPoints()
            b:SetPoint("CENTER", canvas, "CENTER", px, py)
        end
    end

    -- 4) Drift 10 ambient stardust motes in soft 3D orbit
    for i = 1, NUM_MOTES do
        local m = self.motes[i]
        local spec = MOTE_SPECS[i]
        if m and spec then
            local ang = tNow * spec.speed + spec.phase
            local rRing = math.sqrt(math.max(0, 1 - spec.y * spec.y)) * spec.rMult
            local px, py, pz = project3D(math.cos(ang) * rRing, spec.y, math.sin(ang) * rRing, cy, sy, cp, sp, rad * 1.08)
            local d = (pz + 1) * 0.5
            m:SetAlpha(0.14 + d * 0.34)
            m:ClearAllPoints()
            m:SetPoint("CENTER", canvas, "CENTER", px, py)
        end
    end

    -- 5) Project peer nodes & curved quadratic Bezier leyline arcs (adaptive LOD)
    local baseLvl = self.baseLevel
    local useCurved = self.activeCount <= LOD_CURVE_THRESHOLD
    for i = 1, MAX_NODES do
        local node = self.peerNodes[i]
        local segs = self.peerLinks[i]
        if node and node:IsShown() and node._peer then
            local x, y, z = project3D(node._sx, node._sy, node._sz, cy, sy, cp, sp, rad)
            node._x, node._y, node._z = x, y, z
            local depth = (z + 1) * 0.5
            local scale = 0.78 + depth * 0.28
            local alpha = 0.44 + depth * 0.56

            node:ClearAllPoints()
            node:SetPoint("CENTER", canvas, "CENTER", x, y)
            if node.SetScale then node:SetScale(scale) end
            if node.SetAlpha then node:SetAlpha(alpha) end
            if node.SetFrameLevel then
                node:SetFrameLevel(z >= 0 and (baseLvl + 6) or (baseLvl + 1))
            end

            local isBn = node._peer.via == "bnet"
            local isSharer = (node._peer.shared or 0) > 0
            local lr, lg, lb = 0.90, 0.72, 0.32
            if isBn then
                lr, lg, lb = 0.74, 0.50, 1.0
            elseif isSharer then
                lr, lg, lb = 0.34, 0.90, 0.58
            end
            local thick = 1.0 + depth * 0.9
            local la = 0.16 + depth * 0.32

            local fl = self.linkFlash[node._peer.name]
            if fl then
                fl.t = fl.t + dt
                local frac = 1 - (fl.t / fl.dur)
                if frac <= 0 then
                    self.linkFlash[node._peer.name] = nil
                else
                    lr, lg, lb = fl.r, fl.g, fl.b
                    thick = 1.8 + frac * 2.0
                    la = 0.40 + frac * 0.58
                end
            end

            local sway = math.sin(tNow * 0.8 + node._phase) * 5
            local ctrlX, ctrlY = arcControl(x, y, node._curveSign, sway)
            node._cx, node._cy = ctrlX, ctrlY

            if segs then
                if useCurved then
                    local px, py = 0, 0
                    for s = 1, LINK_SEGS do
                        local l = segs[s]
                        local nx, ny = quadBezier(ctrlX, ctrlY, x, y, s / LINK_SEGS)
                        if l and l.SetStartPoint and l.SetEndPoint then
                            l:SetStartPoint("CENTER", canvas, px, py)
                            l:SetEndPoint("CENTER", canvas, nx, ny)
                            if l.SetThickness then l:SetThickness(thick) end
                            if l.SetColorTexture then l:SetColorTexture(lr, lg, lb, la) end
                            l:Show()
                        end
                        px, py = nx, ny
                    end
                else
                    local l1 = segs[1]
                    if l1 and l1.SetStartPoint and l1.SetEndPoint then
                        l1:SetStartPoint("CENTER", canvas, 0, 0)
                        l1:SetEndPoint("CENTER", canvas, x, y)
                        if l1.SetThickness then l1:SetThickness(thick) end
                        if l1.SetColorTexture then l1:SetColorTexture(lr, lg, lb, la) end
                        l1:Show()
                    end
                    for s = 2, LINK_SEGS do
                        if segs[s] then segs[s]:Hide() end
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
    self.radius = math.min(w, h) * 0.41
    self.armRadius = self.radius * 0.62
    if canvas.GetFrameLevel then
        self.baseLevel = canvas:GetFrameLevel() or 2
    end
    if self.center and self.center.SetFrameLevel then
        self.center:SetFrameLevel(self.baseLevel + 4)
    end
    if self.ambientGlow then
        local gs = self.radius * 2.15
        self.ambientGlow:SetSize(gs, gs)
    end

    -- Static outer bronze compass bezel + cardinal tick marks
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
    local tIn, tOut = rad * 0.94, rad * 1.04
    local cardAngles = { 0, math.pi * 0.5, math.pi, math.pi * 1.5 }
    for i = 1, 4 do
        local l = self.compassTicks[i]
        if l and l.SetStartPoint and l.SetEndPoint then
            local ca, sa = math.cos(cardAngles[i]), math.sin(cardAngles[i])
            l:SetStartPoint("CENTER", canvas, ca * tIn, sa * tIn)
            l:SetEndPoint("CENTER", canvas, ca * tOut, sa * tOut)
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
        self.center._sub:SetText(AS.FmtCount(myCount) .. " items")
    end

    self.peerByName = {}
    local lbl = (AS.Transport and (AS.Transport:StatusLabel())) or "network"
    local isOff = (lbl == "Off")
    local total = #peers
    local n = isOff and 0 or math.min(total, MAX_NODES)
    self.activeCount = n
    self.overflowCount = isOff and 0 or math.max(0, total - n)
    if self.pingBtn and self.pingBtn.SetEnabled then
        self.pingBtn:SetEnabled(not isOff)
    end

    for i = 1, MAX_NODES do
        local node = self.peerNodes[i]
        local segs = self.peerLinks[i]
        local p = i <= n and peers[i] or nil
        if p then
            local sx, sy, sz = spherePoint(i, n)
            node._peer = p
            node._sx, node._sy, node._sz = sx, sy, sz
            local iconIdx = (hashStr(p.name) % #PEER_ICONS) + 1
            node._icon:SetTexture(PEER_ICONS[iconIdx])
            if p.via == "bnet" then
                if node._rim then node._rim:SetVertexColor(0.74, 0.50, 1.0, 1) end
                if node._glow then node._glow:SetVertexColor(0.68, 0.44, 1.0, 0.34) end
            elseif (p.shared or 0) > 0 then
                if node._rim then node._rim:SetVertexColor(0.92, 0.76, 0.34, 1) end
                if node._glow then node._glow:SetVertexColor(0.30, 0.90, 0.56, 0.28) end
            else
                if node._rim then node._rim:SetVertexColor(0.86, 0.68, 0.32, 1) end
                if node._glow then node._glow:SetVertexColor(0.96, 0.78, 0.34, 0.24) end
            end
            node._name:SetText(p.name)
            if (p.shared or 0) > 0 then
                node._sub:SetText("+" .. AS.FmtCount(p.shared))
            else
                node._sub:SetText("v" .. tostring(p.version or "?"))
            end
            node:Show()
            self.peerByName[p.name] = node
        else
            node._peer = nil
            node:Hide()
            if segs then
                for s = 1, LINK_SEGS do
                    if segs[s] then segs[s]:Hide() end
                end
            end
        end
    end

    if self.emptyText then
        if n == 0 then
            if isOff then
                self.emptyText:SetText("Price sharing is turned off. Select Auto, Battle.net, or Guild above to reconnect.")
            elseif lbl:sub(1, 7) == "Paused:" then
                self.emptyText:SetText("Price sharing paused (" .. lbl:sub(8):gsub("^%s+", "") .. "). Drag globe to spin.")
            elseif lbl == "No Guild" then
                self.emptyText:SetText("Not in a guild. Select Auto or Battle.net above to connect.")
            elseif lbl == "Battle.net (waiting for friends)" then
                self.emptyText:SetText("Waiting for Battle.net friends running EzSync... Drag globe to spin or click Ping Allies.")
            elseif lbl == "Connecting..." then
                self.emptyText:SetText("Connecting to sync network... Drag globe to spin.")
            else
                self.emptyText:SetText("Awaiting allies on " .. tostring(lbl) .. "... Drag globe to spin or click Ping Allies.")
            end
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
        self.yaw = self.yaw + stepDt * 0.15
        self.pitch = 0.28 + 0.09 * math.sin(self.animTime * 0.35)
    end

    -- Soft lantern & solar-core breathing
    local breath = math.sin(self.animTime * 2.0)
    if self.ambientGlow then
        self.ambientGlow:SetVertexColor(0.95, 0.68, 0.24, 0.14 + 0.04 * breath)
    end
    if self.center then
        if self.center._outerAura then
            self.center._outerAura:SetVertexColor(1.0, 0.72, 0.22, 0.26 + 0.08 * breath)
        end
        if self.center._glow then
            self.center._glow:SetVertexColor(1.0, 0.88, 0.46, 0.48 + 0.12 * breath)
        end
    end

    self:RenderSphere(stepDt)

    -- Animate streaking orbs + afterglow tails along the exact curved Bezier arcs
    local useCurved = self.activeCount <= LOD_CURVE_THRESHOLD
    for i = 1, MAX_ORBS do
        local o = self.orbs[i]
        if o and o.active then
            o.t = o.t + stepDt
            local f = o.t / o.dur
            if f >= 1 then
                o.active = false
                o.tex:Hide()
                o.trail:Hide()
            else
                local node = o.peerName and self.peerByName[o.peerName]
                local x, y, tx, ty
                if node and node:IsShown() and useCurved then
                    local param = o.toCenter and (1 - f) or f
                    local tParam = math.max(0, math.min(1, o.toCenter and (1 - f + 0.09) or (f - 0.09)))
                    x, y = quadBezier(node._cx or 0, node._cy or 0, node._x or 0, node._y or 0, param)
                    tx, ty = quadBezier(node._cx or 0, node._cy or 0, node._x or 0, node._y or 0, tParam)
                else
                    if node and node:IsShown() then
                        if o.toCenter then
                            o.x0, o.y0 = node._x or o.x0, node._y or o.y0
                        else
                            o.x1, o.y1 = node._x or o.x1, node._y or o.y1
                        end
                    end
                    local tf = math.max(0, f - 0.09)
                    x = o.x0 + (o.x1 - o.x0) * f
                    y = o.y0 + (o.y1 - o.y0) * f
                    tx = o.x0 + (o.x1 - o.x0) * tf
                    ty = o.y0 + (o.y1 - o.y0) * tf
                end
                local sz = 14 + math.sin(f * math.pi) * 8
                o.tex:SetSize(sz, sz)
                o.tex:SetVertexColor(o.r, o.g, o.b, 0.98 - f * 0.22)
                o.tex:ClearAllPoints()
                o.tex:SetPoint("CENTER", self.canvas, "CENTER", x, y)

                local tsz = sz * 0.65
                o.trail:SetSize(tsz, tsz)
                o.trail:SetVertexColor(o.r, o.g, o.b, 0.48 * (1 - f * 0.5))
                o.trail:ClearAllPoints()
                o.trail:SetPoint("CENTER", self.canvas, "CENTER", tx, ty)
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
                local sz = 24 + f * rp.maxSize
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
        canvas:SetBackdropColor(0.14, 0.12, 0.18, 0.98)
        canvas:SetBackdropBorderColor(0.78, 0.62, 0.30, 1.0)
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
    emptyText:SetTextColor(0.88, 0.80, 0.60, 0.90)
    emptyText:SetText("Awaiting allies...")
    self.emptyText = emptyText

    local legend = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    legend:SetPoint("BOTTOMLEFT", 4, 6)
    legend:SetText("|cffffcc33Gold:|r Shared   |cff48ef8eGreen:|r Received   |cffb880ffPurple:|r Battle.net   |cff73c2ffBlue:|r Syncing")

    local okBtn, pingBtn = pcall(CreateFrame, "Button", nil, holder, "UIPanelButtonTemplate")
    if not okBtn or not pingBtn then
        pingBtn = CreateFrame("Button", nil, holder, BACKDROP_TEMPLATE)
    end
    pingBtn:SetSize(96, 22)
    pingBtn:SetPoint("BOTTOMRIGHT", 0, 2)
    if pingBtn.SetText then pingBtn:SetText("Ping Allies") end
    pingBtn:SetScript("OnClick", function()
        local lbl = AS.Transport and (AS.Transport:StatusLabel())
        if lbl == "Off" then return end
        MapUI:SpawnRipple(0, 0, 0.52, 0.78, 1.0, 1.05)
        if AS.Transport then
            AS.Transport:SendPresence(true)
        end
    end)
    self.pingBtn = pingBtn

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

AS:RegisterCallback("SETTINGS_CHANGED", function()
    if MapUI.canvas and MapUI.canvas:IsVisible() then
        MapUI:SyncPeers()
    end
end)

AS:RegisterCallback("HOUSE_CHANGED", function()
    if MapUI.canvas and MapUI.canvas:IsVisible() then
        MapUI:SyncPeers()
    end
end)
