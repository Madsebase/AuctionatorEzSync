-- AuctionatorEzSync: authentic WoW: Forever / Classic Azeroth UI.
-- Movable, resizable (bottom-right grip), with Minimap button, native Blizzard Options integration,
-- 3-step v1.0.0 welcome walkthrough, top-bar DB Validity pill, and 4 bottom tabs:
--   1. Sync Globe (3D Arcane Astrolabe with session-locked ally wisps)
--   2. Live Activity (session cards, online allies, activity log)
--   3. Price Stats (database validity KPIs, latest full scan, recent syncs, latest received prices)
--   4. Market Lookup (out-in-the-world DB search + neutral 7d trend + daily fluctuation history)
local _, AS = ...

local UI = {
    frame = nil,
    importFrame = nil,
    welcomeFrame = nil,
    welcomePage = 1,
    minimapBtn = nil,
    ahBadge = nil,
    settingsRegistered = false,
    settingsCategoryID = nil,
    welcomeScheduled = false,
    welcomeWaitCombat = false,
    linkHooked = false,
    activeTab = "map",
    peerRows = {},
    feedRows = {},
    priceRows = {},
    lookupRows = {},
    histRows = {},
    suggestRows = {},
    suggestions = {},
    suggestIdx = 0,
    lookupResults = {},
    lookupTotal = 0,
    lookupOffset = 0,
    lookupQuery = "",
    lookupSearching = false,
    lookupSearchSeq = 0,
    lookupProgFrac = 0,
    lookupProgPhase = nil,
    lookupDirty = false,
    selectedLookupKey = nil,
    selectedHistory = nil,
    histOffset = 0,
}
AS.UI = UI

local DEFAULT_W, DEFAULT_H = 620, 500
local MIN_W, MIN_H = 520, 440
local MAX_W, MAX_H = 1080, 840
local MAX_PEER_ROWS = 32
local MAX_FEED_ROWS = 40
local MAX_PRICE_ROWS = 32
local MAX_LOOKUP_ROWS = 24
local MAX_SUGGEST_ROWS = 8
local MAX_HIST_ROWS = 14
local MAX_EXPORT_ITEMS = 15000

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local TEX_ROCK = "Interface\\FrameGeneral\\UI-Background-Rock"
local TEX_TOOLTIP_BORDER = "Interface\\Tooltips\\UI-Tooltip-Border"
local TEX_DIALOG_BG = "Interface\\DialogFrame\\UI-DialogBox-Background"
local TEX_DIALOG_BORDER = "Interface\\DialogFrame\\UI-DialogBox-Border"
local TEX_MINIMAP_ICON = AS.TEX_MINIMAP_ICON or "Interface\\AddOns\\AuctionatorEzSync\\Media\\MinimapIcon"
local TEX_GLOBE_ICON = AS.TEX_GLOBE_ICON or "Interface\\AddOns\\AuctionatorEzSync\\Media\\GlobeCoin"
local TEX_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local TEX_GEAR = "Interface\\Buttons\\UI-OptionsButton"
local TEX_QUESTION_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local TEX_GRAB_UP = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up"
local TEX_GRAB_HI = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight"
local TEX_GRAB_DN = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down"
local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
local COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"

local QUALITY_HEX = {
    [0] = "9d9d9d",
    [1] = "ffffff",
    [2] = "1eff00",
    [3] = "0070dd",
    [4] = "a335ee",
    [5] = "ff8000",
    [6] = "e6cc80",
}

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

local function applyCircleMask(parent, tex)
    if parent and tex and parent.CreateMaskTexture and tex.AddMaskTexture then
        local mask = parent:CreateMaskTexture()
        mask:SetTexture(TEX_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        mask:SetAllPoints(tex)
        tex:AddMaskTexture(mask)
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

-- Neutral percentage formatter (no green/red "deal/spike" judgment).
local function fmtNeutralPct(pct)
    if type(pct) ~= "number" then return "–" end
    local rounded = math.floor(math.abs(pct) + 0.5)
    if rounded == 0 then return "0%" end
    if pct > 0 then
        return "+" .. tostring(rounded) .. "%"
    end
    return "-" .. tostring(rounded) .. "%"
end

local function resolveSuffixLabel(index)
    if AS.Bridge and AS.Bridge.ResolveSuffixName then
        return AS.Bridge:ResolveSuffixName(index)
    end
    return nil
end

local function resolveItemLabel(entry)
    local id = entry.id
    local name = nil
    local quality = nil
    if AS.Bridge and AS.Bridge.ResolveItemInfo then
        local info = AS.Bridge:ResolveItemInfo(id)
        if info then
            name = info.name
            quality = info.quality
        end
    else
        if C_Item and C_Item.GetItemNameByID then
            local ok, n = pcall(C_Item.GetItemNameByID, id)
            if ok and type(n) == "string" and n ~= "" then name = n end
        end
        if not name and C_Item and C_Item.RequestLoadItemDataByID then
            pcall(C_Item.RequestLoadItemDataByID, id)
        end
    end
    local label = name or ("Item #" .. tostring(id))
    if quality and QUALITY_HEX[quality] and quality >= 2 then
        label = "|cff" .. QUALITY_HEX[quality] .. label .. "|r"
    end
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

-- Shared rich Database Validity tooltip used by AH pill, /aez top ribbon pill, and Minimap button.
-- If `tooltip` is already owned (e.g. LibDBIcon OnTooltipShow), populate it directly without SetOwner/Show.
local function showValidityTooltip(owner, anchor, clickLines, existingTooltip)
    local tt = existingTooltip or GameTooltip
    if not tt then return end
    if not existingTooltip then
        if not tt.SetOwner then return end
        tt:SetOwner(owner, anchor or "ANCHOR_BOTTOMLEFT")
    end
    tt:AddLine("Auctionator EzSync  v" .. AS.version, 1.0, 0.82, 0.0)
    local baseTs, isOwn = AS:FullScanBaselineAt()
    if baseTs then
        local age = AS.FmtPreciseAge(baseTs) or AS.RelAge(baseTs, true)
        local src = isOwn and "Your scan" or "Synced"
        tt:AddDoubleLine("Full DB Scan:", AS.ClockText(baseTs, true) .. " (" .. age .. ") – " .. src, 0.82, 0.76, 0.62, 1, 1, 1)
    else
        tt:AddDoubleLine("Full DB Scan:", "None yet", 0.82, 0.76, 0.62, 1.0, 0.55, 0.35)
    end
    local lastSync = AS:LastSyncAt()
    if lastSync then
        tt:AddDoubleLine("Latest Sync:", AS.ClockText(lastSync, true) .. " (" .. AS.RelAge(lastSync, true) .. ")", 0.82, 0.76, 0.62, 0.52, 0.92, 0.70)
    else
        tt:AddDoubleLine("Latest Sync:", "Never", 0.82, 0.76, 0.62, 0.76, 0.70, 0.56)
    end
    if AS.Bridge and AS.Bridge.CountRecentPrices then
        local recentTotal, recentSynced = AS.Bridge:CountRecentPrices(7200)
        local suffix = recentSynced > 0 and (" (" .. AS.FmtCount(recentSynced) .. " synced)") or ""
        tt:AddDoubleLine("Fresh Prices (2h):", AS.FmtCount(recentTotal) .. " unique" .. suffix, 0.82, 0.76, 0.62, 0.52, 0.92, 0.70)
    end
    if AS.Transport then
        local statusText = AS.Transport:StatusLabel()
        local peers = AS.Transport:GetOnlinePeers()
        tt:AddDoubleLine("Status:", tostring(statusText), 0.82, 0.76, 0.62, 0.95, 0.88, 0.70)
        tt:AddDoubleLine("Online Allies:", tostring(#peers), 0.82, 0.76, 0.62, 1, 1, 1)
    end
    if type(clickLines) == "table" and #clickLines > 0 then
        tt:AddLine(" ")
        for i = 1, #clickLines do
            local cl = clickLines[i]
            tt:AddLine(cl[1], cl[2] or 0.62, cl[3] or 0.80, cl[4] or 1.0)
        end
    end
    if not existingTooltip and tt.Show then
        tt:Show()
    end
end

local function fmtCompactHistDate(d)
    if type(d) ~= "table" then return "" end
    local Auc = AS.GetAuctionator()
    local day0 = Auc and Auc.Constants and Auc.Constants.SCAN_DAY_0
    if type(d.rawDay) == "number" and type(day0) == "number" then
        local todayDay = math.floor((time() - day0) / 86400)
        if d.rawDay == todayDay then
            return "Today"
        elseif d.rawDay == todayDay - 1 then
            return "Yesterday"
        end
        local ts = d.rawDay * 86400 + day0
        if date then
            local ok, s = pcall(date, "%d %b", ts)
            if ok and type(s) == "string" and s ~= "" then
                return s
            end
        end
    end
    local raw = tostring(d.date or "")
    if raw ~= "" then
        local stripped = raw:gsub("^[^,]+,%s*", "")
        stripped = stripped:gsub("^(%a%a%a)%a+%s+", "%1 ")
        return stripped
    end
    return d.rawDay and ("Day " .. tostring(d.rawDay)) or ""
end

local function makePillButton(parent, name, onClick)
    local btn = CreateFrame("Button", name, parent, BACKDROP_TEMPLATE)
    btn:SetSize(160, 18)
    if btn.SetBackdrop then
        btn:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Buttons\\WHITE8X8",
            edgeSize = 1,
            insets = { left = 1, right = 1, top = 1, bottom = 1 },
        })
        btn:SetBackdropColor(0.08, 0.06, 0.04, 0.92)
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
    if onClick then btn:SetScript("OnClick", onClick) end
    return btn
end

local function updatePillVisual(btn)
    if not btn then return end
    local _, r, g, bc, label
    if AS.DatabaseValidityInfo then
        _, r, g, bc, label = AS:DatabaseValidityInfo()
    else
        r, g, bc, label = 1.0, 0.48, 0.34, "EzSync DB: No scan"
    end
    btn._dot:SetColorTexture(r, g, bc, 1)
    btn._text:SetText(label)
    if btn._text.GetStringWidth then
        local w = btn._text:GetStringWidth() or 120
        btn:SetWidth(math.max(125, math.min(220, w + 26)))
    end
end

---------------------------------------------------------------------------
-- Native Blizzard Addon Options Category (Settings API)
---------------------------------------------------------------------------
function UI:RegisterSettingsPanel()
    if self.settingsRegistered or not (AS.db and AS.db.settings) then return end
    if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnSetting
        and Settings.CreateCheckbox and Settings.RegisterAddOnCategory) then
        return
    end
    self.settingsRegistered = true

    local category = Settings.RegisterVerticalLayoutCategory("Auctionator EzSync")
    local s = AS.db.settings

    local function addCheckbox(varKey, label, tooltip, defaultVal, onChange)
        local setting = Settings.RegisterAddOnSetting(
            category,
            "AuctionatorEzSync_" .. varKey,
            varKey,
            s,
            "boolean",
            label,
            defaultVal
        )
        if setting and setting.SetValueChangedCallback and onChange then
            setting:SetValueChangedCallback(function(_, val)
                onChange(val)
            end)
        end
        Settings.CreateCheckbox(category, setting, tooltip)
        return setting
    end

    self.minimapSetting = addCheckbox(
        "showMinimap",
        "Show Minimap Button",
        "Display the draggable Auctionator EzSync icon on the edge of your Minimap for quick status checks, Market Lookup, and Options.",
        true,
        function()
            UI:UpdateMinimapButton()
        end
    )

    addCheckbox(
        "showAHBadge",
        "Show Auction House Status Pill",
        "Show the compact EzSync DB freshness pill in the top bar of the Auction House window.",
        true,
        function(val)
            if val == false then
                if UI.ahBadge then UI.ahBadge:Hide() end
            else
                local ahFrame = rawget(_G, "AuctionHouseFrame")
                if ahFrame and (not ahFrame.IsShown or ahFrame:IsShown()) then
                    UI:AttachAHBadge()
                end
            end
        end
    )

    addCheckbox(
        "preciseTooltipAge",
        "Show Exact Price Age on Item Tooltips",
        "Upgrade Auctionator's coarse '< a day' tooltip line to show the exact minutes or hours since that item's price was scanned or synced.",
        true
    )

    if Settings.CreateDropdown and Settings.CreateControlTextContainer then
        local modeSetting = Settings.RegisterAddOnSetting(
            category,
            "AuctionatorEzSync_mode",
            "mode",
            s,
            "string",
            "Sync Network Mode",
            "auto"
        )
        if modeSetting and modeSetting.SetValueChangedCallback then
            modeSetting:SetValueChangedCallback(function()
                AS:Fire("SETTINGS_CHANGED")
            end)
        end
        local function getModeOptions()
            local container = Settings.CreateControlTextContainer()
            container:Add("auto", "Auto (Battle.net -> Realm Channel -> Guild)")
            container:Add("bnet", "Battle.net Friends Only")
            container:Add("guild", "Guild Only")
            container:Add("off", "Off (Disable Price Sharing)")
            return container:GetData()
        end
        Settings.CreateDropdown(
            category,
            modeSetting,
            getModeOptions,
            "Choose how Auctionator EzSync connects with online allies on your realm."
        )
    end

    addCheckbox(
        "chatSyncAlerts",
        "Chat Alert on Full-Scan Sync",
        "Print a short one-line chat message when an ally sync refreshes your full database baseline while you are out in the world.",
        false
    )

    addCheckbox(
        "debug",
        "Debug Chat Logging",
        "Print verbose sync diagnostics to chat for troubleshooting.",
        false
    )

    Settings.RegisterAddOnCategory(category)
    if category and category.GetID then
        self.settingsCategoryID = category:GetID()
    end
end

function UI:OpenOptions()
    if not self.settingsRegistered then
        self:RegisterSettingsPanel()
    end
    if InCombatLockdown and InCombatLockdown() then
        AS:Print("Blizzard Options cannot be opened during combat.")
        return false
    end
    if self.settingsCategoryID then
        if Settings and Settings.OpenToCategory then
            Settings.OpenToCategory(self.settingsCategoryID)
            return true
        elseif C_SettingsUtil and C_SettingsUtil.OpenSettingsPanel then
            C_SettingsUtil.OpenSettingsPanel(self.settingsCategoryID)
            return true
        end
    end
    AS:Print("Options are available under Escape -> Options -> AddOns -> Auctionator EzSync.")
    return false
end

---------------------------------------------------------------------------
-- Draggable Minimap Button (standard LibDBIcon-1.0 + LDB, with fallback)
---------------------------------------------------------------------------
local MINIMAP_CLICK_LINES = {
    { "Left-Click: Open Auctionator EzSync", 0.62, 0.80, 1.0 },
    { "Shift-Click: Pull missing prices now", 0.78, 0.88, 1.0 },
    { "Right-Click: Open Options   ·   Drag: Move", 0.74, 0.72, 0.66 },
}

local function attachValidityDot(btn)
    if not btn or btn._dot or not btn.CreateTexture then return end
    local dotBg = btn:CreateTexture(nil, "OVERLAY", nil, 1)
    dotBg:SetSize(9, 9)
    dotBg:SetPoint("BOTTOMRIGHT", -3, 3)
    dotBg:SetColorTexture(0.06, 0.05, 0.04, 0.95)

    local dot = btn:CreateTexture(nil, "OVERLAY", nil, 2)
    dot:SetSize(7, 7)
    dot:SetPoint("CENTER", dotBg, "CENTER", 0, 0)
    dot:SetColorTexture(0.34, 0.92, 0.54, 1)
    btn._dot = dot
end

local function handleMinimapClick(button)
    if button == "RightButton" then
        UI:OpenOptions()
    elseif IsShiftKeyDown and IsShiftKeyDown() then
        if AS.Transport and AS.Transport.RequestSync then
            local ok, why = AS.Transport:RequestSync()
            if not ok then AS:Print("Sync skipped: " .. tostring(why)) end
        end
    else
        UI:Toggle()
    end
end

function UI:UpdateMinimapButton()
    if not (AS.db and AS.db.settings) then return end
    local show = (AS.db.settings.showMinimap ~= false)
    if type(AS.db.settings.minimap) ~= "table" then
        AS.db.settings.minimap = { hide = not show }
    end
    AS.db.settings.minimap.hide = not show

    if self.ldbIcon then
        if show then
            if self.ldbIcon.Show then self.ldbIcon:Show("AuctionatorEzSync") end
        else
            if self.ldbIcon.Hide then self.ldbIcon:Hide("AuctionatorEzSync") end
        end
        local ldbBtn = self.ldbIcon.GetMinimapButton and self.ldbIcon:GetMinimapButton("AuctionatorEzSync") or self.minimapBtn
        if ldbBtn then
            self.minimapBtn = ldbBtn
            attachValidityDot(ldbBtn)
            if ldbBtn._dot and AS.DatabaseValidityInfo then
                local _, r, g, b = AS:DatabaseValidityInfo()
                ldbBtn._dot:SetColorTexture(r, g, b, 1)
            end
        end
        return
    end

    local btn = self.minimapBtn
    if not btn then return end
    local mm = rawget(_G, "Minimap")
    if mm then
        local angle = math.rad(tonumber(AS.db.settings.minimapAngle) or 208)
        local radius = (((mm.GetWidth and mm:GetWidth()) or 140) * 0.5) + 5
        btn:ClearAllPoints()
        btn:SetPoint("CENTER", mm, "CENTER", radius * math.cos(angle), radius * math.sin(angle))
    end
    if btn._dot and AS.DatabaseValidityInfo then
        local _, r, g, b = AS:DatabaseValidityInfo()
        btn._dot:SetColorTexture(r, g, b, 1)
    end
    btn:SetShown(show)
end

function UI:SetMinimapShown(shown)
    if not (AS.db and AS.db.settings) then return end
    local flag = shown and true or false
    if self.minimapSetting and self.minimapSetting.SetValue then
        pcall(self.minimapSetting.SetValue, self.minimapSetting, flag)
    end
    AS.db.settings.showMinimap = flag
    if type(AS.db.settings.minimap) ~= "table" then
        AS.db.settings.minimap = { hide = not flag }
    else
        AS.db.settings.minimap.hide = not flag
    end
    if not self.minimapBtn and not self.ldbIcon then
        self:CreateMinimapButton()
    else
        self:UpdateMinimapButton()
    end
end

function UI:CreateMinimapButton()
    if self.minimapBtn or self.ldbIcon then
        self:UpdateMinimapButton()
        return self.minimapBtn
    end

    local libStub = rawget(_G, "LibStub")
    local ldb = libStub and libStub("LibDataBroker-1.1", true) or nil
    local ldbIcon = libStub and libStub("LibDBIcon-1.0", true) or nil
    if ldb and ldbIcon and ldb.NewDataObject and ldbIcon.Register then
        if AS.db and AS.db.settings then
            if type(AS.db.settings.minimap) ~= "table" then
                AS.db.settings.minimap = { hide = (AS.db.settings.showMinimap == false) }
            else
                AS.db.settings.minimap.hide = (AS.db.settings.showMinimap == false)
            end
        end
        local dataObj = self.ldbObject or ldb:NewDataObject("AuctionatorEzSync", {
            type = "launcher",
            label = "Auctionator EzSync",
            icon = TEX_MINIMAP_ICON,
            OnClick = function(_, button)
                handleMinimapClick(button)
            end,
            OnTooltipShow = function(tt)
                showValidityTooltip(nil, nil, MINIMAP_CLICK_LINES, tt)
            end,
        })
        self.ldbObject = dataObj
        self.ldbIcon = ldbIcon
        if not ldbIcon.IsRegistered or not ldbIcon:IsRegistered("AuctionatorEzSync") then
            ldbIcon:Register("AuctionatorEzSync", dataObj, AS.db and AS.db.settings and AS.db.settings.minimap or {})
        end
        local ldbBtn = ldbIcon.GetMinimapButton and ldbIcon:GetMinimapButton("AuctionatorEzSync") or nil
        if ldbBtn then
            self.minimapBtn = ldbBtn
            attachValidityDot(ldbBtn)
        end
        self:UpdateMinimapButton()
        return self.minimapBtn
    end

    -- Fallback for headless environments without LibDBIcon-1.0 loaded
    local mm = rawget(_G, "Minimap")
    if not mm then return nil end

    local btn = CreateFrame("Button", "AuctionatorEzSyncMinimapButton", mm)
    btn:SetSize(32, 32)
    btn:SetFrameStrata("MEDIUM")
    if btn.SetFrameLevel then btn:SetFrameLevel(8) end
    if btn.RegisterForClicks then btn:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    if btn.RegisterForDrag then btn:RegisterForDrag("LeftButton") end

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(TEX_MASK)
    bg:SetSize(22, 22)
    bg:SetPoint("CENTER", 0, 0)
    bg:SetVertexColor(0.07, 0.09, 0.13, 0.96)

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(TEX_MINIMAP_ICON)
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER", 0, 0)
    if icon.SetTexCoord then icon:SetTexCoord(0.05, 0.95, 0.05, 0.95) end
    applyCircleMask(btn, icon)

    local border = btn:CreateTexture(nil, "OVERLAY", nil, 0)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(54, 54)
    border:SetPoint("TOPLEFT", 0, 0)

    attachValidityDot(btn)

    if btn.SetHighlightTexture then
        btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    end

    btn._dragging = false
    btn:SetScript("OnDragStart", function(selfBtn)
        selfBtn._dragging = true
    end)
    btn:SetScript("OnDragStop", function(selfBtn)
        selfBtn._dragging = false
    end)
    btn:SetScript("OnUpdate", function(selfBtn)
        if not selfBtn._dragging or not GetCursorPosition or not UIParent then return end
        local cx, cy = GetCursorPosition()
        local scale = (UIParent.GetScale and UIParent:GetScale()) or 1
        local left = (mm.GetLeft and mm:GetLeft()) or 0
        local bottom = (mm.GetBottom and mm:GetBottom()) or 0
        local mw = (mm.GetWidth and mm:GetWidth()) or 140
        local mh = (mm.GetHeight and mm:GetHeight()) or 140
        local mx = (cx / scale) - left - (mw * 0.5)
        local my = (cy / scale) - bottom - (mh * 0.5)
        if AS.db and AS.db.settings then
            AS.db.settings.minimapAngle = math.deg(math.atan2(my, mx))
            UI:UpdateMinimapButton()
        end
    end)

    btn:SetScript("OnClick", function(_, button)
        handleMinimapClick(button)
    end)

    btn:SetScript("OnEnter", function(selfBtn)
        showValidityTooltip(selfBtn, "ANCHOR_LEFT", MINIMAP_CLICK_LINES)
    end)
    btn:SetScript("OnLeave", function()
        if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
    end)

    self.minimapBtn = btn
    self:UpdateMinimapButton()
    return btn
end

---------------------------------------------------------------------------
-- 1-Time v1.0.0 Welcome & 3-Page In-Game Walkthrough Modal
---------------------------------------------------------------------------
local WELCOME_PAGES = {
    {
        step = "Step 1 of 3  ·  Welcome",
        heading = "Thank You for Downloading Auctionator EzSync!",
        body = "Auctionator EzSync keeps your item tooltips current automatically by sharing live Auctionator prices directly between online players on your realm – no external desktop app or setup required.",
        calloutTitle = "Help Keep Realm Prices Fresh",
        calloutBody = "Whenever you visit a city Auction House, consider running an Auctionator Full Scan every once in a while. A single player's Full Scan refreshes thousands of prices for every ally online!",
    },
    {
        step = "Step 2 of 3  ·  What You Can See In-Game",
        heading = "Quick Tour of Your EzSync Window (/aez)",
        body = "•  DB Validity Pill (Top Bar, Minimap & Auction House): Shows at a glance whether your database is Fresh (< 2h), Aging (2h–6h), or Stale.\n\n"
            .. "•  Sync Globe & Live Activity: Watch allies sync as session-colored wisps and click any wisp to request newer prices.\n\n"
            .. "•  Price Stats & Market Lookup: Search any item in your synced database while out questing or farming, and click it to inspect its multi-day price fluctuations.",
        calloutTitle = "Tip: Shift-Click Any Item",
        calloutBody = "Open the Market Lookup tab and Shift-click an item from your bags, chat, or crafting window to jump straight to its historical price range.",
    },
    {
        step = "Step 3 of 3  ·  Minimap Button",
        heading = "Quick Access on Your Minimap",
        body = "We added a draggable Dual-Orbit Minimap button so you can check database freshness or open Market Lookup without typing slash commands:\n\n"
            .. "•  Left-Click: Open or close EzSync (/aez)\n"
            .. "•  Shift-Click: Pull missing prices now\n"
            .. "•  Right-Click: Open Options   ·   Drag: Move around Minimap",
        calloutTitle = "Easy to Toggle Anytime",
        calloutBody = "Prefer a clean Minimap? Choose below – you can always turn it back on or off via the Cogwheel button in /aez or Escape -> Options -> AddOns.",
    },
}

local function refreshWelcomePage(f)
    if not f then return end
    local pageIdx = math.max(1, math.min(#WELCOME_PAGES, UI.welcomePage or 1))
    UI.welcomePage = pageIdx
    local spec = WELCOME_PAGES[pageIdx]
    f._stepLbl:SetText(spec.step)
    f._heading:SetText(spec.heading)
    f._body:SetText(spec.body)
    f._calloutTitle:SetText(spec.calloutTitle)
    f._calloutBody:SetText(spec.calloutBody)

    local isFirst = (pageIdx == 1)
    local isLast = (pageIdx == #WELCOME_PAGES)
    f._backBtn:SetShown(not isFirst)
    f._nextBtn:SetShown(not isLast)
    f._hideMiniBtn:SetShown(isLast)
    f._keepMiniBtn:SetShown(isLast)
end

function UI:EnsureWelcomeModal()
    if self.welcomeFrame then return self.welcomeFrame end
    local f = CreateFrame("Frame", "AuctionatorEzSyncWelcomeFrame", UIParent, BACKDROP_TEMPLATE)
    f:SetSize(500, 326)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    if f.SetClampedToScreen then f:SetClampedToScreen(true) end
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
        UISpecialFrames[#UISpecialFrames + 1] = "AuctionatorEzSyncWelcomeFrame"
    end

    local badgeHolder = CreateFrame("Frame", nil, f)
    badgeHolder:SetSize(40, 40)
    badgeHolder:SetPoint("TOPLEFT", 18, -16)
    local rim = badgeHolder:CreateTexture(nil, "BORDER")
    rim:SetTexture(TEX_MASK)
    rim:SetSize(42, 42)
    rim:SetPoint("CENTER", 0, 0)
    rim:SetVertexColor(0.92, 0.74, 0.30, 1)
    local logo = badgeHolder:CreateTexture(nil, "ARTWORK")
    logo:SetTexture(TEX_MINIMAP_ICON)
    logo:SetSize(36, 36)
    logo:SetPoint("CENTER", 0, 0)
    if logo.SetTexCoord then logo:SetTexCoord(0.05, 0.95, 0.05, 0.95) end
    applyCircleMask(badgeHolder, logo)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 66, -18)
    title:SetText("Auctionator EzSync")

    local stepLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    stepLbl:SetPoint("TOPLEFT", 66, -38)
    stepLbl:SetTextColor(0.56, 0.92, 0.70, 1)
    f._stepLbl = stepLbl

    local close = makeBtn(f, "X", 24, 22, function()
        if AS.db then AS.db.seenWelcome100 = true end
        f:Hide()
    end)
    close:SetPoint("TOPRIGHT", -14, -14)

    local contentBox = CreateFrame("Frame", nil, f, BACKDROP_TEMPLATE)
    contentBox:SetPoint("TOPLEFT", 16, -64)
    contentBox:SetPoint("BOTTOMRIGHT", -16, 48)
    leatherBox(contentBox, 0.94, 0.62, 0.49, 0.26)

    local heading = contentBox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    heading:SetPoint("TOPLEFT", 14, -12)
    heading:SetPoint("TOPRIGHT", -14, -12)
    if heading.SetJustifyH then heading:SetJustifyH("LEFT") end
    heading:SetTextColor(1.0, 0.88, 0.46, 1)
    f._heading = heading

    local body = contentBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    body:SetPoint("TOPLEFT", 14, -34)
    body:SetPoint("TOPRIGHT", -14, -34)
    if body.SetJustifyH then body:SetJustifyH("LEFT") end
    if body.SetWordWrap then body:SetWordWrap(true) end
    body:SetTextColor(0.95, 0.90, 0.78, 1)
    f._body = body

    local callout = CreateFrame("Frame", nil, contentBox, BACKDROP_TEMPLATE)
    callout:SetHeight(64)
    callout:SetPoint("BOTTOMLEFT", 10, 10)
    callout:SetPoint("BOTTOMRIGHT", -10, 10)
    leatherBox(callout, 0.96, 0.44, 0.76, 0.54)

    local cTitle = callout:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    cTitle:SetPoint("TOPLEFT", 10, -8)
    cTitle:SetTextColor(0.46, 0.94, 0.64, 1)
    f._calloutTitle = cTitle

    local cBody = callout:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cBody:SetPoint("TOPLEFT", 10, -24)
    cBody:SetPoint("TOPRIGHT", -10, -24)
    if cBody.SetJustifyH then cBody:SetJustifyH("LEFT") end
    if cBody.SetWordWrap then cBody:SetWordWrap(true) end
    cBody:SetTextColor(0.90, 0.86, 0.74, 1)
    f._calloutBody = cBody

    local backBtn = makeBtn(f, "< Back", 82, 24, function()
        UI.welcomePage = math.max(1, (UI.welcomePage or 1) - 1)
        refreshWelcomePage(f)
    end)
    backBtn:SetPoint("BOTTOMLEFT", 16, 14)
    f._backBtn = backBtn

    local nextBtn = makeBtn(f, "Next >", 96, 24, function()
        UI.welcomePage = math.min(#WELCOME_PAGES, (UI.welcomePage or 1) + 1)
        refreshWelcomePage(f)
    end)
    nextBtn:SetPoint("BOTTOMRIGHT", -16, 14)
    f._nextBtn = nextBtn

    local keepMiniBtn = makeBtn(f, "Keep Minimap Icon", 142, 24, function()
        if AS.db then AS.db.seenWelcome100 = true end
        UI:SetMinimapShown(true)
        f:Hide()
    end)
    keepMiniBtn:SetPoint("BOTTOMRIGHT", -16, 14)
    f._keepMiniBtn = keepMiniBtn

    local hideMiniBtn = makeBtn(f, "Hide Minimap Icon", 136, 24, function()
        if AS.db then AS.db.seenWelcome100 = true end
        UI:SetMinimapShown(false)
        AS:Print("Minimap icon hidden – re-enable anytime via Options -> AddOns -> Auctionator EzSync.")
        f:Hide()
    end)
    hideMiniBtn:SetPoint("RIGHT", keepMiniBtn, "LEFT", -8, 0)
    f._hideMiniBtn = hideMiniBtn

    self.welcomeFrame = f
    refreshWelcomePage(f)
    return f
end

function UI:ShowWelcome(force)
    if not force and AS.db and AS.db.seenWelcome100 then return end
    if not force and InCombatLockdown and InCombatLockdown() then
        self.welcomeWaitCombat = true
        return
    end
    self.welcomePage = 1
    local f = self:EnsureWelcomeModal()
    if not f then return end
    refreshWelcomePage(f)
    f:Show()
end

---------------------------------------------------------------------------
-- Scale & layout persistence
---------------------------------------------------------------------------
function UI:SetWindowScale(scale)
    scale = math.max(0.70, math.min(1.50, math.floor((tonumber(scale) or 1.0) * 100 + 0.5) / 100))
    if AS.db and AS.db.settings then
        AS.db.settings.uiScale = scale
    end
    if self.frame and self.frame.SetScale then
        self.frame:SetScale(scale)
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
    if tabKey ~= "map" and tabKey ~= "live" and tabKey ~= "kpi" and tabKey ~= "lookup" then
        tabKey = "map"
    end
    self.activeTab = tabKey
    local f = self.frame
    if not f then return end
    f._pageMap:SetShown(tabKey == "map")
    f._pageLive:SetShown(tabKey == "live")
    f._pageKpi:SetShown(tabKey == "kpi")
    if f._pageLookup then f._pageLookup:SetShown(tabKey == "lookup") end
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
    elseif tabKey == "lookup" then
        self:WarmLookupIndex()
        self:RefreshLookupView()
    end
    self:Refresh()
end

---------------------------------------------------------------------------
-- Market Lookup search, autocomplete dropdown, Shift-click & history
---------------------------------------------------------------------------
function UI:EnsureItemLinkHook()
    if self.linkHooked or not hooksecurefunc then return end
    if not rawget(_G, "ChatEdit_InsertLink") then return end
    self.linkHooked = true
    pcall(hooksecurefunc, "ChatEdit_InsertLink", function(link)
        if type(link) ~= "string" or AS.IsSecret(link) then return end
        local f = UI.frame
        local eb = f and f._lookupEdit
        if not (f and eb and f:IsShown() and UI.activeTab == "lookup") then return end
        if eb.HasFocus and not eb:HasFocus() then return end
        local itemName = link:match("|h%[(.-)%]|h") or link
        eb:SetText(itemName)
        UI:HideSuggestions()
        UI:RunLookupSearch(itemName)
    end)
end

function UI:SetSearchProgress(active, pct, label)
    self.lookupSearching = active and true or false
    local f = self.frame
    if not f then return end
    if f._searchProgBg and f._searchProgFill then
        if active then
            local frac = math.max(0.08, math.min(1.0, tonumber(pct) or 0.15))
            self.lookupProgFrac = frac
            f._searchProgBg:Show()
            f._searchProgFill:Show()
            local bw = (f._searchProgBg.GetWidth and f._searchProgBg:GetWidth()) or 400
            if bw <= 10 then bw = 400 end
            f._searchProgFill:SetWidth(math.max(12, math.floor(bw * frac)))
        else
            self.lookupProgFrac = 0
            self.lookupProgPhase = nil
            f._searchProgBg:Hide()
            f._searchProgFill:Hide()
        end
    end
    if label and f._lookupCountLbl then
        f._lookupCountLbl:SetText(label)
    end
end

function UI:WarmLookupIndex()
    if not (AS.Bridge and AS.Bridge.EnsureSearchIndexAsync) then return end
    if AS.Bridge.searchIndex and (time() - (AS.Bridge.searchIndexBuiltAt or 0)) < 120 then
        return
    end
    AS.Bridge:EnsureSearchIndexAsync(function(done, total)
        if UI.activeTab ~= "lookup" then return end
        local f = UI.frame
        if not (f and f:IsShown()) then return end
        if total and total <= 400 then return end
        local frac = (total and total > 0) and (done / total) or 0.2
        local pct = math.floor(math.max(1, math.min(99, frac * 100)))
        if UI.lookupSearching or (f._lookupEdit and f._lookupEdit.HasFocus and f._lookupEdit:HasFocus()) then
            UI:SetSearchProgress(true, frac, string.format("Indexing %d%%", pct))
        end
    end, function()
        if not UI.lookupSearching then
            UI:SetSearchProgress(false, 0, "")
        end
        local f = UI.frame
        if f and f:IsShown() and UI.activeTab == "lookup" then
            local eb = f._lookupEdit
            if eb and eb.GetText and #(eb:GetText():gsub("^%s+", ""):gsub("%s+$", "")) >= 2
                and (not eb.HasFocus or eb:HasFocus()) and not UI.lookupSearching then
                UI:UpdateSuggestions(eb:GetText())
            end
        end
    end)
end

function UI:HideSuggestions()
    self.suggestions = {}
    self.suggestIdx = 0
    local f = self.frame
    if f and f._suggestFrame then
        f._suggestFrame:Hide()
    end
end

function UI:HighlightSuggestion(idx)
    self.suggestIdx = idx or 0
    for i = 1, MAX_SUGGEST_ROWS do
        local row = self.suggestRows[i]
        if row and row._selBg then
            row._selBg:SetShown(i == self.suggestIdx)
        end
    end
end

function UI:UpdateSuggestions(rawQuery)
    local f = self.frame
    if not (f and f._suggestFrame and AS.Bridge and AS.Bridge.GetLookupSuggestions) then return end
    local q = tostring(rawQuery or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #q < 2 then
        self:HideSuggestions()
        return
    end
    if not AS.Bridge.searchIndex then
        self:WarmLookupIndex()
        self:HideSuggestions()
        return
    end
    local items = AS.Bridge:GetLookupSuggestions(q, MAX_SUGGEST_ROWS)
    self.suggestions = items or {}
    self.suggestIdx = 0
    if #self.suggestions == 0 then
        f._suggestFrame:Hide()
        return
    end
    local n = math.min(#self.suggestions, MAX_SUGGEST_ROWS)
    for i = 1, MAX_SUGGEST_ROWS do
        local row = self.suggestRows[i]
        local s = i <= n and self.suggestions[i] or nil
        if row then
            if s then
                row._item = s
                if row._icon then row._icon:SetTexture(s.icon or TEX_QUESTION_ICON) end
                local nameTxt = s.displayName or s.name or ("Item #" .. tostring(s.id))
                if s.quality and QUALITY_HEX[s.quality] then
                    nameTxt = "|cff" .. QUALITY_HEX[s.quality] .. nameTxt .. "|r"
                end
                row._name:SetText(nameTxt)
                row._price:SetText(fmtMoney(s.price))
                if row._selBg then row._selBg:Hide() end
                row:Show()
            else
                row._item = nil
                row:Hide()
            end
        end
    end
    f._suggestFrame:SetHeight(n * 22 + 8)
    f._suggestFrame:Show()
end

function UI:ApplySuggestion(s)
    if not s then return end
    local label = s.displayName or s.name or ""
    local f = self.frame
    if f and f._lookupEdit then
        f._lookupEdit:SetText(label)
        if f._lookupEdit.ClearFocus then f._lookupEdit:ClearFocus() end
    end
    self:HideSuggestions()
    if s.dbKey then
        self.selectedLookupKey = s.dbKey
    end
    self:RunLookupSearch(label)
end

function UI:SelectLookupItem(dbKey)
    if not (dbKey and AS.Bridge and AS.Bridge.GetItemHistorySummary) then return end
    self.selectedLookupKey = dbKey
    self.selectedHistory = AS.Bridge:GetItemHistorySummary(dbKey)
    self.histOffset = 0
    self:RefreshLookupView()
end

function UI:SetLookupQuery(queryText)
    local f = self:Create()
    local txt = tostring(queryText or "")
    if f and f._lookupEdit then
        f._lookupEdit:SetText(txt)
    end
    self:HideSuggestions()
    self:RunLookupSearch(txt)
end

function UI:RunLookupSearch(overrideQuery)
    if not (AS.Bridge and AS.Bridge.SearchDatabaseAsync) then return end
    local f = self.frame
    local q = overrideQuery
    if q == nil and f and f._lookupEdit and f._lookupEdit.GetText then
        q = f._lookupEdit:GetText()
    end
    q = tostring(q or "")
    local trimmed = q:gsub("^%s+", ""):gsub("%s+$", "")
    self.lookupQuery = q
    self.lookupDirty = false
    self.lookupSearchSeq = (self.lookupSearchSeq or 0) + 1
    local mySeq = self.lookupSearchSeq

    -- Empty query resets cleanly to the Idle / Empty state (no auto-populated rows).
    if trimmed == "" then
        self.lookupResults = {}
        self.lookupTotal = 0
        self.lookupOffset = 0
        self.selectedLookupKey = nil
        self.selectedHistory = nil
        self.histOffset = 0
        self:SetSearchProgress(false, 0, "")
        self:RefreshLookupView()
        return
    end

    self.lookupProgPhase = "search"
    self:SetSearchProgress(true, 0.12, "Searching...")

    AS.Bridge:SearchDatabaseAsync(q, 80, function(results, total)
        if mySeq ~= UI.lookupSearchSeq then return end
        UI.lookupResults = results or {}
        UI.lookupTotal = total or 0
        UI.lookupOffset = 0
        if #UI.lookupResults > 0 then
            local keepSel = false
            if UI.selectedLookupKey then
                for i = 1, #UI.lookupResults do
                    if UI.lookupResults[i].dbKey == UI.selectedLookupKey then
                        keepSel = true
                        break
                    end
                end
            end
            if not keepSel then
                UI.selectedLookupKey = UI.lookupResults[1].dbKey
            end
            if UI.selectedLookupKey and AS.Bridge and AS.Bridge.GetItemHistorySummary then
                UI.selectedHistory = AS.Bridge:GetItemHistorySummary(UI.selectedLookupKey)
                UI.histOffset = 0
            end
        else
            UI.selectedHistory = nil
        end
        UI:SetSearchProgress(false)
        UI:RefreshLookupView()
    end, function(done, total, phase)
        if mySeq ~= UI.lookupSearchSeq then return end
        local frac = (total and total > 0) and (done / total) or 0.25
        local pct = math.floor(math.max(1, math.min(99, frac * 100)))
        if phase == "index" then
            UI:SetSearchProgress(true, frac, string.format("Indexing %d%%", pct))
        else
            UI:SetSearchProgress(true, frac, string.format("Searching %d%%", pct))
        end
    end)
end

function UI:RefreshLookupView()
    local f = self.frame
    if not f or not f._pageLookup then return end

    local results = self.lookupResults or {}
    local visRows = self.visibleLookupRows or 8
    local maxOff = math.max(0, #results - visRows)
    if self.lookupOffset > maxOff then self.lookupOffset = maxOff end
    if self.lookupOffset < 0 then self.lookupOffset = 0 end

    local trimmed = (self.lookupQuery or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local isIdle = (trimmed == "")
    local showCols = (not isIdle and #results > 0)

    if f._lookupColHeaders then
        for i = 1, #f._lookupColHeaders do
            f._lookupColHeaders[i]:SetShown(showCols)
        end
    end

    if f._lookupCountLbl and not self.lookupSearching then
        if isIdle then
            f._lookupCountLbl:SetText("")
        elseif #results == 0 then
            f._lookupCountLbl:SetText("0 matches")
        elseif (self.lookupTotal or 0) > #results then
            f._lookupCountLbl:SetText(string.format("Top %d of %s", #results, AS.FmtCount(self.lookupTotal)))
        else
            f._lookupCountLbl:SetText(string.format("%d %s", #results, #results == 1 and "match" or "matches"))
        end
    end

    if f._lookupEmptyTitle and f._lookupEmptySub then
        if isIdle then
            f._lookupEmptyTitle:SetText("Search Your Synced Market Database")
            f._lookupEmptySub:SetText("Type an item name (2+ letters), choose a suggestion, or Shift-click an item from your bags or chat.")
            f._lookupEmptyTitle:Show()
            f._lookupEmptySub:Show()
        elseif self.lookupSearching and #results == 0 then
            f._lookupEmptyTitle:SetText("Searching Database...")
            f._lookupEmptySub:SetText("Scanning synced prices for \"" .. trimmed .. "\"...")
            f._lookupEmptyTitle:Show()
            f._lookupEmptySub:Show()
        elseif #results == 0 then
            f._lookupEmptyTitle:SetText("No items found matching \"" .. trimmed .. "\"")
            f._lookupEmptySub:SetText("Try a shorter keyword, check spelling, or run a Full Scan in Auctionator.")
            f._lookupEmptyTitle:Show()
            f._lookupEmptySub:Show()
        else
            f._lookupEmptyTitle:Hide()
            f._lookupEmptySub:Hide()
        end
    end

    for i = 1, MAX_LOOKUP_ROWS do
        local row = self.lookupRows[i]
        local entry = (not isIdle and i <= visRows) and results[self.lookupOffset + i] or nil
        if row then
            if entry then
                row._entry = entry
                local isSel = (entry.dbKey == self.selectedLookupKey)
                if row._selBg then row._selBg:SetShown(isSel) end
                if row._icon then
                    row._icon:SetTexture(entry.icon or TEX_QUESTION_ICON)
                end
                local nameTxt = entry.name or ("Item #" .. tostring(entry.id))
                if entry.quality and QUALITY_HEX[entry.quality] then
                    nameTxt = "|cff" .. QUALITY_HEX[entry.quality] .. nameTxt .. "|r"
                end
                if entry.variantTag then
                    nameTxt = nameTxt .. " |cff88aaff" .. entry.variantTag .. "|r"
                end
                row._item:SetText(nameTxt)
                row._price:SetText(fmtMoney(entry.price))
                row._avg7:SetText(entry.mean7 and fmtMoney(entry.mean7) or "|cff887c65–|r")
                -- Neutral cream/silver trend percentage (never colored green/red as deal/spike).
                row._vs7:SetText(fmtNeutralPct(entry.pctVs7d))
                local ageStr = (entry.scanTs and AS.FmtPreciseAge(entry.scanTs))
                    or (entry.ageDays and (entry.ageDays == 0 and "< 1d" or (tostring(entry.ageDays) .. "d ago")))
                    or "–"
                row._age:SetText(ageStr)
                row:Show()
            else
                row._entry = nil
                row:Hide()
            end
        end
    end

    -- Lower Pane: Historical Price Fluctuation Inspector
    local histInfo = self.selectedHistory
    if not histInfo then
        if f._histTitle then
            f._histTitle:SetText("PRICE FLUCTUATION HISTORY  |cff8c7e64(Select an item above to inspect daily highs & lows)|r")
        end
        if f._histMeta then f._histMeta:SetText("") end
        for i = 1, MAX_HIST_ROWS do
            if self.histRows[i] then self.histRows[i]:Hide() end
        end
        return
    end

    local titleName = histInfo.name or ("Item #" .. tostring(histInfo.id))
    if histInfo.quality and QUALITY_HEX[histInfo.quality] then
        titleName = "|cff" .. QUALITY_HEX[histInfo.quality] .. titleName .. "|r"
    end
    if histInfo.variantTag then
        titleName = titleName .. " |cff88aaff" .. histInfo.variantTag .. "|r"
    end
    if f._histTitle then
        f._histTitle:SetText("HISTORY:  " .. titleName)
    end
    if f._histMeta then
        local avg7Txt = histInfo.mean7 and fmtMoney(histInfo.mean7) or "–"
        local avg14Txt = histInfo.mean14 and fmtMoney(histInfo.mean14) or "–"
        f._histMeta:SetText(string.format("7d Avg: %s   ·   14d Avg: %s   ·   Span: %s – %s",
            avg7Txt, avg14Txt, fmtMoney(histInfo.allMin), fmtMoney(histInfo.allMax)))
    end

    local hist = histInfo.history or {}
    local visHist = self.visibleHistRows or 5
    local maxHOff = math.max(0, #hist - visHist)
    if self.histOffset > maxHOff then self.histOffset = maxHOff end
    if self.histOffset < 0 then self.histOffset = 0 end

    local minP = histInfo.allMin or 0
    local maxP = histInfo.allMax or minP
    local span = math.max(1, maxP - minP)

    for i = 1, MAX_HIST_ROWS do
        local hRow = self.histRows[i]
        local d = (i <= visHist) and hist[self.histOffset + i] or nil
        if hRow then
            if d then
                local lo = tonumber(d.minSeen) or tonumber(d.maxSeen) or 0
                local hi = tonumber(d.maxSeen) or lo
                if hi < lo then hi = lo end
                hRow._date:SetText(fmtCompactHistDate(d))
                hRow._low:SetText(fmtMoney(lo))
                hRow._high:SetText(hi > lo and ("– " .. fmtMoney(hi)) or "|cff8c7e64(steady)|r")
                hRow._qty:SetText(d.available and ("x" .. AS.FmtCount(d.available)) or "–")

                -- Neutral warm-brass horizontal range bar scaled within [allMin .. allMax]
                local trackW = (hRow._track.GetWidth and hRow._track:GetWidth()) or 140
                if trackW <= 10 then trackW = 140 end
                local startFrac = (maxP > minP) and math.max(0, math.min(1, (lo - minP) / span)) or 0.35
                local endFrac = (maxP > minP) and math.max(startFrac, math.min(1, (hi - minP) / span)) or 0.65
                local leftPx = math.floor(startFrac * (trackW - 6))
                local barW = math.max(6, math.floor((endFrac - startFrac) * trackW))
                if leftPx + barW > trackW then barW = math.max(4, trackW - leftPx) end
                hRow._bar:ClearAllPoints()
                hRow._bar:SetPoint("LEFT", hRow._track, "LEFT", leftPx, 0)
                hRow._bar:SetWidth(barW)
                hRow:Show()
            else
                hRow:Hide()
            end
        end
    end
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
    sub:SetPoint("BOTTOMRIGHT", -9, 6)
    if sub.SetJustifyH then sub:SetJustifyH("LEFT") end
    if sub.SetWordWrap then sub:SetWordWrap(false) end
    sub:SetTextColor(0.80, 0.73, 0.58, 0.95)
    sub:SetText("")

    card._value = value
    card._sub = sub
    return card
end

local function makeBottomTab(parent, label, onClick)
    local tab = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
    tab:SetSize(114, 26)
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

    if f._lookupPane and f._histPane then
        local availH = math.max(200, h - 166)
        local histH = math.max(122, math.min(220, math.floor(availH * 0.40)))
        local lookH = math.max(110, availH - histH - 8)
        f._lookupPane:SetHeight(lookH)
        f._histPane:SetHeight(histH)
        self.visibleLookupRows = math.max(4, math.min(MAX_LOOKUP_ROWS, math.floor((lookH - 34) / 20)))
        self.visibleHistRows = math.max(3, math.min(MAX_HIST_ROWS, math.floor((histH - 44) / 17)))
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

    -- Apply custom Dual-Orbit emblem portrait + title or standalone fallback chrome
    if frameTmpl == "PortraitFrameTemplate" then
        if f.SetTitle then f:SetTitle("Auctionator EzSync  v" .. AS.version) end
        if f.PortraitContainer and f.PortraitContainer.portrait and f.PortraitContainer.portrait.SetTexture then
            f.PortraitContainer.portrait:SetTexture(TEX_MINIMAP_ICON)
            applyCircleMask(f.PortraitContainer, f.PortraitContainer.portrait)
        elseif f.SetPortraitTextureRaw then
            pcall(f.SetPortraitTextureRaw, f, TEX_MINIMAP_ICON)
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

    -- Top toolbar: Priority Mode (Auto | Battle.net | Guild | Off) + Actions + Help (?) + Cogwheel Options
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

    -- Cogwheel Options button (opens Blizzard's native AddOns -> Auctionator EzSync menu directly)
    local optBtn = makeBtn(body, "", 24, 22, function()
        UI:OpenOptions()
    end)
    optBtn:SetPoint("TOPRIGHT", -14, 0)
    local gearTex = optBtn:CreateTexture(nil, "OVERLAY")
    gearTex:SetTexture(TEX_GEAR)
    gearTex:SetSize(14, 14)
    gearTex:SetPoint("CENTER", 0, 0)
    optBtn:SetScript("OnEnter", function(selfBtn)
        if GameTooltip and GameTooltip.SetOwner then
            GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Options", 1, 0.82, 0)
            GameTooltip:AddLine("Open Auctionator EzSync in Blizzard's AddOns settings.", 0.9, 0.85, 0.7)
            GameTooltip:Show()
        end
    end)
    optBtn:SetScript("OnLeave", function()
        if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
    end)
    f._optBtn = optBtn

    local helpBtn = makeBtn(body, "?", 22, 22, function()
        UI:ShowWelcome(true)
    end)
    helpBtn:SetPoint("RIGHT", optBtn, "LEFT", -3, 0)
    helpBtn:SetScript("OnEnter", function(selfBtn)
        if GameTooltip and GameTooltip.SetOwner then
            GameTooltip:SetOwner(selfBtn, "ANCHOR_RIGHT")
            GameTooltip:AddLine("In-Game Guide", 1, 0.82, 0)
            GameTooltip:AddLine("Open the quick 3-step Auctionator EzSync walkthrough.", 0.9, 0.85, 0.7)
            GameTooltip:Show()
        end
    end)
    helpBtn:SetScript("OnLeave", function()
        if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
    end)
    f._helpBtn = helpBtn

    local expBtn = makeBtn(body, "Export", 54, 22, function() UI:ShowExport() end)
    expBtn:SetPoint("RIGHT", helpBtn, "LEFT", -6, 0)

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

    -- Status ribbon (Realm + recreated AH Database Validity Pill + Connection status)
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
    if marketLbl.SetJustifyH then marketLbl:SetJustifyH("LEFT") end
    if marketLbl.SetWordWrap then marketLbl:SetWordWrap(false) end
    marketLbl:SetTextColor(0.95, 0.86, 0.64, 1)
    f._marketLbl = marketLbl

    local validityPill = makePillButton(ribbon, "AuctionatorEzSyncRibbonPill", function()
        UI:SelectTab("kpi")
    end)
    validityPill:SetPoint("LEFT", marketLbl, "RIGHT", 10, 0)
    validityPill:SetScript("OnEnter", function(selfPill)
        if selfPill.SetBackdropBorderColor then
            selfPill:SetBackdropBorderColor(1.0, 0.84, 0.36, 1.0)
        end
        showValidityTooltip(selfPill, "ANCHOR_BOTTOMLEFT", {
            { "Click to view full Price Stats & Database Health.", 0.62, 0.80, 1.0 },
        })
    end)
    validityPill:SetScript("OnLeave", function(selfPill)
        if selfPill.SetBackdropBorderColor then
            selfPill:SetBackdropBorderColor(0.68, 0.54, 0.26, 0.95)
        end
        if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
    end)
    f._validityPill = validityPill

    -- Content page region
    local pageTop = -56

    -- Page 1: Sync Globe
    local pageMap = CreateFrame("Frame", nil, body)
    pageMap:SetPoint("TOPLEFT", 0, pageTop)
    pageMap:SetPoint("BOTTOMRIGHT", 0, 0)
    f._pageMap = pageMap
    if AS.MapUI and AS.MapUI.Create then
        AS.MapUI:Create(pageMap)
    end

    -- Page 2: Live Activity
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

    -- Page 3: Price Stats (Database Validity KPIs + Latest Full Scan + Recent Syncs + Latest Received)
    local pageKpi = CreateFrame("Frame", nil, body)
    pageKpi:SetPoint("TOPLEFT", 0, pageTop)
    pageKpi:SetPoint("BOTTOMRIGHT", 0, 0)
    pageKpi:Hide()
    f._pageKpi = pageKpi

    local kHealth = makeCard(pageKpi, "DATABASE HEALTH")
    local kFresh = makeCard(pageKpi, "FRESH PRICES (2H)")
    local kRecv = makeCard(pageKpi, "PRICES RECEIVED")
    local kSent = makeCard(pageKpi, "PRICES SHARED")
    f._kpiHealth, f._kpiFresh, f._kpiRecv, f._kpiSent = kHealth, kFresh, kRecv, kSent
    f._kpiCards = { kHealth, kFresh, kRecv, kSent }

    local freshBarBg = kFresh:CreateTexture(nil, "ARTWORK")
    freshBarBg:SetPoint("BOTTOMLEFT", 9, 3)
    freshBarBg:SetPoint("BOTTOMRIGHT", -9, 3)
    freshBarBg:SetHeight(3)
    freshBarBg:SetColorTexture(0.10, 0.08, 0.06, 0.85)
    local freshBarFill = kFresh:CreateTexture(nil, "OVERLAY")
    freshBarFill:SetPoint("LEFT", freshBarBg, "LEFT", 0, 0)
    freshBarFill:SetHeight(3)
    freshBarFill:SetWidth(1)
    freshBarFill:SetColorTexture(0.36, 0.92, 0.56, 0.95)
    f._freshBarBg, f._freshBarFill = freshBarBg, freshBarFill
    kFresh._sub:SetPoint("BOTTOMLEFT", 9, 8)
    kFresh._sub:SetPoint("BOTTOMRIGHT", -9, 8)

    local scanCard = CreateFrame("Frame", nil, pageKpi, BACKDROP_TEMPLATE)
    scanCard:SetSize(248, 84)
    scanCard:SetPoint("TOPLEFT", 14, -64)
    if scanCard.SetClipsChildren then scanCard:SetClipsChildren(true) end
    leatherBox(scanCard, 0.90, 0.62, 0.49, 0.26)
    local scanTitle = scanCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    scanTitle:SetPoint("TOPLEFT", 10, -8)
    scanTitle:SetText("LATEST FULL SCAN")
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
    pHdr:SetText("LATEST RECEIVED PRICES  |cff8c7e64(Click any item for price history)|r")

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
        local row = CreateFrame("Button", nil, pricePane)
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
        row:SetScript("OnClick", function(selfRow)
            if selfRow._dbKey then
                local itemName = nil
                if AS.Bridge and AS.Bridge.ResolveItemInfo and selfRow._itemID then
                    local info = AS.Bridge:ResolveItemInfo(selfRow._itemID)
                    if info and info.name then itemName = info.name end
                end
                UI:SelectTab("lookup")
                if itemName then
                    UI.selectedLookupKey = selfRow._dbKey
                    UI:SetLookupQuery(itemName)
                else
                    UI:SelectLookupItem(selfRow._dbKey)
                end
            end
        end)

        row._item, row._price, row._qty, row._from, row._age = rItem, rPrice, rQty, rFrom, rAge
        row:Hide()
        self.priceRows[i] = row
    end

    -- Page 4: Market Lookup (Out-in-the-world Database Search + Daily Price Fluctuation History)
    local pageLookup = CreateFrame("Frame", nil, body)
    pageLookup:SetPoint("TOPLEFT", 0, pageTop)
    pageLookup:SetPoint("BOTTOMRIGHT", 0, 0)
    pageLookup:Hide()
    f._pageLookup = pageLookup

    local searchBar = CreateFrame("Frame", nil, pageLookup, BACKDROP_TEMPLATE)
    searchBar:SetHeight(28)
    searchBar:SetPoint("TOPLEFT", 14, -2)
    searchBar:SetPoint("TOPRIGHT", -14, -2)
    leatherBox(searchBar, 0.94, 0.68, 0.54, 0.30)

    local searchLbl = searchBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    searchLbl:SetPoint("LEFT", 10, 0)
    searchLbl:SetTextColor(0.92, 0.78, 0.42, 1)
    searchLbl:SetText("Search DB:")

    local clearBtn = makeBtn(searchBar, "Clear", 48, 20, function()
        UI:HideSuggestions()
        if f._lookupEdit then
            f._lookupEdit:SetText("")
            if f._lookupEdit.ClearFocus then f._lookupEdit:ClearFocus() end
        end
        UI:RunLookupSearch("")
    end)
    clearBtn:SetPoint("RIGHT", -6, 0)

    local goBtn = makeBtn(searchBar, "Search", 54, 20, function()
        UI:HideSuggestions()
        if f._lookupEdit and f._lookupEdit.ClearFocus then f._lookupEdit:ClearFocus() end
        UI:RunLookupSearch()
    end)
    goBtn:SetPoint("RIGHT", clearBtn, "LEFT", -4, 0)

    local countLbl = searchBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    countLbl:SetPoint("RIGHT", goBtn, "LEFT", -8, 0)
    countLbl:SetTextColor(0.90, 0.80, 0.56, 1)
    countLbl:SetText("")
    f._lookupCountLbl = countLbl

    local searchProgBg = searchBar:CreateTexture(nil, "ARTWORK")
    searchProgBg:SetPoint("BOTTOMLEFT", 4, 2)
    searchProgBg:SetPoint("BOTTOMRIGHT", -4, 2)
    searchProgBg:SetHeight(3)
    searchProgBg:SetColorTexture(0.10, 0.08, 0.06, 0.90)
    searchProgBg:Hide()
    local searchProgFill = searchBar:CreateTexture(nil, "OVERLAY")
    searchProgFill:SetPoint("LEFT", searchProgBg, "LEFT", 0, 0)
    searchProgFill:SetHeight(3)
    searchProgFill:SetWidth(20)
    searchProgFill:SetColorTexture(0.96, 0.78, 0.28, 1)
    searchProgFill:Hide()
    f._searchProgBg = searchProgBg
    f._searchProgFill = searchProgFill

    local lookupEdit = CreateFrame("EditBox", "AuctionatorEzSyncLookupEdit", searchBar)
    lookupEdit:SetPoint("LEFT", searchLbl, "RIGHT", 8, 0)
    lookupEdit:SetPoint("RIGHT", countLbl, "LEFT", -8, 0)
    lookupEdit:SetHeight(20)
    lookupEdit:SetAutoFocus(false)
    if lookupEdit.SetFontObject then lookupEdit:SetFontObject("ChatFontNormal") end

    local placeholder = searchBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    placeholder:SetPoint("LEFT", lookupEdit, "LEFT", 2, 0)
    placeholder:SetTextColor(0.62, 0.56, 0.44, 0.90)
    placeholder:SetText("Type item name or Shift-click an item...")

    local searchSeq = 0
    lookupEdit:SetScript("OnTextChanged", function(selfEb, userInput)
        local txt = selfEb:GetText() or ""
        placeholder:SetShown(txt == "")
        if not userInput then return end
        local trimmed = txt:gsub("^%s+", ""):gsub("%s+$", "")
        if #trimmed >= 2 then
            UI:UpdateSuggestions(txt)
        else
            UI:HideSuggestions()
        end
        searchSeq = searchSeq + 1
        local mySeq = searchSeq
        if trimmed == "" then
            UI:RunLookupSearch("")
            return
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(0.28, function()
                if mySeq == searchSeq then
                    UI:RunLookupSearch(selfEb:GetText() or "")
                end
            end)
        else
            UI:RunLookupSearch(txt)
        end
    end)
    lookupEdit:SetScript("OnKeyDown", function(_, key)
        if not (f._suggestFrame and f._suggestFrame:IsShown() and #UI.suggestions > 0) then return end
        if key == "DOWN" then
            local nextIdx = (UI.suggestIdx or 0) + 1
            if nextIdx > #UI.suggestions then nextIdx = 1 end
            UI:HighlightSuggestion(nextIdx)
        elseif key == "UP" then
            local prevIdx = (UI.suggestIdx or 1) - 1
            if prevIdx < 1 then prevIdx = #UI.suggestions end
            UI:HighlightSuggestion(prevIdx)
        end
    end)
    lookupEdit:SetScript("OnTabPressed", function()
        if f._suggestFrame and f._suggestFrame:IsShown() and #UI.suggestions > 0 then
            local nextIdx = (UI.suggestIdx or 0) + 1
            if nextIdx > #UI.suggestions then nextIdx = 1 end
            UI:HighlightSuggestion(nextIdx)
        end
    end)
    lookupEdit:SetScript("OnEnterPressed", function(selfEb)
        if f._suggestFrame and f._suggestFrame:IsShown() and UI.suggestIdx > 0 and UI.suggestions[UI.suggestIdx] then
            searchSeq = searchSeq + 1
            UI:ApplySuggestion(UI.suggestions[UI.suggestIdx])
            return
        end
        UI:HideSuggestions()
        if selfEb.ClearFocus then selfEb:ClearFocus() end
        searchSeq = searchSeq + 1
        UI:RunLookupSearch(selfEb:GetText() or "")
    end)
    lookupEdit:SetScript("OnEscapePressed", function(selfEb)
        if f._suggestFrame and f._suggestFrame:IsShown() then
            UI:HideSuggestions()
            return
        end
        if selfEb.ClearFocus then selfEb:ClearFocus() end
    end)
    lookupEdit:SetScript("OnEditFocusGained", function(selfEb)
        UI:WarmLookupIndex()
        local txt = selfEb:GetText() or ""
        if #(txt:gsub("^%s+", ""):gsub("%s+$", "")) >= 2 then
            UI:UpdateSuggestions(txt)
        end
    end)
    lookupEdit:SetScript("OnEditFocusLost", function()
        if C_Timer and C_Timer.After then
            C_Timer.After(0.15, function()
                UI:HideSuggestions()
            end)
        else
            UI:HideSuggestions()
        end
    end)
    f._lookupEdit = lookupEdit
    self:EnsureItemLinkHook()

    -- Floating autocomplete / text-suggestion dropdown below searchBar
    local suggestFrame = CreateFrame("Frame", "AuctionatorEzSyncLookupSuggest", pageLookup, BACKDROP_TEMPLATE)
    suggestFrame:SetPoint("TOPLEFT", searchBar, "BOTTOMLEFT", 0, -2)
    suggestFrame:SetPoint("TOPRIGHT", searchBar, "BOTTOMRIGHT", 0, -2)
    suggestFrame:SetHeight(MAX_SUGGEST_ROWS * 22 + 8)
    suggestFrame:SetFrameStrata("DIALOG")
    if suggestFrame.SetFrameLevel then suggestFrame:SetFrameLevel(40) end
    leatherBox(suggestFrame, 0.98, 0.80, 0.64, 0.34)
    suggestFrame:Hide()
    f._suggestFrame = suggestFrame

    for i = 1, MAX_SUGGEST_ROWS do
        local sRow = CreateFrame("Button", nil, suggestFrame)
        sRow:SetPoint("TOPLEFT", 5, -4 - (i - 1) * 22)
        sRow:SetPoint("TOPRIGHT", -5, -4 - (i - 1) * 22)
        sRow:SetHeight(21)
        sRow:EnableMouse(true)

        local sSel = sRow:CreateTexture(nil, "BACKGROUND")
        sSel:SetAllPoints(sRow)
        sSel:SetColorTexture(0.95, 0.78, 0.30, 0.22)
        sSel:Hide()

        local sHl = sRow:CreateTexture(nil, "HIGHLIGHT")
        sHl:SetAllPoints(sRow)
        sHl:SetColorTexture(1.0, 0.90, 0.60, 0.14)

        local sIcon = sRow:CreateTexture(nil, "ARTWORK")
        sIcon:SetSize(16, 16)
        sIcon:SetPoint("LEFT", 4, 0)
        sIcon:SetTexture(TEX_QUESTION_ICON)

        local sPrice = sRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        sPrice:SetPoint("RIGHT", -6, 0)

        local sName = sRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        sName:SetPoint("LEFT", sIcon, "RIGHT", 6, 0)
        sName:SetPoint("RIGHT", sPrice, "LEFT", -8, 0)
        if sName.SetJustifyH then sName:SetJustifyH("LEFT") end
        if sName.SetWordWrap then sName:SetWordWrap(false) end
        sName:SetTextColor(1.0, 0.94, 0.80, 1)

        sRow:SetScript("OnClick", function(selfRow)
            if selfRow._item then
                searchSeq = searchSeq + 1
                UI:ApplySuggestion(selfRow._item)
            end
        end)

        sRow._selBg, sRow._icon, sRow._name, sRow._price = sSel, sIcon, sName, sPrice
        sRow:Hide()
        self.suggestRows[i] = sRow
    end

    local lookupPane = CreateFrame("Frame", nil, pageLookup, BACKDROP_TEMPLATE)
    lookupPane:SetPoint("TOPLEFT", 14, -36)
    lookupPane:SetPoint("TOPRIGHT", -14, -36)
    lookupPane:SetHeight(185)
    if lookupPane.SetClipsChildren then lookupPane:SetClipsChildren(true) end
    if lookupPane.EnableMouseWheel then lookupPane:EnableMouseWheel(true) end
    lookupPane:SetScript("OnMouseWheel", function(_, delta)
        UI.lookupOffset = (UI.lookupOffset or 0) - (delta or 0) * 3
        UI:RefreshLookupView()
    end)
    leatherBox(lookupPane, 0.90, 0.62, 0.49, 0.26)
    f._lookupPane = lookupPane

    local lkColItem = lookupPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lkColItem:SetPoint("TOPLEFT", 10, -8)
    lkColItem:SetTextColor(0.76, 0.66, 0.46, 1)
    lkColItem:SetText("ITEM  |cff8c7e64(scroll wheel · click for history)|r")

    local lkColPrice = lookupPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lkColPrice:SetPoint("TOPRIGHT", -218, -8)
    lkColPrice:SetTextColor(0.76, 0.66, 0.46, 1)
    lkColPrice:SetText("LATEST")

    local lkColAvg = lookupPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lkColAvg:SetPoint("TOPRIGHT", -120, -8)
    lkColAvg:SetTextColor(0.76, 0.66, 0.46, 1)
    lkColAvg:SetText("7D AVG")

    local lkColTrend = lookupPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lkColTrend:SetPoint("TOPRIGHT", -66, -8)
    lkColTrend:SetTextColor(0.76, 0.66, 0.46, 1)
    lkColTrend:SetText("VS 7D")

    local lkColAge = lookupPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lkColAge:SetPoint("TOPRIGHT", -10, -8)
    lkColAge:SetTextColor(0.76, 0.66, 0.46, 1)
    lkColAge:SetText("AGE")
    f._lookupColHeaders = { lkColItem, lkColPrice, lkColAvg, lkColTrend, lkColAge }

    local lkEmptyTitle = lookupPane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    lkEmptyTitle:SetPoint("CENTER", lookupPane, "CENTER", 0, 10)
    lkEmptyTitle:SetTextColor(0.95, 0.84, 0.50, 1)
    lkEmptyTitle:SetText("Search Your Synced Market Database")
    local lkEmptySub = lookupPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lkEmptySub:SetPoint("TOP", lkEmptyTitle, "BOTTOM", 0, -6)
    lkEmptySub:SetPoint("LEFT", lookupPane, "LEFT", 28, 0)
    lkEmptySub:SetPoint("RIGHT", lookupPane, "RIGHT", -28, 0)
    if lkEmptySub.SetJustifyH then lkEmptySub:SetJustifyH("CENTER") end
    if lkEmptySub.SetWordWrap then lkEmptySub:SetWordWrap(true) end
    lkEmptySub:SetTextColor(0.80, 0.74, 0.60, 0.92)
    lkEmptySub:SetText("Type an item name (2+ letters), choose a suggestion, or Shift-click an item from your bags or chat.")
    f._lookupEmptyTitle = lkEmptyTitle
    f._lookupEmptySub = lkEmptySub

    for i = 1, MAX_LOOKUP_ROWS do
        local row = CreateFrame("Button", nil, lookupPane)
        row:SetPoint("TOPLEFT", 8, -26 - (i - 1) * 20)
        row:SetPoint("TOPRIGHT", -8, -26 - (i - 1) * 20)
        row:SetHeight(19)
        row:EnableMouse(true)

        local selBg = row:CreateTexture(nil, "BACKGROUND")
        selBg:SetAllPoints(row)
        selBg:SetColorTexture(0.95, 0.78, 0.30, 0.16)
        selBg:Hide()

        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(row)
        hl:SetColorTexture(1.0, 0.90, 0.60, 0.08)

        local icon = row:CreateTexture(nil, "ARTWORK")
        icon:SetSize(16, 16)
        icon:SetPoint("LEFT", 2, 0)
        icon:SetTexture(TEX_QUESTION_ICON)

        local rPrice = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rPrice:SetPoint("RIGHT", -210, 0)

        local rItem = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rItem:SetPoint("LEFT", icon, "RIGHT", 6, 0)
        rItem:SetPoint("RIGHT", rPrice, "LEFT", -8, 0)
        if rItem.SetJustifyH then rItem:SetJustifyH("LEFT") end
        if rItem.SetWordWrap then rItem:SetWordWrap(false) end
        rItem:SetTextColor(1.0, 0.94, 0.80, 1)

        local rAvg7 = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rAvg7:SetPoint("RIGHT", -112, 0)

        local rVs7 = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rVs7:SetPoint("RIGHT", -58, 0)
        rVs7:SetTextColor(0.90, 0.86, 0.76, 1)

        local rAge = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rAge:SetPoint("RIGHT", -2, 0)
        rAge:SetTextColor(0.76, 0.70, 0.56, 1)

        row:SetScript("OnEnter", function(selfRow)
            local e = selfRow._entry
            if e and GameTooltip and GameTooltip.SetOwner then
                GameTooltip:SetOwner(selfRow, "ANCHOR_RIGHT")
                if e.link and GameTooltip.SetHyperlink then
                    pcall(GameTooltip.SetHyperlink, GameTooltip, e.link)
                elseif e.id and GameTooltip.SetItemByID then
                    pcall(GameTooltip.SetItemByID, GameTooltip, e.id)
                end
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function()
            if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
        end)
        row:SetScript("OnClick", function(selfRow)
            local e = selfRow._entry
            if e and e.dbKey then
                if IsShiftKeyDown and IsShiftKeyDown() and e.link and ChatEdit_InsertLink then
                    pcall(ChatEdit_InsertLink, e.link)
                else
                    UI:SelectLookupItem(e.dbKey)
                end
            end
        end)

        row._selBg, row._icon, row._item, row._price, row._avg7, row._vs7, row._age =
            selBg, icon, rItem, rPrice, rAvg7, rVs7, rAge
        row:Hide()
        self.lookupRows[i] = row
    end

    local histPane = CreateFrame("Frame", nil, pageLookup, BACKDROP_TEMPLATE)
    histPane:SetPoint("TOPLEFT", lookupPane, "BOTTOMLEFT", 0, -8)
    histPane:SetPoint("BOTTOMRIGHT", -14, 12)
    if histPane.SetClipsChildren then histPane:SetClipsChildren(true) end
    if histPane.EnableMouseWheel then histPane:EnableMouseWheel(true) end
    histPane:SetScript("OnMouseWheel", function(_, delta)
        UI.histOffset = (UI.histOffset or 0) - (delta or 0) * 2
        UI:RefreshLookupView()
    end)
    leatherBox(histPane, 0.92, 0.64, 0.50, 0.28)
    f._histPane = histPane

    local histTitle = histPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    histTitle:SetPoint("TOPLEFT", 10, -8)
    histTitle:SetTextColor(0.95, 0.82, 0.44, 1)
    histTitle:SetText("PRICE FLUCTUATION HISTORY")
    f._histTitle = histTitle

    local histMeta = histPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    histMeta:SetPoint("TOPRIGHT", -10, -8)
    histMeta:SetTextColor(0.86, 0.80, 0.66, 1)
    f._histMeta = histMeta

    local hColDate = histPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hColDate:SetPoint("TOPLEFT", 10, -24)
    hColDate:SetTextColor(0.74, 0.64, 0.44, 1)
    hColDate:SetText("DATE")

    local hColSpan = histPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hColSpan:SetPoint("TOPLEFT", 86, -24)
    hColSpan:SetTextColor(0.74, 0.64, 0.44, 1)
    hColSpan:SetText("DAILY RANGE")

    local hColLow = histPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hColLow:SetPoint("TOPRIGHT", -166, -24)
    hColLow:SetTextColor(0.74, 0.64, 0.44, 1)
    hColLow:SetText("LOW")

    local hColHigh = histPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hColHigh:SetPoint("TOPRIGHT", -64, -24)
    hColHigh:SetTextColor(0.74, 0.64, 0.44, 1)
    hColHigh:SetText("HIGH")

    local hColQty = histPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hColQty:SetPoint("TOPRIGHT", -10, -24)
    hColQty:SetTextColor(0.74, 0.64, 0.44, 1)
    hColQty:SetText("SEEN")

    for i = 1, MAX_HIST_ROWS do
        local hRow = CreateFrame("Frame", nil, histPane)
        hRow:SetPoint("TOPLEFT", 8, -40 - (i - 1) * 17)
        hRow:SetPoint("TOPRIGHT", -8, -40 - (i - 1) * 17)
        hRow:SetHeight(16)

        local dTxt = hRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        dTxt:SetPoint("LEFT", 2, 0)
        dTxt:SetWidth(72)
        if dTxt.SetJustifyH then dTxt:SetJustifyH("LEFT") end
        if dTxt.SetWordWrap then dTxt:SetWordWrap(false) end
        dTxt:SetTextColor(0.92, 0.86, 0.72, 1)

        local track = CreateFrame("Frame", nil, hRow)
        track:SetHeight(7)
        track:SetPoint("LEFT", 78, 0)
        track:SetPoint("RIGHT", -252, 0)
        local trackBg = track:CreateTexture(nil, "BACKGROUND")
        trackBg:SetAllPoints(track)
        trackBg:SetColorTexture(0.10, 0.08, 0.06, 0.85)
        local bar = track:CreateTexture(nil, "ARTWORK")
        bar:SetHeight(7)
        bar:SetPoint("LEFT", track, "LEFT", 0, 0)
        bar:SetWidth(12)
        bar:SetColorTexture(0.88, 0.70, 0.30, 0.90)

        local lowTxt = hRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lowTxt:SetPoint("RIGHT", -158, 0)
        lowTxt:SetWidth(86)
        if lowTxt.SetJustifyH then lowTxt:SetJustifyH("RIGHT") end
        if lowTxt.SetWordWrap then lowTxt:SetWordWrap(false) end

        local highTxt = hRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        highTxt:SetPoint("RIGHT", -56, 0)
        highTxt:SetWidth(94)
        if highTxt.SetJustifyH then highTxt:SetJustifyH("RIGHT") end
        if highTxt.SetWordWrap then highTxt:SetWordWrap(false) end

        local qtyTxt = hRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        qtyTxt:SetPoint("RIGHT", -2, 0)
        qtyTxt:SetWidth(48)
        if qtyTxt.SetJustifyH then qtyTxt:SetJustifyH("RIGHT") end
        if qtyTxt.SetWordWrap then qtyTxt:SetWordWrap(false) end
        qtyTxt:SetTextColor(0.80, 0.74, 0.60, 1)

        hRow._date, hRow._track, hRow._bar, hRow._low, hRow._high, hRow._qty =
            dTxt, track, bar, lowTxt, highTxt, qtyTxt
        hRow:Hide()
        self.histRows[i] = hRow
    end

    -- 4 classic bottom tabs anchored below the main frame
    local tabMap = makeBottomTab(f, "Sync Globe", function() UI:SelectTab("map") end)
    tabMap:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 16, 4)
    local tabLive = makeBottomTab(f, "Live Activity", function() UI:SelectTab("live") end)
    tabLive:SetPoint("LEFT", tabMap, "RIGHT", 4, 0)
    local tabKpi = makeBottomTab(f, "Price Stats", function() UI:SelectTab("kpi") end)
    tabKpi:SetPoint("LEFT", tabLive, "RIGHT", 4, 0)
    local tabLookup = makeBottomTab(f, "Market Lookup", function() UI:SelectTab("lookup") end)
    tabLookup:SetPoint("LEFT", tabKpi, "RIGHT", 4, 0)
    f._tabBtns = { map = tabMap, live = tabLive, kpi = tabKpi, lookup = tabLookup }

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

    f._marketLbl:SetText(string.format("Realm: |cffffd100%s|r", tostring(AS.marketKey or "?")))
    if f._validityPill then
        updatePillVisual(f._validityPill)
    end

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

    if self.activeTab == "lookup" then
        self:RefreshLookupView()
        return
    end

    local peers = t and t:GetOnlinePeers() or {}
    local stats = t and t.stats or {}
    local applied = b and b.appliedTotal or 0
    local myCount = b and b:GetDBItemCount() or 0

    if self.activeTab == "live" then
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
                local sp = AS.MapUI and AS.MapUI.sessionPeers and AS.MapUI.sessionPeers[p.name]
                if sp and sp.r then
                    row._dot:SetColorTexture(sp.r, sp.g, sp.b, 1)
                elseif p.via == "bnet" then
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

    -- Price Stats (kpi tab): Database Validity KPIs + Full Scan + Recent Syncs + Latest Received
    local m = AS:Metrics() or {}
    local lifeSent = m.totalItemsSent or 0
    local lifeRecv = m.totalItemsRecv or 0
    local lifeScans = m.localFullScans or 0
    local lastTs = AS:LastSyncAt()

    local _, hr, hg, hb, _, healthTitle, healthSub, baseTs, baseOwn, baseItems = AS:DatabaseValidityInfo()
    f._kpiHealth._value:SetTextColor(hr, hg, hb, 1)
    f._kpiHealth._value:SetText(healthTitle)
    f._kpiHealth._sub:SetText(healthSub)

    local freshTotal = 0
    if b and b.CountRecentPrices then
        freshTotal = b:CountRecentPrices(7200)
    end
    f._kpiFresh._value:SetText(AS.FmtCount(freshTotal) .. " items")
    if myCount > 0 then
        local pctFresh = math.max(0, math.min(1, freshTotal / math.max(myCount, freshTotal)))
        f._kpiFresh._sub:SetText(string.format("of %s in DB (%d%%)", AS.FmtCount(myCount), math.floor(pctFresh * 100 + 0.5)))
        local fw = (f._freshBarBg and f._freshBarBg.GetWidth and f._freshBarBg:GetWidth()) or 100
        if fw <= 1 then fw = 100 end
        if f._freshBarFill then
            f._freshBarFill:SetWidth(math.max(1, fw * pctFresh))
        end
    else
        f._kpiFresh._sub:SetText("0 items in DB")
        if f._freshBarFill then f._freshBarFill:SetWidth(1) end
    end

    f._kpiRecv._value:SetText(AS.FmtCount(applied))
    f._kpiRecv._sub:SetText("Lifetime: " .. AS.FmtCount(lifeRecv))
    f._kpiSent._value:SetText(AS.FmtCount(stats.itemsSent or 0))
    f._kpiSent._sub:SetText(string.format("Scans: %d · Total: %s", lifeScans, AS.FmtCount(lifeSent)))

    local ls = m.lastScan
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
            row._dbKey = entry.dbKey or (AS.Codec and AS.Codec.FormatDBKey(entry.id, entry.keyKind or 0, entry.keyExtra))
            row._item:SetText(resolveItemLabel(entry))
            row._price:SetText(fmtMoney(entry.price))
            row._qty:SetText("x" .. tostring(entry.qty or 1))
            row._from:SetText(tostring(entry.sender or "?"))
            row._age:SetText(AS.ClockText(entry.ts))
            row:Show()
        else
            row._itemID = nil
            row._dbKey = nil
            row:Hide()
        end
    end
end

function UI:Show()
    local f = self:Create()
    if not f then return end
    f:Show()
    self:Reflow()
    if self.activeTab == "lookup" and self.lookupDirty then
        self:RunLookupSearch()
    end
    self:Refresh()
end

function UI:Toggle()
    local f = self:Create()
    if not f then return end
    if f:IsShown() then
        f:Hide()
    else
        self:Show()
    end
end

---------------------------------------------------------------------------
-- Compact Auction House freshness badge (tracks full DB scan, not single syncs)
---------------------------------------------------------------------------
function UI:UpdateAHBadge()
    local b = self.ahBadge
    if not b then return end
    if AS.db and AS.db.settings and AS.db.settings.showAHBadge == false then
        b:Hide()
        return
    end
    if not b:IsShown() then return end
    updatePillVisual(b)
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
    if AS.db and AS.db.settings and AS.db.settings.showAHBadge == false then
        if self.ahBadge then self.ahBadge:Hide() end
        return nil
    end
    local ahFrame = rawget(_G, "AuctionHouseFrame")
    if not ahFrame then return nil end

    local btn = self.ahBadge
    if not btn then
        btn = makePillButton(ahFrame, "AuctionatorEzSyncAHBadge", function()
            UI:Toggle()
        end)
        btn:SetScript("OnEnter", function(selfBtn)
            if selfBtn.SetBackdropBorderColor then
                selfBtn:SetBackdropBorderColor(1.0, 0.84, 0.36, 1.0)
            end
            showValidityTooltip(selfBtn, "ANCHOR_BOTTOMLEFT", {
                { "Click to open Auctionator EzSync.", 0.62, 0.80, 1.0 },
            })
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

AS:RegisterCallback("DB_READY", function()
    UI:RegisterSettingsPanel()
end)

AS:On("PLAYER_LOGIN", function()
    UI:RegisterSettingsPanel()
    UI:CreateMinimapButton()
end)

AS:On("PLAYER_ENTERING_WORLD", function()
    UI:UpdateMinimapButton()
    if AS.db and not AS.db.seenWelcome100 and not UI.welcomeScheduled then
        UI.welcomeScheduled = true
        if C_Timer and C_Timer.After then
            C_Timer.After(2.5, function()
                UI:ShowWelcome(false)
            end)
        else
            UI:ShowWelcome(false)
        end
    end
end)

AS:On("PLAYER_REGEN_ENABLED", function()
    if UI.welcomeWaitCombat then
        UI.welcomeWaitCombat = false
        UI:ShowWelcome(false)
    end
end)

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
    if self.minimapBtn then
        self:UpdateMinimapButton()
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
