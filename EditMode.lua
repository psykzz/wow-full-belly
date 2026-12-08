local _, addon = ...

local DEFAULT_POSITION = {
    point = "CENTER",
    relativePoint = "CENTER",
    x = 0,
    y = -160,
}

local DEFAULT_WIDTH = 200
local MIN_WIDTH = 120
local MAX_WIDTH = 400
local WIDTH_STEP = 2

local DEFAULT_HEIGHT = 15
local MIN_HEIGHT = 12
local MAX_HEIGHT = 36
local HEIGHT_STEP = 1

local DEFAULT_PADDING = 0
local MIN_PADDING = 0
local MAX_PADDING = 20
local PADDING_STEP = 1

local DEFAULT_DISPLAY = {
    showName = true,
    showPercent = true,
    showTime = true,
    showRate = true,
}

local ANCHORS = {
    TOPLEFT = true,
    TOP = true,
    TOPRIGHT = true,
    LEFT = true,
    CENTER = true,
    RIGHT = true,
    BOTTOMLEFT = true,
    BOTTOM = true,
    BOTTOMRIGHT = true,
}

local EditMode = {}

local anchor
local selection
local editSettings
local eventFrame

local editModeAvailable = false
local editing = false
local editDirty = false
local dragStarted = false
local syncingNativeChanges = false
local pendingPresetSave = nil
local refreshingControls = false

local currentWidth = DEFAULT_WIDTH
local currentHeight = DEFAULT_HEIGHT
local currentPadding = DEFAULT_PADDING
local currentDisplay = {
    showName = DEFAULT_DISPLAY.showName,
    showPercent = DEFAULT_DISPLAY.showPercent,
    showTime = DEFAULT_DISPLAY.showTime,
    showRate = DEFAULT_DISPLAY.showRate,
}

local activeLayoutKey = nil
local activeLayoutScope = nil
local activeLayoutStore = nil

local onEnterCallback = nil
local onExitCallback = nil
local onResizeCallback = nil
local onSettingsCallback = nil

local function isFinite(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isCombat()
    return InCombatLockdown and InCombatLockdown() or false
end

local function dimensions()
    local width = UIParent and UIParent.GetWidth and UIParent:GetWidth()
    local height = UIParent and UIParent.GetHeight and UIParent:GetHeight()
    if not isFinite(width) or not isFinite(height) or width <= 0 or height <= 0 then
        return nil
    end
    return width, height
end

local function describeLayout(layout)
    if type(layout) ~= "table" then
        return nil
    end
    if Enum and Enum.EditModeLayoutType and layout.layoutType == Enum.EditModeLayoutType.Preset then
        if not isFinite(layout.layoutIndex) then
            return nil
        end
        return {
            key = "Preset:" .. layout.layoutIndex,
            name = layout.layoutName or ("Preset " .. layout.layoutIndex),
            scope = "account",
        }
    end
    if type(layout.layoutName) ~= "string" or layout.layoutName == "" or layout.layoutType == nil then
        return nil
    end

    local typeName
    if Enum and type(Enum.EditModeLayoutType) == "table" then
        for name, value in pairs(Enum.EditModeLayoutType) do
            if value == layout.layoutType then
                typeName = name
                break
            end
        end
    end
    if not typeName then
        return nil
    end

    local scope = "account"
    local characterType = Enum.EditModeLayoutType.Character
    if characterType ~= nil and layout.layoutType == characterType then
        scope = "character"
    end
    return {
        key = typeName .. ":" .. layout.layoutName,
        name = layout.layoutName,
        scope = scope,
    }
end

local function currentLayout()
    if not C_EditMode or type(C_EditMode.GetLayouts) ~= "function"
        or not Enum or type(Enum.EditModeLayoutType) ~= "table" then
        return nil
    end
    local ok, info = pcall(C_EditMode.GetLayouts)
    if not ok or type(info) ~= "table" or type(info.layouts) ~= "table" then
        return nil
    end
    local activeIndex = info.activeLayout
    if not isFinite(activeIndex) or activeIndex < 1 or activeIndex ~= math.floor(activeIndex) then
        return nil
    end

    local layout
    if EditModeManagerFrame and type(EditModeManagerFrame.IsInitialized) == "function"
        and type(EditModeManagerFrame.GetActiveLayoutInfo) == "function" then
        local checked, ready = pcall(EditModeManagerFrame.IsInitialized, EditModeManagerFrame)
        if checked and ready then
            local resolved, active = pcall(EditModeManagerFrame.GetActiveLayoutInfo, EditModeManagerFrame)
            if resolved and type(active) == "table" then
                layout = active
            end
        end
    end
    if not layout then
        local presets = EditModePresetLayoutManager and EditModePresetLayoutManager.presetLayoutInfo
        if type(presets) ~= "table" then
            return nil
        end
        layout = activeIndex <= #presets and presets[activeIndex] or info.layouts[activeIndex - #presets]
    end
    return describeLayout(layout)
end

local function storeFor(scope)
    if scope == "character" then
        FullBellyCharacterDB = type(FullBellyCharacterDB) == "table" and FullBellyCharacterDB or { version = 1 }
        FullBellyCharacterDB.layouts = type(FullBellyCharacterDB.layouts) == "table" and FullBellyCharacterDB.layouts or {}
        return FullBellyCharacterDB.layouts
    end
    FullBellyDB = type(FullBellyDB) == "table" and FullBellyDB or { version = 1 }
    FullBellyDB.layouts = type(FullBellyDB.layouts) == "table" and FullBellyDB.layouts or {}
    return FullBellyDB.layouts
end

local function validPoint(entry)
    return type(entry) == "table"
        and ANCHORS[entry.point]
        and ANCHORS[entry.relativePoint]
        and isFinite(entry.x)
        and isFinite(entry.y)
end

local function applyAnchor(point, relativePoint, x, y)
    if not anchor or not ANCHORS[point] or not ANCHORS[relativePoint]
        or not isFinite(x) or not isFinite(y) then
        return false
    end
    anchor:ClearAllPoints()
    anchor:SetPoint(point, UIParent, relativePoint, x, y)
    return true
end

local function clampAnchor()
    if not anchor or not anchor.GetPoint then
        return
    end
    local point, _, relativePoint, x, y = anchor:GetPoint(1)
    if not ANCHORS[point] or not ANCHORS[relativePoint] or not isFinite(x) or not isFinite(y) then
        return
    end
    local screenWidth, screenHeight = dimensions()
    local frameWidth = anchor.GetWidth and anchor:GetWidth()
    local frameHeight = anchor.GetHeight and anchor:GetHeight()
    if not screenWidth or not isFinite(frameWidth) or not isFinite(frameHeight) then
        return
    end

    local centerX, centerY
    if anchor.GetCenter then
        centerX, centerY = anchor:GetCenter()
    end
    if isFinite(centerX) and isFinite(centerY) then
        centerX = math.max(frameWidth / 2, math.min(screenWidth - frameWidth / 2, centerX))
        centerY = math.max(frameHeight / 2, math.min(screenHeight - frameHeight / 2, centerY))
        anchor:ClearAllPoints()
        anchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX, centerY)
    end
end

local function clampDimension(value, minVal, maxVal, fallback)
    if not isFinite(value) then
        return fallback
    end
    return math.max(minVal, math.min(maxVal, math.floor(value + 0.5)))
end

local function applySize(width, height, padding)
    currentWidth = clampDimension(width, MIN_WIDTH, MAX_WIDTH, DEFAULT_WIDTH)
    currentHeight = clampDimension(height, MIN_HEIGHT, MAX_HEIGHT, DEFAULT_HEIGHT)
    currentPadding = clampDimension(padding, MIN_PADDING, MAX_PADDING, DEFAULT_PADDING)
    if onResizeCallback then
        onResizeCallback(currentWidth, currentHeight, currentPadding)
    end
end

local function boolOrDefault(value, fallback)
    if type(value) == "boolean" then
        return value
    end
    return fallback
end

local function applyDisplay(entry)
    currentDisplay.showName = boolOrDefault(entry and entry.showName, DEFAULT_DISPLAY.showName)
    currentDisplay.showPercent = boolOrDefault(entry and entry.showPercent, DEFAULT_DISPLAY.showPercent)
    currentDisplay.showTime = boolOrDefault(entry and entry.showTime, DEFAULT_DISPLAY.showTime)
    currentDisplay.showRate = boolOrDefault(entry and entry.showRate, DEFAULT_DISPLAY.showRate)
    if onSettingsCallback then
        onSettingsCallback(currentDisplay)
    end
end

local function pointData()
    if not anchor or not anchor.GetPoint then
        return nil
    end
    local point, _, relativePoint, x, y = anchor:GetPoint(1)
    if not ANCHORS[point] or not ANCHORS[relativePoint] or not isFinite(x) or not isFinite(y) then
        return nil
    end
    return {
        point = point,
        relativePoint = relativePoint,
        x = x,
        y = y,
        width = currentWidth,
        height = currentHeight,
        padding = currentPadding,
        showName = currentDisplay.showName,
        showPercent = currentDisplay.showPercent,
        showTime = currentDisplay.showTime,
        showRate = currentDisplay.showRate,
    }
end

local function applyDefaultPosition()
    applyAnchor(DEFAULT_POSITION.point, DEFAULT_POSITION.relativePoint, DEFAULT_POSITION.x, DEFAULT_POSITION.y)
end

local function loadLayoutPosition()
    local layout = currentLayout()
    if not layout then
        activeLayoutKey, activeLayoutScope, activeLayoutStore = nil, nil, nil
        local fallback = type(FullBellyDB) == "table" and FullBellyDB.position or nil
        applySize(fallback and fallback.width, fallback and fallback.height, fallback and fallback.padding)
        applyDisplay(fallback)
        if validPoint(fallback) then
            applyAnchor(fallback.point, fallback.relativePoint, fallback.x, fallback.y)
        else
            applyDefaultPosition()
        end
        clampAnchor()
        return false
    end

    activeLayoutKey = layout.key
    activeLayoutScope = layout.scope
    activeLayoutStore = storeFor(layout.scope)
    local entry = activeLayoutStore[activeLayoutKey]
    applySize(entry and entry.width, entry and entry.height, entry and entry.padding)
    applyDisplay(entry)
    if validPoint(entry) then
        applyAnchor(entry.point, entry.relativePoint, entry.x, entry.y)
    else
        applyDefaultPosition()
    end
    clampAnchor()
    return true
end

local function updateSettingsDialog()
    if not editSettings then
        return
    end
    if editSettings.Title and editSettings.Title.SetText then
        editSettings.Title:SetText("Full Belly")
    end
    refreshingControls = true
    if editSettings.WidthSlider and editSettings.WidthSlider.SetValue then
        editSettings.WidthSlider:SetValue(currentWidth)
    end
    if editSettings.HeightSlider and editSettings.HeightSlider.SetValue then
        editSettings.HeightSlider:SetValue(currentHeight)
    end
    if editSettings.PaddingSlider and editSettings.PaddingSlider.SetValue then
        editSettings.PaddingSlider:SetValue(currentPadding)
    end
    if editSettings.Checkboxes then
        for key, checkbox in pairs(editSettings.Checkboxes) do
            if checkbox.SetChecked then
                checkbox:SetChecked(currentDisplay[key] == true)
            end
        end
    end
    refreshingControls = false
    if editSettings.Buttons and editSettings.Buttons.RevertChangesButton then
        editSettings.Buttons.RevertChangesButton:SetEnabled(editDirty)
    end
end

local function syncNativeChanges()
    updateSettingsDialog()
    if not editing or not editDirty or syncingNativeChanges then
        return
    end
    syncingNativeChanges = true
    if EditModeManagerFrame and type(EditModeManagerFrame.SetHasActiveChanges) == "function" then
        EditModeManagerFrame:SetHasActiveChanges(true)
    end
    syncingNativeChanges = false
end

local function refreshNativeChanges()
    updateSettingsDialog()
    if EditModeManagerFrame and type(EditModeManagerFrame.CheckForSystemActiveChanges) == "function" then
        EditModeManagerFrame:CheckForSystemActiveChanges()
    end
end

local function stopDragging()
    if not dragStarted then
        return
    end
    dragStarted = false
    if anchor and anchor.StopMovingOrSizing then
        anchor:StopMovingOrSizing()
    end
    clampAnchor()
    if editing then
        editDirty = true
        syncNativeChanges()
    end
end

local function clearSelection()
    if anchor then
        anchor.isSelected = false
    end
    if editSettings then
        editSettings:Hide()
    end
    if selection and editing then
        if selection.ShowHighlighted then
            selection:ShowHighlighted()
        else
            selection:Show()
        end
    end
end

local function createSliderRow(parent, labelText, minVal, maxVal, step, getValue, onChanged)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(32)

    local label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    label:SetPoint("LEFT", row, "LEFT", 0, 0)
    label:SetWidth(74)
    label:SetJustifyH("LEFT")
    label:SetText(labelText)
    row.Label = label

    local slider = CreateFrame("Frame", nil, row, "MinimalSliderWithSteppersTemplate")
    slider:SetPoint("LEFT", label, "RIGHT", 6, 0)
    slider:SetPoint("RIGHT", row, "RIGHT", -38, 0)
    slider:SetHeight(24)
    if slider.MinText then
        slider.MinText:Hide()
    end
    if slider.MaxText then
        slider.MaxText:Hide()
    end

    local formatters = {}
    if MinimalSliderWithSteppersMixin and MinimalSliderWithSteppersMixin.Label
        and type(CreateMinimalSliderFormatter) == "function" then
        formatters[MinimalSliderWithSteppersMixin.Label.Right] = CreateMinimalSliderFormatter(
            MinimalSliderWithSteppersMixin.Label.Right,
            function(value)
                return tostring(math.floor(value + 0.5)) .. "px"
            end
        )
    end

    local steps = math.floor((maxVal - minVal) / step + 0.5)
    slider:Init(getValue(), minVal, maxVal, steps, formatters)

    if EventUtil and type(EventUtil.CreateCallbackHandleContainer) == "function"
        and MinimalSliderWithSteppersMixin and MinimalSliderWithSteppersMixin.Event then
        row.cbrHandles = EventUtil.CreateCallbackHandleContainer()
        row.cbrHandles:RegisterCallback(slider, MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
            if refreshingControls or not editing or isCombat() then
                return
            end
            local snapped = math.floor(value / step + 0.5) * step
            onChanged(snapped)
        end, row)
    end

    row.Slider = slider
    return row
end

local function createCheckbox(parent, labelText, key)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    local text = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    text:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    text:SetText(labelText)
    cb.Label = text
    cb:SetChecked(currentDisplay[key] == true)
    cb:SetScript("OnClick", function(self)
        if refreshingControls or not editing or isCombat() then
            return
        end
        currentDisplay[key] = self:GetChecked() and true or false
        if onSettingsCallback then
            onSettingsCallback(currentDisplay)
        end
        editDirty = true
        syncNativeChanges()
    end)
    return cb
end

local function createEditSettings()
    if editSettings then
        return
    end
    local ok, dialog = pcall(function()
        local frame = CreateFrame("Frame", "FullBellyEditModeDialog", UIParent)
        frame:SetFrameStrata("DIALOG")
        frame:SetSize(320, 278)
        frame:EnableMouse(true)
        frame:SetMovable(true)
        frame:SetClampedToScreen(true)
        frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", function(self)
            if editing and not isCombat() then
                self:StartMoving()
            end
        end)
        frame:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
        end)

        local border = CreateFrame("Frame", nil, frame, "DialogBorderTranslucentTemplate")
        border:SetAllPoints(frame)

        local title = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
        title:SetPoint("TOP", frame, "TOP", 0, -14)
        title:SetText("Full Belly")
        frame.Title = title

        local closeBtn = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
        closeBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, -4)
        closeBtn:SetScript("OnClick", function()
            frame:Hide()
        end)

        local widthRow = createSliderRow(frame, "Bar Width", MIN_WIDTH, MAX_WIDTH, WIDTH_STEP,
            function() return currentWidth end,
            function(value)
                if value == currentWidth then
                    return
                end
                applySize(value, currentHeight, currentPadding)
                clampAnchor()
                editDirty = true
                syncNativeChanges()
            end)
        widthRow:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -40)
        widthRow:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -18, -40)
        frame.WidthSlider = widthRow.Slider

        local heightRow = createSliderRow(frame, "Bar Height", MIN_HEIGHT, MAX_HEIGHT, HEIGHT_STEP,
            function() return currentHeight end,
            function(value)
                if value == currentHeight then
                    return
                end
                applySize(currentWidth, value, currentPadding)
                clampAnchor()
                editDirty = true
                syncNativeChanges()
            end)
        heightRow:SetPoint("TOPLEFT", widthRow, "BOTTOMLEFT", 0, -2)
        heightRow:SetPoint("TOPRIGHT", widthRow, "BOTTOMRIGHT", 0, -2)
        frame.HeightSlider = heightRow.Slider

        local paddingRow = createSliderRow(frame, "Bar Padding", MIN_PADDING, MAX_PADDING, PADDING_STEP,
            function() return currentPadding end,
            function(value)
                if value == currentPadding then
                    return
                end
                applySize(currentWidth, currentHeight, value)
                clampAnchor()
                editDirty = true
                syncNativeChanges()
            end)
        paddingRow:SetPoint("TOPLEFT", heightRow, "BOTTOMLEFT", 0, -2)
        paddingRow:SetPoint("TOPRIGHT", heightRow, "BOTTOMRIGHT", 0, -2)
        frame.PaddingSlider = paddingRow.Slider

        local toggles = CreateFrame("Frame", nil, frame)
        toggles:SetPoint("TOPLEFT", paddingRow, "BOTTOMLEFT", 0, -6)
        toggles:SetPoint("TOPRIGHT", paddingRow, "BOTTOMRIGHT", 0, -6)
        toggles:SetHeight(52)

        local cbName = createCheckbox(toggles, "Show Name", "showName")
        cbName:SetPoint("TOPLEFT", toggles, "TOPLEFT", 0, 0)

        local cbPercent = createCheckbox(toggles, "Show Percent", "showPercent")
        cbPercent:SetPoint("TOPLEFT", toggles, "TOP", 4, 0)

        local cbTime = createCheckbox(toggles, "Time Until Full", "showTime")
        cbTime:SetPoint("TOPLEFT", cbName, "BOTTOMLEFT", 0, -2)

        local cbRate = createCheckbox(toggles, "Rate Per Second", "showRate")
        cbRate:SetPoint("TOPLEFT", cbPercent, "BOTTOMLEFT", 0, -2)

        frame.Checkboxes = {
            showName = cbName,
            showPercent = cbPercent,
            showTime = cbTime,
            showRate = cbRate,
        }

        local buttons = CreateFrame("Frame", nil, frame)
        buttons:SetPoint("TOPLEFT", toggles, "BOTTOMLEFT", 0, -8)
        buttons:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -18, 14)
        frame.Buttons = buttons

        local revertBtn = CreateFrame("Button", nil, buttons, "EditModeSystemSettingsDialogButtonTemplate")
        revertBtn:SetPoint("TOPLEFT", buttons, "TOPLEFT", 0, 0)
        revertBtn:SetPoint("TOPRIGHT", buttons, "TOPRIGHT", 0, 0)
        revertBtn:SetHeight(28)
        revertBtn:SetText(HUD_EDIT_MODE_REVERT_CHANGES or "Revert Changes")
        revertBtn:SetOnClickHandler(function()
            if editing and not isCombat() then
                stopDragging()
                editDirty = false
                loadLayoutPosition()
                refreshNativeChanges()
            end
        end)
        buttons.RevertChangesButton = revertBtn

        local resetBtn = CreateFrame("Button", nil, buttons, "EditModeSystemSettingsDialogButtonTemplate")
        resetBtn:SetPoint("TOPLEFT", revertBtn, "BOTTOMLEFT", 0, -6)
        resetBtn:SetPoint("TOPRIGHT", revertBtn, "BOTTOMRIGHT", 0, -6)
        resetBtn:SetHeight(28)
        resetBtn:SetText(HUD_EDIT_MODE_RESET_POSITION or "Reset To Default Position")
        resetBtn:SetOnClickHandler(function()
            if not editing or isCombat() then
                return
            end
            stopDragging()
            applySize(DEFAULT_WIDTH, DEFAULT_HEIGHT, DEFAULT_PADDING)
            applyDisplay(DEFAULT_DISPLAY)
            applyDefaultPosition()
            clampAnchor()
            editDirty = true
            syncNativeChanges()
        end)
        buttons.ResetPositionButton = resetBtn

        frame:SetScript("OnHide", function()
            if anchor then
                anchor.isSelected = false
            end
            if selection and editing then
                if selection.ShowHighlighted then
                    selection:ShowHighlighted()
                else
                    selection:Show()
                end
            end
        end)

        frame:Hide()
        return frame
    end)

    if ok and dialog then
        editSettings = dialog
        updateSettingsDialog()
    end
end

local function positionChangedLayout()
    local layout = currentLayout()
    if not layout or layout.key ~= activeLayoutKey or layout.scope ~= activeLayoutScope then
        stopDragging()
        editDirty = false
        loadLayoutPosition()
        if editSettings then
            editSettings:Hide()
        end
        refreshNativeChanges()
    end
end

local function onNativeSave()
    if not editing then
        return
    end
    stopDragging()
    if pendingPresetSave then
        pendingPresetSave.saved = true
        return
    end
    if not editDirty then
        return
    end
    local layout = currentLayout()
    if not layout then
        return
    end
    clampAnchor()
    local point = pointData()
    if not point then
        return
    end
    storeFor(layout.scope)[layout.key] = point
    editDirty = false
    loadLayoutPosition()
    refreshNativeChanges()
end

local function onNativeDiscard()
    if not editing then
        return
    end
    stopDragging()
    editDirty = false
    loadLayoutPosition()
    updateSettingsDialog()
    refreshNativeChanges()
end

local function onEditModeEnter()
    if editing then
        return
    end
    editing = true
    editDirty = false
    positionChangedLayout()
    updateSettingsDialog()
    if selection then
        anchor.isSelected = false
        selection:Show()
        if selection.ShowHighlighted then
            selection:ShowHighlighted()
        end
    end
    if onEnterCallback then
        onEnterCallback()
    end
end

local function onEditModeExit()
    if not editing then
        return
    end
    stopDragging()
    editing = false
    if anchor then
        anchor.isSelected = false
    end
    editDirty = false
    pendingPresetSave = nil
    loadLayoutPosition()
    if selection then
        selection:Hide()
    end
    if editSettings then
        editSettings:Hide()
    end
    if onExitCallback then
        onExitCallback()
    end
end

local function setupNativeSelection()
    if editModeAvailable or not anchor then
        return editModeAvailable
    end
    if not EventRegistry or type(EventRegistry.RegisterCallback) ~= "function"
        or not C_EditMode or type(C_EditMode.GetLayouts) ~= "function"
        or not EditModeSystemSelectionMixin or type(hooksecurefunc) ~= "function"
        or not EditModeManagerFrame or type(EditModeManagerFrame.SetHasActiveChanges) ~= "function"
        or type(EditModeManagerFrame.RevertAllChanges) ~= "function"
        or type(EditModeManagerFrame.SelectSystem) ~= "function"
        or type(EditModeManagerFrame.SaveLayoutChanges) ~= "function"
        or type(EditModeManagerFrame.MakeNewLayout) ~= "function" then
        return false
    end

    local ok = pcall(function()
        createEditSettings()
        selection = CreateFrame("Frame", nil, anchor, "EditModeSystemSelectionTemplate")
        selection:SetAllPoints(anchor)
        anchor.Selection = selection
        anchor.GetSystemName = function()
            return "Full Belly"
        end
        anchor.HighlightSystem = function()
            if selection.ShowHighlighted then
                selection:ShowHighlighted()
            else
                selection:Show()
            end
        end
        anchor.SelectSystem = function()
            if not editing or isCombat() then
                return
            end
            if EditModeManagerFrame.ClearSelectedSystem then
                EditModeManagerFrame:ClearSelectedSystem()
            end
            if selection.ShowSelected then
                selection:ShowSelected()
            else
                selection:Show()
            end
            anchor.isSelected = true
            if editSettings then
                if not editSettings:IsShown() then
                    editSettings:ClearAllPoints()
                    local centerX, centerY = anchor:GetCenter()
                    local anchorW, anchorH = anchor:GetWidth(), anchor:GetHeight()
                    local dialogW, dialogH = editSettings:GetWidth(), editSettings:GetHeight()
                    local screenW, screenH = dimensions()
                    if isFinite(centerX) and isFinite(centerY) and screenW and screenH then
                        local topY = math.min(screenH - 16, math.max(dialogH + 16, centerY + (anchorH or 0) / 2))
                        local leftX
                        if centerX > screenW / 2 then
                            leftX = centerX - (anchorW or 0) / 2 - dialogW - 16
                        else
                            leftX = centerX + (anchorW or 0) / 2 + 16
                        end
                        leftX = math.max(16, math.min(screenW - dialogW - 16, leftX))
                        editSettings:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", leftX, topY)
                    else
                        editSettings:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
                    end
                end
                updateSettingsDialog()
                editSettings:Show()
            end
        end
        anchor.ClearHighlight = function()
            selection:Hide()
        end
        anchor.OnDragStart = function(self)
            if not editing or isCombat() then
                return
            end
            dragStarted = true
            self:StartMoving()
        end
        anchor.OnDragStop = stopDragging
        selection:SetSystem(anchor)

        selection:SetScript("OnMouseDown", function(_, button)
            if button == "LeftButton" and editing and not isCombat() then
                anchor:SelectSystem()
            end
        end)
        selection:SetScript("OnDragStart", function(_, button)
            if button == "LeftButton" then
                anchor:OnDragStart()
            end
        end)
        selection:SetScript("OnDragStop", function()
            anchor:OnDragStop()
        end)
        selection:RegisterForDrag("LeftButton")
        selection:Hide()

        EventRegistry:RegisterCallback("EditMode.Enter", onEditModeEnter, anchor)
        EventRegistry:RegisterCallback("EditMode.Exit", onEditModeExit, anchor)
        EventRegistry:RegisterCallback("EditMode.SavedLayouts", onNativeSave, anchor)
        EventRegistry:RegisterCallback("EditMode.NewLayoutCancel", function()
            pendingPresetSave = nil
        end, anchor)

        hooksecurefunc(EditModeManagerFrame, "SetHasActiveChanges", function(_, hasChanges)
            if not hasChanges then
                syncNativeChanges()
            end
        end)
        hooksecurefunc(EditModeManagerFrame, "RevertAllChanges", onNativeDiscard)
        hooksecurefunc(EditModeManagerFrame, "SaveLayoutChanges", function(manager)
            if editing and editDirty and manager.IsActiveLayoutPreset and manager:IsActiveLayoutPreset() then
                stopDragging()
                clampAnchor()
                pendingPresetSave = { position = pointData() }
            end
        end)
        hooksecurefunc(EditModeManagerFrame, "MakeNewLayout", function(_, _, layoutType, layoutName, isImported)
            local pending = pendingPresetSave
            pendingPresetSave = nil
            if not pending or not pending.saved or isImported then
                return
            end
            local layout = describeLayout({ layoutType = layoutType, layoutName = layoutName })
            if not layout or not pending.position then
                return
            end
            storeFor(layout.scope)[layout.key] = pending.position
            editDirty = false
            loadLayoutPosition()
            refreshNativeChanges()
        end)
        hooksecurefunc(EditModeManagerFrame, "ClearSelectedSystem", function()
            if editing then
                clearSelection()
            end
        end)
        hooksecurefunc(EditModeManagerFrame, "SelectSystem", function(_, system)
            if editing and system ~= anchor then
                clearSelection()
            end
        end)

        editModeAvailable = true
    end)

    if not ok then
        selection = nil
        editModeAvailable = false
        return false
    end

    loadLayoutPosition()
    if EditModeManagerFrame and EditModeManagerFrame.IsEditModeActive
        and EditModeManagerFrame:IsEditModeActive() then
        onEditModeEnter()
    end
    return true
end

function EditMode:Initialize(targetAnchor, callbacks)
    anchor = targetAnchor
    onEnterCallback = callbacks and callbacks.onEnter or nil
    onExitCallback = callbacks and callbacks.onExit or nil
    onResizeCallback = callbacks and callbacks.onResize or nil
    onSettingsCallback = callbacks and callbacks.onSettings or nil

    anchor:SetClampedToScreen(true)
    anchor:SetMovable(true)

    if not eventFrame then
        eventFrame = CreateFrame("Frame")
        eventFrame:RegisterEvent("ADDON_LOADED")
        eventFrame:RegisterEvent("EDIT_MODE_LAYOUTS_UPDATED")
        eventFrame:RegisterEvent("DISPLAY_SIZE_CHANGED")
        eventFrame:RegisterEvent("UI_SCALE_CHANGED")
        eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
        eventFrame:SetScript("OnEvent", function(_, event, arg1)
            if event == "ADDON_LOADED" then
                if arg1 == "Blizzard_EditMode" then
                    setupNativeSelection()
                end
            elseif event == "EDIT_MODE_LAYOUTS_UPDATED" then
                if editing then
                    positionChangedLayout()
                else
                    loadLayoutPosition()
                end
            elseif event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" then
                clampAnchor()
            elseif event == "PLAYER_REGEN_DISABLED" then
                stopDragging()
            end
        end)
    end

    loadLayoutPosition()
    setupNativeSelection()
end

function EditMode:IsEditing()
    return editing
end

function EditMode:ResetPosition()
    stopDragging()
    applySize(DEFAULT_WIDTH, DEFAULT_HEIGHT, DEFAULT_PADDING)
    applyDisplay(DEFAULT_DISPLAY)
    applyDefaultPosition()
    clampAnchor()

    local layout = currentLayout()
    if layout then
        storeFor(layout.scope)[layout.key] = nil
    end
    if type(FullBellyDB) == "table" then
        FullBellyDB.position = nil
    end

    if editing then
        editDirty = true
        syncNativeChanges()
    end
end

function EditMode:Open()
    if isCombat() then
        return false, "Cannot open Edit Mode during combat."
    end
    if not EditModeManagerFrame then
        return false, "Edit Mode is not available on this client."
    end
    if EditModeManagerFrame.CanEnterEditMode then
        local ok, canEnter = pcall(EditModeManagerFrame.CanEnterEditMode, EditModeManagerFrame)
        if ok and not canEnter then
            return false, "Cannot enter Edit Mode right now."
        end
    end

    setupNativeSelection()

    local ok
    if type(ShowUIPanel) == "function" then
        ok = pcall(ShowUIPanel, EditModeManagerFrame)
    elseif EditModeManagerFrame.Show then
        ok = pcall(EditModeManagerFrame.Show, EditModeManagerFrame)
    end

    if ok and EditModeManagerFrame.IsEditModeActive and EditModeManagerFrame:IsEditModeActive() then
        onEditModeEnter()
        return true
    end
    return ok or false, ok and nil or "Failed to open Edit Mode."
end

addon.EditMode = EditMode
