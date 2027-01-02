-- AuctionatorEzSync: native Blizzard Options, LibDBIcon minimap button, and 3-step welcome modal.
local _, AS = ...
local UI = AS.UI

local BACKDROP_TEMPLATE = UI.BACKDROP_TEMPLATE
local TEX_DIALOG_BG = UI.TEX_DIALOG_BG
local TEX_DIALOG_BORDER = UI.TEX_DIALOG_BORDER
local TEX_MINIMAP_ICON = UI.TEX_MINIMAP_ICON
local TEX_MASK = UI.TEX_MASK
local leatherBox = UI.LeatherBox
local applyCircleMask = UI.ApplyCircleMask
local makeBtn = UI.MakeBtn
local showValidityTooltip = UI.ShowValidityTooltip

---------------------------------------------------------------------------
-- Shared Sync Mode Setter (keeps Blizzard Options dropdown in sync)
---------------------------------------------------------------------------
function UI:SetSyncMode(newMode)
    if newMode == "realm" then newMode = "auto" end
    if newMode ~= "auto" and newMode ~= "bnet" and newMode ~= "guild" and newMode ~= "off" then
        return
    end
    if not (AS.db and AS.db.settings) then return end
    if self.modeSetting and self.modeSetting.SetValue then
        local cur = self.modeSetting.GetValue and self.modeSetting:GetValue() or AS.db.settings.mode
        if cur ~= newMode then
            local ok = pcall(self.modeSetting.SetValue, self.modeSetting, newMode)
            if ok and AS.db.settings.mode == newMode then
                return
            end
        end
    end
    AS.db.settings.mode = newMode
    AS:Fire("SETTINGS_CHANGED")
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
        "Display the draggable Auctionator EzSync icon on the edge of your Minimap for quick status checks and Options.",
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
        self.modeSetting = modeSetting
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
-- Draggable Minimap Button (standard LibDBIcon-1.0 + LibDataBroker-1.1)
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

    if not self.ldbIcon then return end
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
    if not (ldb and ldbIcon and ldb.NewDataObject and ldbIcon.Register) then
        return nil
    end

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
            .. "•  Price Stats: View database health, fresh 2-hour coverage, your latest full scan, and recently received prices.",
        calloutTitle = "Always Automatic",
        calloutBody = "Once installed, sync happens quietly in the background over Battle.net, a hidden realm channel, or guild chat while you play.",
    },
    {
        step = "Step 3 of 3  ·  Minimap Button",
        heading = "Quick Access on Your Minimap",
        body = "We added a draggable Dual-Orbit Minimap button so you can check database freshness or open EzSync without typing slash commands:\n\n"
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
    if AS.db then AS.db.seenWelcome100 = true end
    f:Show()
end
