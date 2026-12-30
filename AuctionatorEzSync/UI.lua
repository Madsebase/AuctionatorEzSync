-- AuctionatorEzSync: authentic WoW: Forever / Classic Azeroth UI.
-- Movable, resizable (bottom-right grip), scalable (0.70 - 1.50), with 3 tabs:
--   1. Leyline Web (Arcane astrolabe trade mind-map)
--   2. Live Feed (session cards, online peers, activity log)
--   3. Ledger & KPIs (lifetime stats, latest scan/received, recent prices w/ coin icons)
local _, AS = ...

local UI = {
    frame = nil,
    importFrame = nil,
    ahBadge = nil,
    activeTab = "map",
    peerRows = {},
    feedRows = {},
    priceRows = {},
}
AS.UI = UI

local DEFAULT_W, DEFAULT_H = 620, 500
local MIN_W, MIN_H = 520, 440
local MAX_W, MAX_H = 1080, 840
local MAX_PEER_ROWS = 32
local MAX_FEED_ROWS = 40
local MAX_PRICE_ROWS = 32
local MAX_EXPORT_ITEMS = 15000

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local TEX_ROCK = "Interface\\FrameGeneral\\UI-Background-Rock"
local TEX_TOOLTIP_BORDER = "Interface\\Tooltips\\UI-Tooltip-Border"
local TEX_DIALOG_BG = "Interface\\DialogFrame\\UI-DialogBox-Background"
local TEX_DIALOG_BORDER = "Interface\\DialogFrame\\UI-DialogBox-Border"
local TEX_COIN_ICON = "Interface\\Icons\\INV_Misc_Coin_02"
local TEX_GRAB_UP = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up"
local TEX_GRAB_HI = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight"
local TEX_GRAB_DN = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down"
local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
local COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"

local function leatherBox(f, alpha, borderR, borderG, borderB)
    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = TEX_ROCK,
            edgeFile = TEX_TOOLTIP_BORDER,
            tile = true,
            tileSize = 256,
            edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        f:SetBackdropColor(0.24, 0.19, 0.14, alpha or 0.92)
        f:SetBackdropBorderColor(borderR or 0.68, borderG or 0.54, borderB or 0.30, 0.95)
    end
end

local function makeBtn(parent, text, w, h, onClick)
    local ok, btn = pcall(CreateFrame, "Button", nil, parent, "UIPanelButtonTemplate")
    local usedNative = ok and btn ~= nil
    if not usedNative then
        btn = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
    end
    btn:SetSize(w, h)
    if not usedNative and btn.SetBackdrop then
        leatherBox(btn, 0.95, 0.68, 0.54, 0.30)
        local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("CENTER", 0, 0)
        fs:SetText(text)
        btn._fs = fs
    elseif btn.SetText then
        btn:SetText(text)
    end
    if onClick then btn:SetScript("OnClick", onClick) end
    return btn
end

local function setBtnText(btn, text)
    if btn._fs then
        btn._fs:SetText(text)
    elseif btn.SetText then
        btn:SetText(text)
    end
end

local function setBtnActive(btn, active)
    if active then
        if btn.SetBackdropBorderColor then btn:SetBackdropBorderColor(1.0, 0.84, 0.25, 1) end
        if btn.LockHighlight then pcall(btn.LockHighlight, btn) end
        local fs = btn._fs or (btn.GetFontString and btn:GetFontString())
        if fs and fs.SetTextColor then fs:SetTextColor(1.0, 0.86, 0.20, 1) end
    else
        if btn.SetBackdropBorderColor then btn:SetBackdropBorderColor(0.68, 0.54, 0.30, 0.95) end
        if btn.UnlockHighlight then pcall(btn.UnlockHighlight, btn) end
        local fs = btn._fs or (btn.GetFontString and btn:GetFontString())
        if fs and fs.SetTextColor then fs:SetTextColor(0.95, 0.90, 0.78, 1) end
    end
end

local function fmtMoney(copper)
    if type(copper) ~= "number" or copper <= 0 then return "|cff887c65--|r" end
    copper = math.floor(copper + 0.5)
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. GOLD_ICON end
    if s > 0 or (g > 0 and c > 0 and g < 100) then parts[#parts + 1] = s .. SILVER_ICON end
    if (c > 0 and g < 100) or #parts == 0 then parts[#parts + 1] = c .. COPPER_ICON end
    return table.concat(parts, " ")
end

local suffixCache = nil
local suffixCacheCount = 0

local function resolveSuffixLabel(index)
    if type(index) ~= "number" then return nil end
    local Auc = AS.GetAuctionator()
    local utils = Auc and Auc.Utilities
    if utils and type(utils.SuffixesToLabel) == "table" then
        if not suffixCache or suffixCacheCount == 0 then
            suffixCache = {}
            suffixCacheCount = 0
            for suf, idx in pairs(utils.SuffixesToLabel) do
                if type(suf) == "string" and suf ~= "" and type(idx) == "number" then
                    suffixCache[idx] = suf
                    suffixCacheCount = suffixCacheCount + 1
                end
            end
        end
        if suffixCache and suffixCache[index] then
            return suffixCache[index]
        end
    end
    if utils and type(utils.SuffixLabels) == "table" and type(utils.SuffixLabels[index]) == "string" then
        return utils.SuffixLabels[index]
    end
    return nil
end

local function resolveItemLabel(entry)
    local id = entry.id
    local name = nil
    if C_Item and C_Item.GetItemNameByID then
        local ok, n = pcall(C_Item.GetItemNameByID, id)
        if ok and type(n) == "string" and n ~= "" then name = n end
    end
    if not name and C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, id)
    end
    local label = name or ("Item #" .. tostring(id))
    if entry.keyKind == 1 then
        local suf = resolveSuffixLabel(entry.keyExtra)
        if suf then
            label = label .. " |cff88aaff" .. suf .. "|r"
        else
            label = label .. " |cff88aaff(Random #" .. tostring(entry.keyExtra or 0) .. ")|r"
        end
    elseif entry.keyKind == 2 then
        label = label .. " |cff88aaff(ilvl " .. tostring(entry.keyExtra or 0) .. ")|r"
    end
    return label
end

---------------------------------------------------------------------------
-- Scale & layout persistence
---------------------------------------------------------------------------
function UI:SetWindowScale(scale)
    scale = math.max(0.70, math.min(1.50, math.floor((tonumber(scale) or 1.0) * 100 + 0.5) / 100))
    if AS.db and AS.db.settings then
        AS.db.settings.uiScale = scale
    end
    if self.frame then
        if self.frame.SetScale then self.frame:SetScale(scale) end
        if self.frame._scaleLbl then
            self.frame._scaleLbl:SetText(math.floor(scale * 100 + 0.5) .. "%")
        end
    end
end

function UI:ResetLayout()
    if AS.db and AS.db.settings then
        AS.db.settings.uiPos = nil
        AS.db.settings.uiSize = nil
        AS.db.settings.uiScale = 1.0
    end
    local f = self.frame
    if f then
        f:SetSize(DEFAULT_W, DEFAULT_H)
        f:ClearAllPoints()
        f:SetPoint("CENTER")
        self:SetWindowScale(1.0)
        self:Reflow()
    end
end

function UI:SelectTab(tabKey)
    if tabKey ~= "map" and tabKey ~= "live" and tabKey ~= "kpi" then tabKey = "map" end
    self.activeTab = tabKey
    local f = self.frame
    if not f then return end
    f._pageMap:SetShown(tabKey == "map")
    f._pageLive:SetShown(tabKey == "live")
    f._pageKpi:SetShown(tabKey == "kpi")
    if f._tabBtns then
        for k, btn in pairs(f._tabBtns) do
            local active = (k == tabKey)
            setBtnActive(btn, active)
            if active then
                if btn.SetBackdropColor then btn:SetBackdropColor(0.32, 0.25, 0.17, 1) end
                if btn.SetHeight then btn:SetHeight(28) end
            else
                if btn.SetBackdropColor then btn:SetBackdropColor(0.18, 0.14, 0.10, 0.92) end
                if btn.SetHeight then btn:SetHeight(24) end
            end
        end
    end
    if tabKey == "map" and AS.MapUI and AS.MapUI.Layout then
        AS.MapUI:Layout()
    end
    self:Refresh()
end

---------------------------------------------------------------------------
-- Classic Azerothian Export / Import dialog
---------------------------------------------------------------------------
local function populateExport(f)
    if not (AS.Bridge and AS.Codec) then return end
    local recs = AS.Bridge:CollectSnapshot(0, nil, { todayOnly = true, limit = MAX_EXPORT_ITEMS })
    local total = #recs
    if total == 0 then
        f._edit:SetText("")
        f._status:SetTextColor(1.0, 0.72, 0.28, 1)
        f._status:SetText("No items scanned today to export.")
        return
    end
    local code = AS.Codec.ExportSnapshot(recs)
    f._edit:SetText(code)
    f._edit:HighlightText()
    f._edit:SetFocus()
    f._status:SetTextColor(0.45, 0.92, 0.56, 1)
    if total >= MAX_EXPORT_ITEMS then
        f._status:SetText(string.format("Exported %d today's items (limit reached, %d chars).", total, #code))
    else
        f._status:SetText(string.format("Exported %d today's items (%d chars).", total, #code))
    end
end

function UI:EnsureImportModal()
    if self.importFrame then return self.importFrame end
    local f = CreateFrame("Frame", "AuctionatorEzSyncImportFrame", UIParent, BACKDROP_TEMPLATE)
    f:SetSize(480, 276)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = TEX_DIALOG_BG,
            edgeFile = TEX_DIALOG_BORDER,
            tile = true,
            tileSize = 32,
            edgeSize = 24,
            insets = { left = 6, right = 6, top = 6, bottom = 6 },
        })
    end
    f:Hide()

    if UISpecialFrames then
        UISpecialFrames[#UISpecialFrames + 1] = "AuctionatorEzSyncImportFrame"
    end

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 18, -16)
    title:SetText("Auctionator EzSync – Ledger Export / Import")

    local close = makeBtn(f, "X", 24, 22, function() f:Hide() end)
    close:SetPoint("TOPRIGHT", -14, -14)

    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("TOPLEFT", 18, -38)
    hint:SetTextColor(0.92, 0.84, 0.66, 0.95)
    hint:SetText("Press Ctrl+C to copy a !AEZ1: snapshot string, or paste one below to import.")

    local box = CreateFrame("Frame", nil, f, BACKDROP_TEMPLATE)
    box:SetPoint("TOPLEFT", 16, -58)
    box:SetPoint("BOTTOMRIGHT", -16, 48)
    leatherBox(box, 0.96, 0.60, 0.48, 0.26)

    local sf = CreateFrame("ScrollFrame", "AuctionatorEzSyncImportScroll", box, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 8, -8)
    sf:SetPoint("BOTTOMRIGHT", -26, 8)

    local eb = CreateFrame("EditBox", "AuctionatorEzSyncImportEdit", sf)
    eb:SetMultiLine(true)
    eb:SetAutoFocus(false)
    if eb.SetFontObject then eb:SetFontObject("ChatFontNormal") end
    eb:SetWidth(408)
    eb:SetScript("OnEscapePressed", function() f:Hide() end)
    sf:SetScrollChild(eb)
    f._edit = eb

    local status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("BOTTOMLEFT", 18, 20)
    status:SetTextColor(0.45, 0.92, 0.56, 1)
    f._status = status

    local genBtn = makeBtn(f, "Generate", 92, 24, function()
        populateExport(f)
    end)
    genBtn:SetPoint("BOTTOMRIGHT", -160, 14)

    local impBtn = makeBtn(f, "Import Prices", 136, 24, function()
        if not (AS.Bridge and AS.Codec) then return end
        local recs, err = AS.Codec.ImportSnapshot(eb:GetText() or "")
        if not recs then
            status:SetTextColor(1.0, 0.38, 0.30, 1)
            status:SetText("Error: " .. tostring(err))
            return
        end
        local applied = AS.Bridge:ApplyPeerRecords("Import", recs, { trusted = true })
        status:SetTextColor(0.45, 0.92, 0.56, 1)
        status:SetText(string.format("Imported %d / %d items.", applied, #recs))
        AS:LogFeed(string.format("Imported %d items from snapshot.", applied), "rx")
    end)
    impBtn:SetPoint("BOTTOMRIGHT", -16, 14)

    self.importFrame = f
    return f
end

function UI:ShowExport()
    local f = self:EnsureImportModal()
    if not f then return end
    f:Show()
    populateExport(f)
end

---------------------------------------------------------------------------
-- Helper cards & bottom tabs
---------------------------------------------------------------------------
local function makeCard(parent, titleText)
    local card = CreateFrame("Frame", nil, parent, BACKDROP_TEMPLATE)
    card:SetHeight(56)
    leatherBox(card, 0.90, 0.64, 0.51, 0.28)

    local title = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("TOPLEFT", 9, -7)
    title:SetTextColor(0.92, 0.78, 0.42, 1)
    title:SetText(titleText)

    local value = card:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    value:SetPoint("TOPLEFT", 9, -21)
    value:SetTextColor(1.0, 0.96, 0.86, 1)
    value:SetText("0")

    local sub = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sub:SetPoint("BOTTOMLEFT", 9, 6)
    sub:SetTextColor(0.80, 0.73, 0.58, 0.95)
    sub:SetText("")

    card._value = value
    card._sub = sub
    return card
end

local function makeBottomTab(parent, label, onClick)
    local tab = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
    tab:SetSize(116, 26)
    leatherBox(tab, 0.92, 0.68, 0.54, 0.30)
    local fs = tab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("CENTER", 0, 0)
    fs:SetText(label)
    tab._fs = fs
    tab:SetScript("OnClick", onClick)
    return tab
end

---------------------------------------------------------------------------
-- Main window construction & responsive reflow
---------------------------------------------------------------------------
function UI:Reflow()
    local f = self.frame
    if not f then return end
    local w = f.GetWidth and f:GetWidth() or DEFAULT_W
    local h = f.GetHeight and f:GetHeight() or DEFAULT_H
    if w < 100 or h < 100 then w, h = DEFAULT_W, DEFAULT_H end

    local innerW = w - 28
    local gap = 6
    local cw = math.max(96, math.floor((innerW - gap * 3) / 4))

    local function placeRow(cards)
        for i, c in ipairs(cards) do
            c:ClearAllPoints()
            c:SetSize(cw, 56)
            c:SetPoint("TOPLEFT", 14 + (i - 1) * (cw + gap), -2)
        end
    end

    if f._liveCards then placeRow(f._liveCards) end
    if f._kpiCards then placeRow(f._kpiCards) end

    if f._peersPane then
        local pw = math.max(185, math.min(280, math.floor(innerW * 0.36)))
        f._peersPane:SetWidth(pw)
    end

    if f._scanCard and f._syncsCard then
        local sw = math.floor((innerW - 8) * 0.42)
        local rw = (innerW - 8) - sw
        f._scanCard:SetWidth(sw)
        f._syncsCard:SetWidth(rw)
        f._syncsCard:ClearAllPoints()
        f._syncsCard:SetPoint("TOPLEFT", f._scanCard, "TOPRIGHT", 8, 0)
    end

    local livePaneH = math.max(80, h - 194)
    self.visibleFeedRows = math.max(3, math.min(MAX_FEED_ROWS, math.floor((livePaneH - 36) / 16)))
    self.visiblePeerRows = math.max(3, math.min(MAX_PEER_ROWS, math.floor((livePaneH - 36) / 21)))

    if f._pricePane then
        local pricePaneH = math.max(100, h - 286)
        self.visiblePriceRows = math.max(4, math.min(MAX_PRICE_ROWS, math.floor((pricePaneH - 49) / 19)))
    end

    if AS.MapUI and AS.MapUI.Layout then
        AS.MapUI:Layout()
    end
    if f:IsShown() then self:Refresh() end
end

function UI:Create()
    if self.frame then return self.frame end

    local frameTmpl = "PortraitFrameTemplate"
    local okF, f = pcall(CreateFrame, "Frame", "AuctionatorEzSyncFrame", UIParent, frameTmpl)
    if not okF or not f then
        frameTmpl = "BasicFrameTemplateWithInset"
        okF, f = pcall(CreateFrame, "Frame", "AuctionatorEzSyncFrame", UIParent, frameTmpl)
    end
    if not okF or not f then
        frameTmpl = BACKDROP_TEMPLATE or "nil"
        f = CreateFrame("Frame", "AuctionatorEzSyncFrame", UIParent, BACKDROP_TEMPLATE)
    end
    local savedSize = AS.db and AS.db.settings and AS.db.settings.uiSize
    local initW = (type(savedSize) == "table" and savedSize[1]) or DEFAULT_W
    local initH = (type(savedSize) == "table" and savedSize[2]) or DEFAULT_H
    f:SetSize(initW, initH)
    f:SetPoint("CENTER")
    f:SetFrameStrata("MEDIUM")
    f:SetMovable(true)
    f:EnableMouse(true)
    if f.SetClampedToScreen then f:SetClampedToScreen(true) end
    if f.SetResizable then f:SetResizable(true) end
    if f.SetResizeBounds then
        f:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    elseif f.SetMinResize then
        f:SetMinResize(MIN_W, MIN_H)
        if f.SetMaxResize then f:SetMaxResize(MAX_W, MAX_H) end
    end

    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(selfFrame)
        selfFrame:StopMovingOrSizing()
        if AS.db and AS.db.settings then
            local p, _, rp, x, y = selfFrame:GetPoint(1)
            AS.db.settings.uiPos = { p, rp, x, y }
        end
    end)

    -- Apply classic Azeroth portrait + title or standalone fallback chrome
    if frameTmpl == "PortraitFrameTemplate" then
        if f.SetTitle then f:SetTitle("Auctionator EzSync  v" .. AS.version) end
        if f.PortraitContainer and f.PortraitContainer.portrait and f.PortraitContainer.portrait.SetTexture then
            f.PortraitContainer.portrait:SetTexture(TEX_COIN_ICON)
        elseif f.SetPortraitTextureRaw then
            pcall(f.SetPortraitTextureRaw, f, TEX_COIN_ICON)
        end
    elseif f.SetBackdrop then
        leatherBox(f, 0.96, 0.72, 0.58, 0.30)
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOPLEFT", 16, -12)
        title:SetText("Auctionator EzSync  |cffcbb380v" .. AS.version .. "|r")
        local close = makeBtn(f, "X", 22, 20, function() f:Hide() end)
        close:SetPoint("TOPRIGHT", -10, -9)
    end

    if UISpecialFrames then
        UISpecialFrames[#UISpecialFrames + 1] = "AuctionatorEzSyncFrame"
    end

    -- Subtle warm aged-stone inner background
    local innerBg = f:CreateTexture(nil, "BACKGROUND")
    innerBg:SetTexture(TEX_ROCK, "REPEAT", "REPEAT")
    innerBg:SetPoint("TOPLEFT", 6, -28)
    innerBg:SetPoint("BOTTOMRIGHT", -6, 6)
    innerBg:SetVertexColor(0.32, 0.27, 0.22, 0.85)

    -- Content container below title bar
    local body = CreateFrame("Frame", nil, f)
    body:SetPoint("TOPLEFT", 4, -56)
    body:SetPoint("BOTTOMRIGHT", -4, 6)

    -- Top toolbar: Simple Priority Mode (Auto | BNet | Guild | Off) + Actions + Scale
    local modeAuto = makeBtn(body, "Auto", 46, 22, function()
        AS.db.settings.mode = "auto"
        AS:Fire("SETTINGS_CHANGED")
    end)
    modeAuto:SetPoint("TOPLEFT", 14, 0)

    local modeBnet = makeBtn(body, "Battle.net", 64, 22, function()
        AS.db.settings.mode = "bnet"
        AS:Fire("SETTINGS_CHANGED")
    end)
    modeBnet:SetPoint("LEFT", modeAuto, "RIGHT", 3, 0)

    local modeGuild = makeBtn(body, "Guild", 46, 22, function()
        AS.db.settings.mode = "guild"
        AS:Fire("SETTINGS_CHANGED")
    end)
    modeGuild:SetPoint("LEFT", modeBnet, "RIGHT", 3, 0)

    local modeOff = makeBtn(body, "Off", 34, 22, function()
        AS.db.settings.mode = "off"
        AS:Fire("SETTINGS_CHANGED")
    end)
    modeOff:SetPoint("LEFT", modeGuild, "RIGHT", 3, 0)
    f._modeBtns = { auto = modeAuto, bnet = modeBnet, guild = modeGuild, off = modeOff }

    local scalePlus = makeBtn(body, "+", 20, 22, function()
        local cur = (AS.db and AS.db.settings and AS.db.settings.uiScale) or 1.0
        UI:SetWindowScale(cur + 0.10)
    end)
    scalePlus:SetPoint("TOPRIGHT", -14, 0)

    local scaleLbl = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    scaleLbl:SetPoint("RIGHT", scalePlus, "LEFT", -4, 0)
    scaleLbl:SetText("100%")
    scaleLbl:SetTextColor(0.95, 0.88, 0.66, 1)
    f._scaleLbl = scaleLbl

    local scaleMinus = makeBtn(body, "-", 20, 22, function()
        local cur = (AS.db and AS.db.settings and AS.db.settings.uiScale) or 1.0
        UI:SetWindowScale(cur - 0.10)
    end)
    scaleMinus:SetPoint("RIGHT", scaleLbl, "LEFT", -4, 0)

    local expBtn = makeBtn(body, "Export", 54, 22, function() UI:ShowExport() end)
    expBtn:SetPoint("RIGHT", scaleMinus, "LEFT", -8, 0)

    local pushBtn = makeBtn(body, "Share Now", 74, 22, function()
        if not AS.Transport then return end
        local qi = AS.Transport:QueueInfo()
        if (qi.queued or 0) > 0 then
            AS.Transport:ClearQueue()
        elseif AS.HasAsyncJob and AS:HasAsyncJob("push") then
            return
        else
            AS.Transport:PushLocalSnapshot()
        end
        UI:Refresh()
    end)
    pushBtn:SetPoint("RIGHT", expBtn, "LEFT", -4, 0)
    f._pushBtn = pushBtn

    local syncBtn = makeBtn(body, "Sync", 46, 22, function()
        if AS.Transport and AS.Transport.RequestSync then
            local ok, why = AS.Transport:RequestSync()
            if not ok then AS:LogFeed("Sync skipped: " .. tostring(why), "warn") end
            UI:Refresh()
        end
    end)
    syncBtn:SetPoint("RIGHT", pushBtn, "LEFT", -4, 0)

    -- Status ribbon (Market key + Connection pill)
    local ribbon = CreateFrame("Frame", nil, body, BACKDROP_TEMPLATE)
    ribbon:SetHeight(24)
    ribbon:SetPoint("TOPLEFT", 14, -27)
    ribbon:SetPoint("TOPRIGHT", -14, -27)
    leatherBox(ribbon, 0.85, 0.56, 0.44, 0.24)

    local statusTxt = ribbon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusTxt:SetPoint("RIGHT", -10, 0)
    f._statusTxt = statusTxt

    local marketLbl = ribbon:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    marketLbl:SetPoint("LEFT", 10, 0)
    marketLbl:SetPoint("RIGHT", statusTxt, "LEFT", -8, 0)
    if marketLbl.SetJustifyH then marketLbl:SetJustifyH("LEFT") end
    if marketLbl.SetWordWrap then marketLbl:SetWordWrap(false) end
    marketLbl:SetTextColor(0.95, 0.86, 0.64, 1)
    f._marketLbl = marketLbl

    -- Content page region
    local pageTop = -56

    -- Page 1: Leyline Web (Arcane astrolabe mind-map)
    local pageMap = CreateFrame("Frame", nil, body)
    pageMap:SetPoint("TOPLEFT", 0, pageTop)
    pageMap:SetPoint("BOTTOMRIGHT", 0, 0)
    f._pageMap = pageMap
    if AS.MapUI and AS.MapUI.Create then
        AS.MapUI:Create(pageMap)
    end

    -- Page 2: Live Feed
    local pageLive = CreateFrame("Frame", nil, body)
    pageLive:SetPoint("TOPLEFT", 0, pageTop)
    pageLive:SetPoint("BOTTOMRIGHT", 0, 0)
    pageLive:Hide()
    f._pageLive = pageLive

    local cPeers = makeCard(pageLive, "ONLINE ALLIES")
    local cSynced = makeCard(pageLive, "PRICES RECEIVED")
    local cPkts = makeCard(pageLive, "SENT / RECEIVED")
    local cQueue = makeCard(pageLive, "SENDING QUEUE")
    f._cardPeers, f._cardSynced, f._cardPkts, f._cardQueue = cPeers, cSynced, cPkts, cQueue
    f._liveCards = { cPeers, cSynced, cPkts, cQueue }

    local barBg = cQueue:CreateTexture(nil, "ARTWORK")
    barBg:SetPoint("BOTTOMLEFT", 9, 6)
    barBg:SetPoint("BOTTOMRIGHT", -9, 6)
    barBg:SetHeight(5)
    barBg:SetColorTexture(0.10, 0.08, 0.06, 0.9)
    local barFill = cQueue:CreateTexture(nil, "OVERLAY")
    barFill:SetPoint("LEFT", barBg, "LEFT", 0, 0)
    barFill:SetHeight(5)
    barFill:SetWidth(1)
    barFill:SetColorTexture(0.95, 0.78, 0.25, 1)
    f._barBg, f._barFill = barBg, barFill

    local peersPane = CreateFrame("Frame", nil, pageLive, BACKDROP_TEMPLATE)
    peersPane:SetPoint("TOPLEFT", 14, -64)
    peersPane:SetPoint("BOTTOMLEFT", 14, 12)
    peersPane:SetWidth(210)
    if peersPane.SetClipsChildren then peersPane:SetClipsChildren(true) end
    leatherBox(peersPane, 0.90, 0.62, 0.49, 0.26)
    f._peersPane = peersPane

    local peersHdr = peersPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    peersHdr:SetPoint("TOPLEFT", 10, -9)
    peersHdr:SetText("ONLINE ALLIES")

    for i = 1, MAX_PEER_ROWS do
        local row = CreateFrame("Frame", nil, peersPane)
        row:SetHeight(20)
        row:SetPoint("TOPLEFT", 8, -26 - (i - 1) * 21)
        row:SetPoint("TOPRIGHT", -8, -26 - (i - 1) * 21)

        local dot = row:CreateTexture(nil, "ARTWORK")
        dot:SetSize(7, 7)
        dot:SetPoint("LEFT", 2, 0)
        dot:SetColorTexture(0.32, 0.88, 0.48, 1)

        local metaTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        metaTxt:SetPoint("RIGHT", -2, 0)
        if metaTxt.SetJustifyH then metaTxt:SetJustifyH("RIGHT") end
        metaTxt:SetTextColor(0.76, 0.70, 0.56, 1)

        local nameTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        nameTxt:SetPoint("LEFT", dot, "RIGHT", 6, 0)
        nameTxt:SetPoint("RIGHT", metaTxt, "LEFT", -6, 0)
        if nameTxt.SetJustifyH then nameTxt:SetJustifyH("LEFT") end
        if nameTxt.SetWordWrap then nameTxt:SetWordWrap(false) end
        nameTxt:SetTextColor(1.0, 0.94, 0.78, 1)

        row._dot, row._name, row._meta = dot, nameTxt, metaTxt
        row:Hide()
        self.peerRows[i] = row
    end

    local feedPane = CreateFrame("Frame", nil, pageLive, BACKDROP_TEMPLATE)
    feedPane:SetPoint("TOPLEFT", peersPane, "TOPRIGHT", 8, 0)
    feedPane:SetPoint("BOTTOMRIGHT", -14, 12)
    if feedPane.SetClipsChildren then feedPane:SetClipsChildren(true) end
    leatherBox(feedPane, 0.90, 0.62, 0.49, 0.26)
    f._feedPane = feedPane

    local feedHdr = feedPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    feedHdr:SetPoint("TOPLEFT", 10, -9)
    feedHdr:SetText("ACTIVITY LOG")

    for i = 1, MAX_FEED_ROWS do
        local line = feedPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        line:SetPoint("TOPLEFT", 10, -26 - (i - 1) * 16)
        line:SetPoint("TOPRIGHT", -10, -26 - (i - 1) * 16)
        line:SetHeight(15)
        if line.SetJustifyH then line:SetJustifyH("LEFT") end
        if line.SetWordWrap then line:SetWordWrap(false) end
        line:Hide()
        self.feedRows[i] = line
    end

    -- Page 3: Ledger & KPIs
    local pageKpi = CreateFrame("Frame", nil, body)
    pageKpi:SetPoint("TOPLEFT", 0, pageTop)
    pageKpi:SetPoint("BOTTOMRIGHT", 0, 0)
    pageKpi:Hide()
    f._pageKpi = pageKpi

    local kSent = makeCard(pageKpi, "PRICES SHARED")
    local kRecv = makeCard(pageKpi, "PRICES RECEIVED")
    local kScans = makeCard(pageKpi, "FULL SCANS")
    local kDensity = makeCard(pageKpi, "AVG PER MESSAGE")
    f._kpiSent, f._kpiRecv, f._kpiScans, f._kpiDensity = kSent, kRecv, kScans, kDensity
    f._kpiCards = { kSent, kRecv, kScans, kDensity }

    local scanCard = CreateFrame("Frame", nil, pageKpi, BACKDROP_TEMPLATE)
    scanCard:SetSize(248, 84)
    scanCard:SetPoint("TOPLEFT", 14, -64)
    if scanCard.SetClipsChildren then scanCard:SetClipsChildren(true) end
    leatherBox(scanCard, 0.90, 0.62, 0.49, 0.26)
    local scanTitle = scanCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    scanTitle:SetPoint("TOPLEFT", 10, -8)
    scanTitle:SetText("LATEST LOCAL SCAN")
    local scanLine1 = scanCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    scanLine1:SetPoint("TOPLEFT", 10, -26)
    scanLine1:SetPoint("TOPRIGHT", -10, -26)
    if scanLine1.SetJustifyH then scanLine1:SetJustifyH("LEFT") end
    if scanLine1.SetWordWrap then scanLine1:SetWordWrap(false) end
    scanLine1:SetTextColor(1.0, 0.95, 0.82, 1)
    local scanLine2 = scanCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    scanLine2:SetPoint("TOPLEFT", 10, -44)
    scanLine2:SetPoint("TOPRIGHT", -10, -44)
    if scanLine2.SetJustifyH then scanLine2:SetJustifyH("LEFT") end
    if scanLine2.SetWordWrap then scanLine2:SetWordWrap(false) end
    scanLine2:SetTextColor(0.80, 0.72, 0.56, 1)
    local scanLine3 = scanCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    scanLine3:SetPoint("TOPLEFT", 10, -62)
    scanLine3:SetPoint("TOPRIGHT", -10, -62)
    if scanLine3.SetJustifyH then scanLine3:SetJustifyH("LEFT") end
    if scanLine3.SetWordWrap then scanLine3:SetWordWrap(false) end
    scanLine3:SetTextColor(0.80, 0.72, 0.56, 1)
    f._scanCard, f._scanLine1, f._scanLine2, f._scanLine3 = scanCard, scanLine1, scanLine2, scanLine3

    local syncsCard = CreateFrame("Frame", nil, pageKpi, BACKDROP_TEMPLATE)
    syncsCard:SetSize(336, 84)
    syncsCard:SetPoint("TOPLEFT", scanCard, "TOPRIGHT", 8, 0)
    if syncsCard.SetClipsChildren then syncsCard:SetClipsChildren(true) end
    leatherBox(syncsCard, 0.90, 0.62, 0.49, 0.26)
    local syncsTitle = syncsCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    syncsTitle:SetPoint("TOPLEFT", 10, -8)
    syncsTitle:SetTextColor(0.45, 0.92, 0.56, 1)
    syncsTitle:SetText("RECENT SYNCS")
    local syncRows = {}
    for i = 1, 3 do
        local line = syncsCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        line:SetPoint("TOPLEFT", 10, -26 - (i - 1) * 18)
        line:SetPoint("TOPRIGHT", -10, -26 - (i - 1) * 18)
        if line.SetJustifyH then line:SetJustifyH("LEFT") end
        if line.SetWordWrap then line:SetWordWrap(false) end
        line:SetTextColor(0.95, 0.90, 0.78, 1)
        line:Hide()
        syncRows[i] = line
    end
    f._syncsCard, f._syncRows = syncsCard, syncRows

    local pricePane = CreateFrame("Frame", nil, pageKpi, BACKDROP_TEMPLATE)
    pricePane:SetPoint("TOPLEFT", 14, -156)
    pricePane:SetPoint("BOTTOMRIGHT", -14, 12)
    if pricePane.SetClipsChildren then pricePane:SetClipsChildren(true) end
    leatherBox(pricePane, 0.90, 0.62, 0.49, 0.26)
    f._pricePane = pricePane

    local pHdr = pricePane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pHdr:SetPoint("TOPLEFT", 10, -8)
    pHdr:SetText("LATEST RECEIVED PRICES")

    local colItem = pricePane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    colItem:SetPoint("TOPLEFT", 10, -24)
    colItem:SetTextColor(0.76, 0.66, 0.46, 1)
    colItem:SetText("ITEM")
    local colPrice = pricePane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    colPrice:SetPoint("TOPRIGHT", -218, -24)
    colPrice:SetTextColor(0.76, 0.66, 0.46, 1)
    colPrice:SetText("PRICE")
    local colQty = pricePane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    colQty:SetPoint("TOPRIGHT", -168, -24)
    colQty:SetTextColor(0.76, 0.66, 0.46, 1)
    colQty:SetText("QTY")
    local colFrom = pricePane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    colFrom:SetPoint("TOPRIGHT", -56, -24)
    colFrom:SetTextColor(0.76, 0.66, 0.46, 1)
    colFrom:SetText("PLAYER")
    local colAge = pricePane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    colAge:SetPoint("TOPRIGHT", -10, -24)
    colAge:SetTextColor(0.76, 0.66, 0.46, 1)
    colAge:SetText("TIME")

    for i = 1, MAX_PRICE_ROWS do
        local row = CreateFrame("Frame", nil, pricePane)
        row:SetPoint("TOPLEFT", 8, -39 - (i - 1) * 19)
        row:SetPoint("TOPRIGHT", -8, -39 - (i - 1) * 19)
        row:SetHeight(18)
        row:EnableMouse(true)

        local rPrice = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rPrice:SetPoint("RIGHT", -210, 0)
        local rItem = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rItem:SetPoint("LEFT", 2, 0)
        rItem:SetPoint("RIGHT", rPrice, "LEFT", -8, 0)
        if rItem.SetJustifyH then rItem:SetJustifyH("LEFT") end
        if rItem.SetWordWrap then rItem:SetWordWrap(false) end
        rItem:SetTextColor(1.0, 0.94, 0.80, 1)
        local rQty = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rQty:SetPoint("RIGHT", -160, 0)
        rQty:SetTextColor(0.84, 0.78, 0.66, 1)
        local rFrom = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rFrom:SetPoint("RIGHT", -48, 0)
        rFrom:SetWidth(108)
        if rFrom.SetJustifyH then rFrom:SetJustifyH("RIGHT") end
        if rFrom.SetWordWrap then rFrom:SetWordWrap(false) end
        rFrom:SetTextColor(0.45, 0.90, 0.62, 1)
        local rAge = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rAge:SetPoint("RIGHT", -2, 0)
        rAge:SetTextColor(0.72, 0.65, 0.50, 1)

        row:SetScript("OnEnter", function(selfRow)
            if selfRow._itemID and GameTooltip and GameTooltip.SetOwner then
                GameTooltip:SetOwner(selfRow, "ANCHOR_RIGHT")
                if GameTooltip.SetItemByID then
                    pcall(GameTooltip.SetItemByID, GameTooltip, selfRow._itemID)
                end
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function()
            if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
        end)

        row._item, row._price, row._qty, row._from, row._age = rItem, rPrice, rQty, rFrom, rAge
        row:Hide()
        self.priceRows[i] = row
    end

    -- 3 classic bottom tabs anchored below the main frame
    local tabMap = makeBottomTab(f, "Sync Globe", function() UI:SelectTab("map") end)
    tabMap:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 16, 4)
    local tabLive = makeBottomTab(f, "Live Activity", function() UI:SelectTab("live") end)
    tabLive:SetPoint("LEFT", tabMap, "RIGHT", 4, 0)
    local tabKpi = makeBottomTab(f, "Price Stats", function() UI:SelectTab("kpi") end)
    tabKpi:SetPoint("LEFT", tabLive, "RIGHT", 4, 0)
    f._tabBtns = { map = tabMap, live = tabLive, kpi = tabKpi }

    -- Native WoW bottom-right resize grip (right-click resets size & scale)
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -4, 4)
    if grip.SetNormalTexture then grip:SetNormalTexture(TEX_GRAB_UP) end
    if grip.SetHighlightTexture then grip:SetHighlightTexture(TEX_GRAB_HI) end
    if grip.SetPushedTexture then grip:SetPushedTexture(TEX_GRAB_DN) end
    grip:SetScript("OnMouseDown", function(_, button)
        if button == "RightButton" then
            UI:ResetLayout()
        elseif f.StartSizing then
            f:StartSizing("BOTTOMRIGHT")
        end
    end)
    grip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        if AS.db and AS.db.settings then
            AS.db.settings.uiSize = { f:GetWidth(), f:GetHeight() }
        end
        UI:Reflow()
    end)
    grip:SetScript("OnEnter", function(selfGrip)
        if GameTooltip and GameTooltip.SetOwner then
            GameTooltip:SetOwner(selfGrip, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Resize Window", 1, 0.82, 0)
            GameTooltip:AddLine("Drag to resize. Right-click to reset.", 0.9, 0.85, 0.7)
            GameTooltip:Show()
        end
    end)
    grip:SetScript("OnLeave", function()
        if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
    end)

    f:SetScript("OnSizeChanged", function()
        UI:Reflow()
    end)

    -- Restore saved position & scale
    local pos = AS.db and AS.db.settings and AS.db.settings.uiPos
    if type(pos) == "table" and pos[1] then
        f:ClearAllPoints()
        f:SetPoint(pos[1], UIParent, pos[2] or pos[1], pos[3] or 0, pos[4] or 0)
    end
    local savedScale = (AS.db and AS.db.settings and AS.db.settings.uiScale) or 1.0
    self.frame = f
    self:SetWindowScale(savedScale)

    -- 1s lightweight refresh while visible
    local elapsed = 0
    f:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= 1.0 then
            elapsed = 0
            UI:Refresh()
        end
    end)

    f:Hide()
    self:Reflow()
    self:SelectTab(self.activeTab)
    return f
end

local FEED_COLORS = {
    info = { 0.92, 0.85, 0.70 },
    tx   = { 1.00, 0.82, 0.30 },
    rx   = { 0.38, 0.92, 0.56 },
    warn = { 1.00, 0.55, 0.25 },
    peer = { 0.65, 0.82, 1.00 },
}

function UI:Refresh()
    local f = self.frame
    if not f or not f:IsShown() then return end

    local t = AS.Transport
    local b = AS.Bridge
    local s = AS.db and AS.db.settings or {}
    local q = t and t:QueueInfo() or { queued = 0, batchTotal = 0, batchSent = 0, activeEncoding = "ascii" }

    local lastTs = AS:LastSyncAt()
    local lastSyncStr = lastTs and (AS.ClockText(lastTs) .. " (" .. AS.RelAge(lastTs, true) .. ")") or "Never"
    f._marketLbl:SetText(string.format("Realm: |cffffd100%s|r  |cff8c7e64·|r  Last sync: |cffe6f2ff%s|r", tostring(AS.marketKey or "?"), lastSyncStr))

    local curMode = s.mode or "auto"
    if curMode == "realm" then curMode = "auto" end
    for k, btn in pairs(f._modeBtns) do setBtnActive(btn, k == curMode) end

    local statusText, tone = "Off", "warn"
    if t and t.StatusLabel then statusText, tone = t:StatusLabel() end
    if tone == "ok" then
        local autoTag = (curMode == "auto") and " |cff95d5ff(Auto)|r" or ""
        f._statusTxt:SetTextColor(0.38, 0.94, 0.56, 1)
        f._statusTxt:SetText("Connected: " .. statusText .. autoTag)
    else
        f._statusTxt:SetTextColor(1.0, 0.72, 0.28, 1)
        f._statusTxt:SetText(statusText)
    end

    if f._pushBtn then
        if (q.queued or 0) > 0 then
            setBtnText(f._pushBtn, "Stop (" .. tostring(q.queued) .. ")")
        elseif AS.HasAsyncJob and AS:HasAsyncJob("push") then
            setBtnText(f._pushBtn, "Preparing...")
        else
            setBtnText(f._pushBtn, "Share Now")
        end
    end

    if self.activeTab == "map" then
        if AS.MapUI and AS.MapUI.SyncPeers then
            AS.MapUI:SyncPeers()
        end
        return
    end

    local peers = t and t:GetOnlinePeers() or {}
    local stats = t and t.stats or {}
    local applied = b and b.appliedTotal or 0
    local myCount = b and b:GetDBItemCount() or 0

    if self.activeTab == "live" then
        -- Live Activity cards
        f._cardPeers._value:SetText(tostring(#peers))
        f._cardPeers._sub:SetText("You: " .. AS.FmtCount(myCount) .. " items")
        f._cardSynced._value:SetText(AS.FmtCount(applied))
        f._cardSynced._sub:SetText("Shared: " .. AS.FmtCount(stats.itemsSent or 0))
        local txPkts = stats.pricePktsSent or 0
        local rxPkts = stats.pricePktsRecv or 0
        local avg = txPkts > 0 and string.format("%s / msg", AS.FmtCount((stats.itemsSent or 0) / txPkts)) or "–"
        f._cardPkts._value:SetText(txPkts .. " / " .. rxPkts)
        f._cardPkts._sub:SetText("Avg " .. avg)
        f._cardQueue._value:SetText(tostring(q.queued or 0))
        f._cardQueue._sub:SetText((q.queued or 0) > 0 and "Sending..." or "Ready")
        local pct = (q.batchTotal or 0) > 0 and math.max(0, math.min(1, (q.batchSent or 0) / q.batchTotal)) or 0
        local maxW = f._barBg.GetWidth and f._barBg:GetWidth() or 100
        if maxW <= 1 then maxW = 100 end
        f._barFill:SetWidth(math.max(1, maxW * pct))

        -- Online allies list
        local meName = AS:PlayerName()
        local row1 = self.peerRows[1]
        if row1 then
            row1._dot:SetColorTexture(1.0, 0.82, 0.25, 1)
            row1._name:SetText(meName .. " |cffc4ad7e(You)|r")
            row1._meta:SetText(AS.FmtCount(myCount) .. " items")
            row1:Show()
        end
        local maxPeerRows = self.visiblePeerRows or 12
        for i = 2, MAX_PEER_ROWS do
            local row = self.peerRows[i]
            local p = (i <= maxPeerRows) and peers[i - 1] or nil
            if p then
                if p.via == "bnet" then
                    row._dot:SetColorTexture(0.68, 0.48, 1.0, 1)
                else
                    row._dot:SetColorTexture(0.32, 0.88, 0.48, 1)
                end
                row._name:SetText(p.name)
                local tag = p.via == "bnet" and "Battle.net" or "Channel"
                local timeStr = p.lastDataAt and AS.ClockText(p.lastDataAt) or AS.RelAge(p.lastSeen)
                row._meta:SetText(tag .. " · " .. timeStr)
                row:Show()
            else
                row:Hide()
            end
        end

        -- Dispatch log
        local maxFeedRows = self.visibleFeedRows or 16
        for i = 1, MAX_FEED_ROWS do
            local line = self.feedRows[i]
            local e = (i <= maxFeedRows) and AS.feed[i] or nil
            if e then
                local c = FEED_COLORS[e.kind] or FEED_COLORS.info
                line:SetTextColor(c[1], c[2], c[3], 1)
                line:SetText("|cff8c7e64" .. e.clock .. "|r " .. e.text)
                line:Show()
            else
                line:Hide()
            end
        end
        return
    end

    -- Price Stats (kpi tab)
    local m = AS:Metrics() or {}
    local lifeSent = m.totalItemsSent or 0
    local lifeRecv = m.totalItemsRecv or 0
    local lifeTxP = m.totalPacketsSent or 0
    local lifeRxP = m.totalPacketsRecv or 0
    local lifeScans = m.localFullScans or 0
    local lifeAvg = lifeTxP > 0 and string.format("%s / msg", AS.FmtCount(lifeSent / lifeTxP)) or "–"

    f._kpiSent._value:SetText(AS.FmtCount(lifeSent))
    f._kpiSent._sub:SetText("Today: " .. AS.FmtCount(stats.itemsSent or 0))
    f._kpiRecv._value:SetText(AS.FmtCount(lifeRecv))
    f._kpiRecv._sub:SetText("Today: " .. AS.FmtCount(applied))
    f._kpiScans._value:SetText(tostring(lifeScans))
    f._kpiScans._sub:SetText("This session: " .. tostring(b and b.sessionScans or 0))
    f._kpiDensity._value:SetText(lifeAvg)
    f._kpiDensity._sub:SetText(string.format("Messages: %s / %s", AS.FmtCount(lifeTxP), AS.FmtCount(lifeRxP)))

    local ls = m.lastScan
    local baseTs, baseOwn, baseItems = AS:FullScanBaselineAt()
    if baseTs and (not ls or baseTs > (ls.ts or 0)) then
        local countLbl = (baseItems and baseItems > 0) and (AS.FmtCount(baseItems) .. " items") or "Full DB scan"
        f._scanLine1:SetText(countLbl .. (baseOwn and " (Your scan)" or " (Synced)"))
        f._scanLine2:SetText(AS.ClockText(baseTs, true) .. " (" .. AS.RelAge(baseTs, true) .. ")")
        f._scanLine3:SetText("Database: " .. AS.FmtCount(myCount) .. " items")
    elseif ls then
        f._scanLine1:SetText(AS.FmtCount(ls.items or 0) .. " items scanned")
        f._scanLine2:SetText(AS.ClockText(ls.ts, true) .. " (" .. AS.RelAge(ls.ts, true) .. ")")
        f._scanLine3:SetText("Database: " .. AS.FmtCount(myCount) .. " items")
    else
        f._scanLine1:SetText("No local scan yet")
        f._scanLine2:SetText("Run a Full Scan in Auctionator")
        f._scanLine3:SetText("Database: " .. AS.FmtCount(myCount) .. " items")
    end

    local syncs = t and t.recentSyncs or {}
    if f._syncRows then
        if #syncs == 0 then
            f._syncRows[1]:SetTextColor(0.80, 0.72, 0.56, 1)
            if lastTs then
                f._syncRows[1]:SetText("Last sync: " .. AS.ClockText(lastTs, true) .. " (" .. AS.RelAge(lastTs, true) .. ")")
            else
                f._syncRows[1]:SetText("No syncs yet – waiting for online players")
            end
            f._syncRows[1]:Show()
            for i = 2, #f._syncRows do f._syncRows[i]:Hide() end
        else
            for i = 1, #f._syncRows do
                local sr = syncs[i]
                local line = f._syncRows[i]
                if sr then
                    local clockStr = "|cff8c7e64" .. AS.ClockText(sr.ts, true) .. "|r "
                    if sr.dir == "in" then
                        line:SetTextColor(0.45, 0.92, 0.56, 1)
                        line:SetText(string.format("%sFrom %s  +%s (%s)", clockStr, tostring(sr.peer or "?"), AS.FmtCount(sr.items or 0), tostring(sr.via or "Channel")))
                    else
                        line:SetTextColor(1.0, 0.84, 0.34, 1)
                        line:SetText(string.format("%sShared  %s (%s)", clockStr, AS.FmtCount(sr.items or 0), tostring(sr.via or "Channel")))
                    end
                    line:Show()
                else
                    line:Hide()
                end
            end
        end
    end

    local recent = b and b.recentPrices or {}
    local maxRows = self.visiblePriceRows or 10
    for i = 1, MAX_PRICE_ROWS do
        local row = self.priceRows[i]
        local entry = (i <= maxRows) and recent[i] or nil
        if entry then
            row._itemID = entry.id
            row._item:SetText(resolveItemLabel(entry))
            row._price:SetText(fmtMoney(entry.price))
            row._qty:SetText("x" .. tostring(entry.qty or 1))
            row._from:SetText(tostring(entry.sender or "?"))
            row._age:SetText(AS.ClockText(entry.ts))
            row:Show()
        else
            row._itemID = nil
            row:Hide()
        end
    end
end

function UI:Show()
    local f = self:Create()
    if not f then return end
    f:Show()
    self:Reflow()
    self:Refresh()
end

function UI:Toggle()
    local f = self:Create()
    if not f then return end
    if f:IsShown() then
        f:Hide()
    else
        f:Show()
        self:Reflow()
        self:Refresh()
    end
end

---------------------------------------------------------------------------
-- Compact Auction House freshness badge (tracks full DB scan, not single syncs)
---------------------------------------------------------------------------
function UI:UpdateAHBadge()
    local b = self.ahBadge
    if not b or not b:IsShown() then return end
    local baseTs = AS:FullScanBaselineAt()
    local mode = (AS.db and AS.db.settings and AS.db.settings.mode) or "auto"
    local t = time()
    local r, g, bc, label
    if AS:IsNeutralAH() then
        r, g, bc = 1.0, 0.72, 0.25
        label = "EzSync: Paused (Neutral AH)"
    elseif mode == "off" then
        r, g, bc = 0.60, 0.58, 0.54
        label = "EzSync: Off"
    elseif baseTs and (t - baseTs) < 7200 then
        r, g, bc = 0.34, 0.92, 0.54
        label = "EzSync DB: " .. (AS.FmtPreciseAge(baseTs) or "just now")
    elseif baseTs and (t - baseTs) <= AS.MAX_AGE_SECONDS then
        r, g, bc = 1.0, 0.80, 0.28
        label = "EzSync DB: " .. (AS.FmtPreciseAge(baseTs) or AS.RelAge(baseTs, true))
    elseif baseTs then
        r, g, bc = 1.0, 0.48, 0.34
        label = "EzSync DB: " .. AS.RelAge(baseTs, true)
    else
        r, g, bc = 1.0, 0.48, 0.34
        label = "EzSync DB: No scan"
    end
    b._dot:SetColorTexture(r, g, bc, 1)
    b._text:SetText(label)
    if b._text.GetStringWidth then
        local w = b._text:GetStringWidth() or 120
        b:SetWidth(math.max(125, math.min(220, w + 26)))
    end
end

local function raiseBadgeLevel(btn, ahFrame)
    if not (btn and btn.SetFrameLevel and ahFrame) then return end
    local topLvl = ((ahFrame.GetFrameLevel and ahFrame:GetFrameLevel()) or 1) + 550
    for _, key in ipairs({ "NineSlice", "CloseButton", "TitleContainer" }) do
        local child = ahFrame[key]
        if child and child.GetFrameLevel then
            local ok, lvl = pcall(child.GetFrameLevel, child)
            if ok and type(lvl) == "number" then
                topLvl = math.max(topLvl, lvl + 20)
            end
        end
    end
    btn:SetFrameLevel(topLvl)
end

local function positionAHBadge(btn, ahFrame)
    if not (btn and ahFrame) then return end
    local xOff = -30
    btn:ClearAllPoints()
    btn:SetPoint("TOPRIGHT", ahFrame, "TOPRIGHT", xOff, -2)
    if not (ahFrame.GetChildren and ahFrame.GetRight) then return end
    local okR, ahRight = pcall(ahFrame.GetRight, ahFrame)
    if not okR or type(ahRight) ~= "number" then return end
    local ahTop = nil
    if ahFrame.GetTop then
        local okT, valT = pcall(ahFrame.GetTop, ahFrame)
        if okT and type(valT) == "number" then ahTop = valT end
    end
    local ahWidth = (ahFrame.GetWidth and ahFrame:GetWidth()) or 800
    local btnW = (btn.GetWidth and btn:GetWidth()) or 160
    local btnH = (btn.GetHeight and btn:GetHeight()) or 18
    local bT = ahTop and (ahTop - 2) or (btn.GetTop and btn:GetTop())
    local bB = ahTop and (bT - btnH) or (btn.GetBottom and btn:GetBottom())
    if type(bT) ~= "number" or type(bB) ~= "number" then return end
    local children = { ahFrame:GetChildren() }
    for _ = 1, 4 do
        local bR = ahRight + xOff
        local bL = bR - btnW
        local shifted = false
        for i = 1, #children do
            local c = children[i]
            if c and c ~= btn and c ~= ahFrame.NineSlice and c ~= ahFrame.TitleContainer and c ~= ahFrame.CloseButton
                and c.IsShown and c:IsShown() and c.GetLeft and c.GetRight and c.GetTop and c.GetBottom then
                local cL, cR, cT, cB = c:GetLeft(), c:GetRight(), c:GetTop(), c:GetBottom()
                if type(cL) == "number" and type(cR) == "number" and type(cT) == "number" and type(cB) == "number" then
                    local cW, cH = cR - cL, cT - cB
                    if cW > 0 and cW < ahWidth * 0.5 and cH > 0 and cH <= 42
                        and bL < cR and bR > cL and bB < cT and bT > cB then
                        xOff = (cL - ahRight) - 4
                        if math.abs(xOff) + btnW > ahWidth * 0.48 then
                            btn:ClearAllPoints()
                            btn:SetPoint("TOPLEFT", ahFrame, "TOPLEFT", 66, -2)
                            return
                        end
                        shifted = true
                        break
                    end
                end
            end
        end
        if not shifted then break end
    end
    btn:ClearAllPoints()
    btn:SetPoint("TOPRIGHT", ahFrame, "TOPRIGHT", xOff, -2)
end

function UI:AttachAHBadge()
    local ahFrame = rawget(_G, "AuctionHouseFrame")
    if not ahFrame then return nil end

    local btn = self.ahBadge
    if not btn then
        btn = CreateFrame("Button", "AuctionatorEzSyncAHBadge", ahFrame, BACKDROP_TEMPLATE)
        btn:SetSize(160, 18)
        if btn.SetBackdrop then
            btn:SetBackdrop({
                bgFile = "Interface\\Buttons\\WHITE8X8",
                edgeFile = "Interface\\Buttons\\WHITE8X8",
                edgeSize = 1,
                insets = { left = 1, right = 1, top = 1, bottom = 1 },
            })
            btn:SetBackdropColor(0.08, 0.06, 0.04, 0.90)
            btn:SetBackdropBorderColor(0.68, 0.54, 0.26, 0.95)
        end

        local dot = btn:CreateTexture(nil, "OVERLAY")
        dot:SetSize(7, 7)
        dot:SetPoint("LEFT", 7, 0)
        dot:SetColorTexture(0.60, 0.58, 0.54, 1)

        local txt = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        txt:SetPoint("LEFT", dot, "RIGHT", 5, 0)
        txt:SetTextColor(0.95, 0.90, 0.78, 1)
        txt:SetText("EzSync DB: No scan")

        btn._dot = dot
        btn._text = txt

        btn:SetScript("OnClick", function()
            UI:Toggle()
        end)
        btn:SetScript("OnEnter", function(selfBtn)
            if selfBtn.SetBackdropBorderColor then
                selfBtn:SetBackdropBorderColor(1.0, 0.84, 0.36, 1.0)
            end
            if not (GameTooltip and GameTooltip.SetOwner) then return end
            GameTooltip:SetOwner(selfBtn, "ANCHOR_BOTTOMLEFT")
            GameTooltip:AddLine("Auctionator EzSync  v" .. AS.version, 1.0, 0.82, 0.0)
            local baseTs, isOwn = AS:FullScanBaselineAt()
            if baseTs then
                local age = AS.FmtPreciseAge(baseTs) or AS.RelAge(baseTs, true)
                local src = isOwn and "Your scan" or "Synced"
                GameTooltip:AddDoubleLine("Full DB Scan:", AS.ClockText(baseTs, true) .. " (" .. age .. ") – " .. src, 0.82, 0.76, 0.62, 1, 1, 1)
            else
                GameTooltip:AddDoubleLine("Full DB Scan:", "None yet", 0.82, 0.76, 0.62, 1.0, 0.55, 0.35)
            end
            local lastSync = AS:LastSyncAt()
            if lastSync then
                GameTooltip:AddDoubleLine("Latest Sync:", AS.ClockText(lastSync, true) .. " (" .. AS.RelAge(lastSync, true) .. ")", 0.82, 0.76, 0.62, 0.52, 0.92, 0.70)
            else
                GameTooltip:AddDoubleLine("Latest Sync:", "Never", 0.82, 0.76, 0.62, 0.76, 0.70, 0.56)
            end
            if AS.Bridge and AS.Bridge.CountRecentPrices then
                local recentTotal, recentSynced = AS.Bridge:CountRecentPrices(7200)
                local suffix = recentSynced > 0 and (" (" .. AS.FmtCount(recentSynced) .. " synced)") or ""
                GameTooltip:AddDoubleLine("Fresh Prices (2h):", AS.FmtCount(recentTotal) .. " unique" .. suffix, 0.82, 0.76, 0.62, 0.52, 0.92, 0.70)
            end
            if AS.Transport then
                local statusText = AS.Transport:StatusLabel()
                local peers = AS.Transport:GetOnlinePeers()
                GameTooltip:AddDoubleLine("Status:", tostring(statusText), 0.82, 0.76, 0.62, 0.95, 0.88, 0.70)
                GameTooltip:AddDoubleLine("Online Allies:", tostring(#peers), 0.82, 0.76, 0.62, 1, 1, 1)
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Click to open Auctionator EzSync.", 0.62, 0.80, 1.0)
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function(selfBtn)
            if selfBtn.SetBackdropBorderColor then
                selfBtn:SetBackdropBorderColor(0.68, 0.54, 0.26, 0.95)
            end
            if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
        end)

        local acc = 0
        btn:SetScript("OnUpdate", function(_, dt)
            acc = acc + dt
            if acc >= 15.0 then
                acc = 0
                UI:UpdateAHBadge()
            end
        end)
        btn:SetScript("OnShow", function()
            UI:UpdateAHBadge()
        end)
        self.ahBadge = btn
    end

    raiseBadgeLevel(btn, ahFrame)
    btn:Show()
    self:UpdateAHBadge()
    positionAHBadge(btn, ahFrame)
    if C_Timer and C_Timer.After then
        C_Timer.After(0.1, function()
            if UI.ahBadge and ahFrame and (not ahFrame.IsShown or ahFrame:IsShown()) then
                positionAHBadge(UI.ahBadge, ahFrame)
            end
        end)
    end
    return btn
end

AS:On("AUCTION_HOUSE_SHOW", function()
    UI:AttachAHBadge()
end)

AS:On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(iType)
    local pit = Enum and rawget(Enum, "PlayerInteractionType")
    if pit and iType == pit.Auctioneer then
        UI:AttachAHBadge()
    end
end)

UI.refreshPending = false

function UI:ScheduleRefresh()
    if self.ahBadge and self.ahBadge:IsShown() then
        self:UpdateAHBadge()
    end
    if not self.frame or not self.frame:IsShown() then return end
    if C_Timer and C_Timer.After then
        if self.refreshPending then return end
        self.refreshPending = true
        C_Timer.After(0, function()
            UI.refreshPending = false
            UI:Refresh()
        end)
    else
        self:Refresh()
    end
end

for _, evt in ipairs({ "FEED_UPDATED", "PEERS_UPDATED", "STATS_UPDATED", "SETTINGS_CHANGED", "HOUSE_CHANGED" }) do
    AS:RegisterCallback(evt, function() UI:ScheduleRefresh() end)
end
