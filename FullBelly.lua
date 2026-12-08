local ADDON_NAME, addon = ...

local SAVED_DATA_VERSION = 1

local function initializeDB()
    if type(FullBellyDB) ~= "table" or FullBellyDB.version ~= SAVED_DATA_VERSION then
        FullBellyDB = {
            version = SAVED_DATA_VERSION,
            layouts = {},
        }
    end
    if type(FullBellyDB.layouts) ~= "table" then
        FullBellyDB.layouts = {}
    end

    if type(FullBellyCharacterDB) ~= "table" or FullBellyCharacterDB.version ~= SAVED_DATA_VERSION then
        FullBellyCharacterDB = {
            version = SAVED_DATA_VERSION,
            layouts = {},
        }
    end
    if type(FullBellyCharacterDB.layouts) ~= "table" then
        FullBellyCharacterDB.layouts = {}
    end
end

local function printMessage(msg)
    print("|cff4aa8ffFull Belly:|r " .. msg)
end

local function handleSlashCommand(input)
    local command = (input or ""):match("^%s*(%S*)")
    command = (command or ""):lower()

    if command == "test" then
        local ok, result = addon.UI:ToggleTest()
        if not ok then
            printMessage(result)
        elseif result then
            printMessage("Test preview enabled. Type /fb test again to hide.")
        else
            printMessage("Test preview disabled.")
        end
    elseif command == "edit" then
        local ok, reason = addon.EditMode:Open()
        if not ok and reason then
            printMessage(reason)
        end
    elseif command == "reset" then
        addon.EditMode:ResetPosition()
        printMessage("Position reset to default.")
    elseif command == "debug" then
        addon.Tracker:ScanAuras()
        addon.UI:Refresh()
        for _, line in ipairs(addon.Tracker:DumpDebug()) do
            printMessage(line)
        end
    else
        printMessage("Commands:")
        print("  /fb test  - Toggle live preview bars")
        print("  /fb edit  - Open Edit Mode to move bars")
        print("  /fb reset - Reset bar position to default")
        print("  /fb debug - Print current aura/resource state")
    end
end

local function registerSlashCommands()
    SLASH_FULLBELLY1 = "/fullbelly"
    SLASH_FULLBELLY2 = "/fb"
    SlashCmdList.FULLBELLY = handleSlashCommand
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
if eventFrame.RegisterUnitEvent then
    eventFrame:RegisterUnitEvent("UNIT_AURA", "player")
    eventFrame:RegisterUnitEvent("UNIT_HEALTH", "player")
    eventFrame:RegisterUnitEvent("UNIT_MAXHEALTH", "player")
    eventFrame:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
    eventFrame:RegisterUnitEvent("UNIT_MAXPOWER", "player")
else
    eventFrame:RegisterEvent("UNIT_AURA")
    eventFrame:RegisterEvent("UNIT_HEALTH")
    eventFrame:RegisterEvent("UNIT_MAXHEALTH")
    eventFrame:RegisterEvent("UNIT_POWER_UPDATE")
    eventFrame:RegisterEvent("UNIT_MAXPOWER")
end

eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME then
            initializeDB()
            addon.UI:Initialize()
            registerSlashCommands()
            addon.Tracker:ScanAuras()
            addon.UI:Refresh()
        end
    elseif event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_REGEN_ENABLED" then
        addon.Tracker:ScanAuras()
        addon.UI:Refresh()
    elseif event == "PLAYER_REGEN_DISABLED" then
        addon.UI:Refresh()
    elseif event == "UNIT_AURA" then
        if arg1 == "player" then
            addon.Tracker:ScanAuras()
            addon.UI:Refresh()
        end
    elseif event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then
        if arg1 == "player" then
            addon.UI:Refresh()
        end
    elseif event == "UNIT_POWER_UPDATE" or event == "UNIT_MAXPOWER" then
        if arg1 == "player" and (arg2 == nil or arg2 == "MANA") then
            addon.UI:Refresh()
        end
    end
end)
