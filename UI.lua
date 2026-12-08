local _, addon = ...

local BAR_WIDTH = 200
local BAR_HEIGHT = 15
local BAR_GAP = 0
local UPDATE_INTERVAL = 0.05
local MANA_POWER_TYPE = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0

local PRD_BAR_ATLAS = "UI-HUD-CoolDownManager-Bar"
local PRD_BG_ATLAS = "UI-HUD-CoolDownManager-Bar-BG"
local FALLBACK_BAR_TEXTURE = "Interface\\TargetingFrame\\UI-StatusBar"

local COLORS = {
    background = { 0.05, 0.05, 0.07, 0.85 },
    health = { 0.0, 0.80, 0.0, 1.0 },
    mana = { 0.102, 0.251, 1.0, 1.0 },
    label = { 1.0, 1.0, 1.0 },
    rate = { 0.90, 0.95, 1.0 },
}

local function applyOutlinedFont(fs, size)
    local fontPath = fs:GetFont()
    if fontPath then
        fs:SetFont(fontPath, size, "OUTLINE")
    end
    fs:SetShadowOffset(0, 0)
    fs:SetShadowColor(0, 0, 0, 0)
end

local UI = {}

local container
local healthBar
local manaBar
local barWidth = BAR_WIDTH
local barHeight = BAR_HEIGHT
local barGap = BAR_GAP
local displayOpts = {
    showName = true,
    showPercent = true,
    showTime = true,
    showRate = true,
}
local updateElapsed = 0
local testMode = false
local testState = nil

local function formatSeconds(seconds)
    if type(seconds) ~= "number" or seconds ~= seconds then
        return "..."
    end
    if seconds <= 0.05 then
        return "0s"
    end
    if seconds < 10 then
        return string.format("%.1f secs", seconds)
    end
    return string.format("%d secs", math.ceil(seconds))
end

local function formatRate(percentPerSecond)
    if type(percentPerSecond) ~= "number" or percentPerSecond ~= percentPerSecond or percentPerSecond <= 0 then
        return ""
    end
    return string.format("+%.1f%%/s", percentPerSecond)
end

local function hasAtlas(atlasName)
    return C_Texture and type(C_Texture.GetAtlasInfo) == "function"
        and C_Texture.GetAtlasInfo(atlasName) ~= nil
end

local function createResourceBar(parent, name, color)
    local bar = CreateFrame("StatusBar", name, parent)
    bar:SetSize(barWidth, barHeight)
    bar:SetStatusBarTexture(FALLBACK_BAR_TEXTURE)

    if hasAtlas(PRD_BAR_ATLAS) then
        local tex = bar:GetStatusBarTexture()
        if tex and tex.SetAtlas then
            tex:SetAtlas(PRD_BAR_ATLAS)
        end
    end
    bar:SetStatusBarColor(color[1], color[2], color[3], color[4])
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)

    local bg = bar:CreateTexture(nil, "BACKGROUND")
    if hasAtlas(PRD_BG_ATLAS) then
        bg:SetAtlas(PRD_BG_ATLAS)
        bg:SetPoint("TOPLEFT", bar, "TOPLEFT", -2, 3)
        bg:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 6, -7)
    else
        bg:SetAllPoints(bar)
        bg:SetColorTexture(COLORS.background[1], COLORS.background[2], COLORS.background[3], COLORS.background[4])
    end
    bar.background = bg

    local leftText = bar:CreateFontString(nil, "OVERLAY", "TextStatusBarText")
    leftText:SetPoint("LEFT", bar, "LEFT", 5, 0)
    leftText:SetJustifyH("LEFT")
    leftText:SetTextColor(COLORS.label[1], COLORS.label[2], COLORS.label[3])
    applyOutlinedFont(leftText, 10)
    bar.leftText = leftText

    local centerText = bar:CreateFontString(nil, "OVERLAY", "TextStatusBarText")
    centerText:SetPoint("CENTER", bar, "CENTER", 0, 0)
    centerText:SetJustifyH("CENTER")
    applyOutlinedFont(centerText, 10)
    bar.centerText = centerText

    local rightText = bar:CreateFontString(nil, "OVERLAY", "TextStatusBarText")
    rightText:SetPoint("RIGHT", bar, "RIGHT", -5, 0)
    rightText:SetJustifyH("RIGHT")
    rightText:SetTextColor(COLORS.rate[1], COLORS.rate[2], COLORS.rate[3])
    applyOutlinedFont(rightText, 10)
    bar.rightText = rightText

    bar.bar = bar
    bar:Hide()
    return bar
end

local hideAtFullCurve = nil

local function getHideAtFullCurve()
    if hideAtFullCurve ~= nil then
        return hideAtFullCurve or nil
    end
    if not C_CurveUtil or type(C_CurveUtil.CreateCurve) ~= "function" then
        hideAtFullCurve = false
        return nil
    end
    local ok, curve = pcall(function()
        local c = C_CurveUtil.CreateCurve()
        if Enum and Enum.LuaCurveType and Enum.LuaCurveType.Linear and c.SetType then
            c:SetType(Enum.LuaCurveType.Linear)
        end
        c:AddPoint(0.0, 1.0)
        c:AddPoint(0.999, 1.0)
        c:AddPoint(1.0, 0.0)
        return c
    end)
    hideAtFullCurve = (ok and curve) or false
    return hideAtFullCurve or nil
end

local function getSecretPercent(isMana, curve)
    if isMana then
        if type(UnitPowerPercent) == "function" then
            local ok, val = pcall(UnitPowerPercent, "player", MANA_POWER_TYPE, false, curve)
            if ok then
                return val
            end
        end
    else
        if type(UnitHealthPercent) == "function" then
            local ok, val = pcall(UnitHealthPercent, "player", false, curve)
            if ok then
                return val
            end
        end
    end
    return nil
end

local function getEtaCurve(holder, fullRegenSeconds)
    if not fullRegenSeconds or fullRegenSeconds <= 0 then
        return nil
    end
    if not C_CurveUtil or type(C_CurveUtil.CreateCurve) ~= "function" then
        return nil
    end
    if holder._etaCurve and holder._etaCurveSeconds == fullRegenSeconds then
        return holder._etaCurve
    end
    local ok, curve = pcall(function()
        local c = C_CurveUtil.CreateCurve()
        if Enum and Enum.LuaCurveType and Enum.LuaCurveType.Linear and c.SetType then
            c:SetType(Enum.LuaCurveType.Linear)
        end
        c:AddPoint(0.0, fullRegenSeconds)
        c:AddPoint(1.0, 0.0)
        return c
    end)
    if ok and curve then
        holder._etaCurve = curve
        holder._etaCurveSeconds = fullRegenSeconds
        return curve
    end
    return nil
end

local function renderSecretBar(holder, label, metrics)
    local bar = holder.bar
    pcall(bar.SetMinMaxValues, bar, 0, metrics.rawMax)
    pcall(bar.SetValue, bar, metrics.rawCurrent)

    local scale100 = CurveConstants and CurveConstants.ScaleTo100
    local pct = (displayOpts.showPercent and scale100) and getSecretPercent(metrics.isMana, scale100) or nil
    if displayOpts.showName and pct ~= nil then
        bar.leftText:SetFormattedText("%s %.0f%%", label, pct)
    elseif displayOpts.showName then
        bar.leftText:SetText(label)
    elseif pct ~= nil then
        bar.leftText:SetFormattedText("%.0f%%", pct)
    else
        bar.leftText:SetText("")
    end

    if displayOpts.showTime then
        local etaCurve = getEtaCurve(holder, metrics.fullRegenSeconds)
        local secretEta = etaCurve and getSecretPercent(metrics.isMana, etaCurve) or nil
        if secretEta ~= nil then
            bar.centerText:SetFormattedText("(%.1f secs)", secretEta)
        elseif metrics.buffRemaining then
            bar.centerText:SetText("(" .. formatSeconds(metrics.buffRemaining) .. ")")
        else
            bar.centerText:SetText("")
        end
    else
        bar.centerText:SetText("")
    end

    if displayOpts.showRate then
        if metrics.percentPerSecond then
            bar.rightText:SetText(formatRate(metrics.percentPerSecond))
        elseif metrics.rate and metrics.rate > 0 then
            bar.rightText:SetText(string.format("+%d/s", math.floor(metrics.rate + 0.5)))
        else
            bar.rightText:SetText("")
        end
    else
        bar.rightText:SetText("")
    end

    local alphaCurve = getHideAtFullCurve()
    local secretAlpha = alphaCurve and getSecretPercent(metrics.isMana, alphaCurve) or nil
    if secretAlpha ~= nil then
        pcall(holder.SetAlpha, holder, secretAlpha)
    else
        holder:SetAlpha(1)
    end

    holder:Show()
    return true
end

local function renderBar(holder, label, metrics)
    if not metrics or not metrics.show then
        holder:SetAlpha(1)
        holder:Hide()
        return false
    end

    if metrics.secret then
        return renderSecretBar(holder, label, metrics)
    end

    holder:SetAlpha(1)
    local bar = holder.bar
    bar:SetMinMaxValues(0, 1)
    local progress = math.min(1, math.max(0, metrics.progress or 0))
    bar:SetValue(progress)

    local pct = math.floor(progress * 100 + 0.5)
    if displayOpts.showName and displayOpts.showPercent then
        bar.leftText:SetText(string.format("%s %d%%", label, pct))
    elseif displayOpts.showName then
        bar.leftText:SetText(label)
    elseif displayOpts.showPercent then
        bar.leftText:SetText(string.format("%d%%", pct))
    else
        bar.leftText:SetText("")
    end

    if displayOpts.showTime then
        bar.centerText:SetText("(" .. formatSeconds(metrics.secondsToFull) .. ")")
    else
        bar.centerText:SetText("")
    end

    if displayOpts.showRate then
        bar.rightText:SetText(formatRate(metrics.percentPerSecond))
    else
        bar.rightText:SetText("")
    end

    holder:Show()
    return true
end

local function layoutBars(showHealth, showMana)
    healthBar:ClearAllPoints()
    manaBar:ClearAllPoints()

    if showHealth and showMana then
        healthBar:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
        manaBar:SetPoint("TOPLEFT", healthBar, "BOTTOMLEFT", 0, -barGap)
    elseif showHealth then
        healthBar:SetPoint("CENTER", container, "CENTER", 0, 0)
    elseif showMana then
        manaBar:SetPoint("CENTER", container, "CENTER", 0, 0)
    end
end

local function renderEditModePreview()
    local showHealth = renderBar(healthBar, "Health", {
        show = true,
        progress = 0.64,
        secondsToFull = 8.0,
        percentPerSecond = 4.5,
    })
    local showMana = renderBar(manaBar, "Mana", {
        show = true,
        progress = 0.42,
        secondsToFull = 11.2,
        percentPerSecond = 5.2,
    })
    layoutBars(showHealth, showMana)
    container:Show()
end

local function renderTestPreview(now)
    if not testState then
        testState = {
            startTime = now,
            healthStart = 0.45,
            healthRate = 0.055, -- 5.5%/s -> ~10s to full
            manaStart = 0.30,
            manaRate = 0.048, -- 4.8%/s -> ~14.6s to full
        }
    end

    local elapsed = math.max(0, now - testState.startTime)
    local hProg = testState.healthStart + (elapsed * testState.healthRate)
    local mProg = testState.manaStart + (elapsed * testState.manaRate)

    if hProg >= 1 and mProg >= 1 then
        testState.startTime = now
        hProg = testState.healthStart
        mProg = testState.manaStart
    end

    local healthMetrics = {
        show = hProg < 1,
        progress = math.min(0.999, hProg),
        secondsToFull = math.max(0, (1 - hProg) / testState.healthRate),
        percentPerSecond = testState.healthRate * 100,
    }
    local manaMetrics = {
        show = mProg < 1,
        progress = math.min(0.999, mProg),
        secondsToFull = math.max(0, (1 - mProg) / testState.manaRate),
        percentPerSecond = testState.manaRate * 100,
    }

    local showHealth = renderBar(healthBar, "Health", healthMetrics)
    local showMana = renderBar(manaBar, "Mana", manaMetrics)
    layoutBars(showHealth, showMana)
    container:SetShown(showHealth or showMana)
end

local function setUpdating(active)
    if not container then
        return
    end
    if active then
        if not container:GetScript("OnUpdate") then
            updateElapsed = 0
            container:SetScript("OnUpdate", function(_, elapsed)
                updateElapsed = updateElapsed + elapsed
                if updateElapsed < UPDATE_INTERVAL then
                    return
                end
                updateElapsed = 0
                UI:Refresh()
            end)
        end
    else
        container:SetScript("OnUpdate", nil)
    end
end

function UI:SetBarSize(width, height, padding)
    barWidth = width or BAR_WIDTH
    barHeight = height or BAR_HEIGHT
    if padding ~= nil then
        barGap = padding
    end
    if container then
        container:SetSize(barWidth, (barHeight * 2) + barGap)
    end
    if healthBar then
        healthBar:SetSize(barWidth, barHeight)
    end
    if manaBar then
        manaBar:SetSize(barWidth, barHeight)
    end
    if container and healthBar and manaBar then
        layoutBars(healthBar:IsShown(), manaBar:IsShown())
    end
end

function UI:SetDisplayOptions(opts)
    if type(opts) ~= "table" then
        return
    end
    displayOpts.showName = opts.showName ~= false
    displayOpts.showPercent = opts.showPercent ~= false
    displayOpts.showTime = opts.showTime ~= false
    displayOpts.showRate = opts.showRate ~= false
    self:Refresh()
end

function UI:Initialize()
    if container then
        return
    end

    container = CreateFrame("Frame", "FullBellyFrame", UIParent)
    container:SetSize(barWidth, (barHeight * 2) + barGap)
    container:SetFrameStrata("MEDIUM")
    container:EnableMouse(false)
    container:Hide()

    healthBar = createResourceBar(container, "FullBellyHealthBar", COLORS.health)
    manaBar = createResourceBar(container, "FullBellyManaBar", COLORS.mana)

    addon.EditMode:Initialize(container, {
        onEnter = function()
            testMode = false
            testState = nil
            setUpdating(false)
            renderEditModePreview()
        end,
        onExit = function()
            UI:Refresh()
        end,
        onResize = function(width, height, padding)
            UI:SetBarSize(width, height, padding)
        end,
        onSettings = function(opts)
            UI:SetDisplayOptions(opts)
        end,
    })
end

function UI:Refresh()
    if not container then
        return
    end

    if addon.EditMode:IsEditing() then
        setUpdating(false)
        renderEditModePreview()
        return
    end

    if (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player")) then
        healthBar:Hide()
        manaBar:Hide()
        container:Hide()
        setUpdating(false)
        return
    end

    local now = GetTime()
    if testMode then
        renderTestPreview(now)
        setUpdating(true)
        return
    end

    local health, mana = addon.Tracker:GetSnapshot(now)
    local showHealth = renderBar(healthBar, "Health", health)
    local showMana = renderBar(manaBar, "Mana", mana)
    local anyVisible = showHealth or showMana

    layoutBars(showHealth, showMana)
    container:SetShown(anyVisible)
    setUpdating(anyVisible)
end

function UI:ToggleTest()
    if addon.EditMode:IsEditing() then
        return false, "Exit Edit Mode before toggling test preview."
    end
    testMode = not testMode
    testState = nil
    self:Refresh()
    return true, testMode
end

addon.UI = UI
