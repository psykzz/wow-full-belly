local _, addon = ...

local MANA_POWER_TYPE = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0
local MAX_TICK_SAMPLES = 6
local DEFAULT_TICK_INTERVAL = 2.0
local MIN_SAMPLE_ELAPSED = 0.2

local DRINK_SPELL_IDS = {
    [430] = true, [431] = true, [432] = true, [1133] = true, [1135] = true,
    [1137] = true, [10250] = true, [22734] = true, [24355] = true, [25696] = true,
    [26261] = true, [26402] = true, [26475] = true, [27089] = true, [29007] = true,
    [34291] = true, [43182] = true, [43183] = true, [45548] = true, [57073] = true,
    [61830] = true, [80167] = true, [87959] = true, [104262] = true, [167152] = true,
    [170906] = true, [192001] = true, [257428] = true,
}

local FOOD_SPELL_IDS = {
    [433] = true, [434] = true, [435] = true, [1127] = true, [1129] = true,
    [1131] = true, [2639] = true, [6410] = true, [7737] = true, [10256] = true,
    [10257] = true, [18229] = true, [18230] = true, [18231] = true, [18232] = true,
    [18233] = true, [18234] = true, [22731] = true, [24005] = true, [25660] = true,
    [26260] = true, [26474] = true, [29008] = true, [29073] = true, [33254] = true,
    [43180] = true, [45548] = true, [57073] = true,
}

local DRINK_ICON_IDS = {
    [132794] = true, -- INV_Drink_07 (classic Drink buff)
    [132795] = true, [132796] = true, [132797] = true, [132798] = true,
    [132799] = true, [132800] = true, [132801] = true, [132793] = true,
    [132792] = true, [132791] = true, [132790] = true, [132789] = true,
}

local FOOD_ICON_IDS = {
    [134062] = true, -- INV_Misc_Fork&Knife (classic Food buff)
    [133945] = true, [133971] = true, [133974] = true, [134029] = true,
}

local function isSecret(value)
    return issecretvalue and issecretvalue(value) or false
end

local function isFiniteNumber(value)
    return type(value) == "number" and not isSecret(value) and value == value
        and value ~= math.huge and value ~= -math.huge
end

local function isSafeString(value)
    return type(value) == "string" and not isSecret(value)
end

local function parseNumber(text)
    if not isSafeString(text) then
        return nil
    end
    local cleaned = text:gsub(",", "")
    return tonumber(cleaned)
end

-- Extracts per-second regen rate from a buff tooltip line such as:
--   "Restores 4200 mana over 30 sec."
--   "Restores 4% of your health per second."
local function parseTooltipInfo(aura, maxHealth, maxMana)
    if not aura or not aura.auraInstanceID then
        return false, false, nil, nil
    end
    if not C_TooltipInfo or type(C_TooltipInfo.GetUnitBuffByAuraInstanceID) ~= "function" then
        return false, false, nil, nil
    end

    local ok, tip = pcall(C_TooltipInfo.GetUnitBuffByAuraInstanceID, "player", aura.auraInstanceID)
    if not ok or type(tip) ~= "table" or type(tip.lines) ~= "table" then
        return false, false, nil, nil
    end

    local isFood, isDrink = false, false
    local foodRate, drinkRate = nil, nil

    for _, line in ipairs(tip.lines) do
        local text = line and line.leftText
        if isSafeString(text) then
            local lower = text:lower()
            local mentionsRestore = lower:find("restor", 1, true) ~= nil
            local mentionsRegenCue = lower:find("seated", 1, true) ~= nil
                or lower:find("eating", 1, true) ~= nil
                or lower:find("drinking", 1, true) ~= nil
                or lower:find("over ", 1, true) ~= nil
                or lower:find("per sec", 1, true) ~= nil
                or lower:find("every ", 1, true) ~= nil

            if mentionsRestore and mentionsRegenCue then
                local hasHealth = lower:find("health", 1, true) ~= nil
                local hasMana = lower:find("mana", 1, true) ~= nil

                if hasHealth then
                    isFood = true
                end
                if hasMana then
                    isDrink = true
                end

                -- Pattern 1: "Restores X health/mana over Y sec"
                local amountStr, secStr = lower:match("([%d,%.]+)%s+health.-over%s+([%d%.]+)%s*sec")
                if amountStr and secStr then
                    local amount = parseNumber(amountStr)
                    local secs = tonumber(secStr)
                    if amount and secs and secs > 0 then
                        foodRate = amount / secs
                    end
                end

                local manaAmountStr, manaSecStr = lower:match("([%d,%.]+)%s+mana.-over%s+([%d%.]+)%s*sec")
                if manaAmountStr and manaSecStr then
                    local amount = parseNumber(manaAmountStr)
                    local secs = tonumber(manaSecStr)
                    if amount and secs and secs > 0 then
                        drinkRate = amount / secs
                    end
                end

                -- Pattern 2: "Restores X% of your health/mana per second"
                local pctHealth = lower:match("([%d%.]+)%%.-health.-per%s+sec")
                if pctHealth and isFiniteNumber(maxHealth) and maxHealth > 0 then
                    local pct = tonumber(pctHealth)
                    if pct and pct > 0 then
                        foodRate = (pct / 100) * maxHealth
                    end
                end

                local pctMana = lower:match("([%d%.]+)%%.-mana.-per%s+sec")
                if pctMana and isFiniteNumber(maxMana) and maxMana > 0 then
                    local pct = tonumber(pctMana)
                    if pct and pct > 0 then
                        drinkRate = (pct / 100) * maxMana
                    end
                end

                -- Pattern 3: "Restores X health/mana per second"
                local flatHealthPerSec = lower:match("([%d,%.]+)%s+health.-per%s+sec")
                if flatHealthPerSec then
                    local rate = parseNumber(flatHealthPerSec)
                    if rate and rate > 0 then
                        foodRate = rate
                    end
                end

                local flatManaPerSec = lower:match("([%d,%.]+)%s+mana.-per%s+sec")
                if flatManaPerSec then
                    local rate = parseNumber(flatManaPerSec)
                    if rate and rate > 0 then
                        drinkRate = rate
                    end
                end

                -- Pattern 4: "Restores X health/mana every Y sec"
                local everyHealth, everyHealthSec = lower:match("([%d,%.]+)%s+health.-every%s+([%d%.]+)%s*sec")
                if everyHealth and everyHealthSec then
                    local amount = parseNumber(everyHealth)
                    local secs = tonumber(everyHealthSec)
                    if amount and secs and secs > 0 then
                        foodRate = amount / secs
                    end
                end

                local everyMana, everyManaSec = lower:match("([%d,%.]+)%s+mana.-every%s+([%d%.]+)%s*sec")
                if everyMana and everyManaSec then
                    local amount = parseNumber(everyMana)
                    local secs = tonumber(everyManaSec)
                    if amount and secs and secs > 0 then
                        drinkRate = amount / secs
                    end
                end
            end
        end
    end

    return isFood, isDrink, foodRate, drinkRate
end

local function classifyAura(aura, maxHealth, maxMana)
    if type(aura) ~= "table" or isSecret(aura) then
        return false, false, nil, nil
    end

    local isFood, isDrink = false, false
    local name = aura.name
    local icon = aura.icon
    local spellId = aura.spellId

    if isFiniteNumber(spellId) then
        if DRINK_SPELL_IDS[spellId] then
            isDrink = true
        end
        if FOOD_SPELL_IDS[spellId] then
            isFood = true
        end
    end

    if isSafeString(name) then
        local lower = name:lower()
        if lower ~= "well fed" then
            if lower == "drink" or lower == "drinking" or lower == "refreshment" or lower == "food & drink"
                or lower:find("drink", 1, true) then
                isDrink = true
            end
            if lower == "food" or lower == "eating" or lower == "refreshment" or lower == "food & drink" then
                isFood = true
            end
        end
    end

    if isFiniteNumber(icon) then
        if DRINK_ICON_IDS[icon] then
            isDrink = true
        end
        if FOOD_ICON_IDS[icon] then
            isFood = true
        end
    end

    local tipFood, tipDrink, tipFoodRate, tipDrinkRate = parseTooltipInfo(aura, maxHealth, maxMana)
    if tipFood then
        isFood = true
    end
    if tipDrink then
        isDrink = true
    end

    return isFood, isDrink, tipFoodRate, tipDrinkRate
end

local function getAuraByIndex(index)
    if C_UnitAuras and type(C_UnitAuras.GetAuraDataByIndex) == "function" then
        local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", index, "HELPFUL")
        if ok and type(aura) == "table" and not isSecret(aura) then
            return aura
        end
        return nil
    end

    if type(UnitAura) == "function" then
        local name, icon, _, _, duration, expirationTime, _, _, _, spellId = UnitAura("player", index, "HELPFUL")
        if name then
            return {
                name = name,
                icon = icon,
                duration = duration,
                expirationTime = expirationTime,
                spellId = spellId,
            }
        end
    end

    return nil
end

local function newResourceState()
    return {
        active = false,
        startTime = 0,
        lastValue = 0,
        lastTickTime = 0,
        tooltipRate = nil,
        duration = 0,
        expirationTime = 0,
        ticks = {},
    }
end

local Tracker = {
    health = newResourceState(),
    mana = newResourceState(),
}

local function resetResource(state)
    state.active = false
    state.startTime = 0
    state.lastValue = 0
    state.lastTickTime = 0
    state.tooltipRate = nil
    state.duration = 0
    state.expirationTime = 0
    state.ticks = {}
end

local function readHealthRaw()
    local current = UnitHealth and UnitHealth("player") or nil
    local maxVal = UnitHealthMax and UnitHealthMax("player") or nil
    local curPublic = isFiniteNumber(current)
    local maxPublic = isFiniteNumber(maxVal)
    return current, maxVal, curPublic, maxPublic
end

local function readManaRaw()
    local current = UnitPower and UnitPower("player", MANA_POWER_TYPE) or nil
    local maxVal = UnitPowerMax and UnitPowerMax("player", MANA_POWER_TYPE) or nil
    local curPublic = isFiniteNumber(current)
    local maxPublic = isFiniteNumber(maxVal)
    return current, maxVal, curPublic, maxPublic
end

local function getPassiveManaRegen()
    if type(GetPowerRegen) ~= "function" then
        return nil
    end
    local ok, baseRegen = pcall(GetPowerRegen)
    if ok and isFiniteNumber(baseRegen) and baseRegen > 0 then
        return baseRegen
    end
    return nil
end

function Tracker:ScanAuras(now)
    now = now or GetTime()
    local curHealth, maxHealth, healthCurPublic, healthMaxPublic = readHealthRaw()
    local curMana, maxMana, manaCurPublic, manaMaxPublic = readManaRaw()

    local safeMaxHealth = healthMaxPublic and maxHealth or 0
    local safeMaxMana = manaMaxPublic and maxMana or 0

    local eating, drinking = false, false
    local foodRate, drinkRate = nil, nil
    local foodDuration, foodExp = 0, 0
    local drinkDuration, drinkExp = 0, 0

    for index = 1, 40 do
        local aura = getAuraByIndex(index)
        if not aura then
            break
        end
        local isFood, isDrink, tipFoodRate, tipDrinkRate = classifyAura(aura, safeMaxHealth, safeMaxMana)
        local dur = isFiniteNumber(aura.duration) and aura.duration or 0
        local exp = isFiniteNumber(aura.expirationTime) and aura.expirationTime or 0
        if isFood then
            eating = true
            if tipFoodRate and (not foodRate or tipFoodRate > foodRate) then
                foodRate = tipFoodRate
            end
            if exp > foodExp then
                foodDuration, foodExp = dur, exp
            end
        end
        if isDrink then
            drinking = true
            if tipDrinkRate and (not drinkRate or tipDrinkRate > drinkRate) then
                drinkRate = tipDrinkRate
            end
            if exp > drinkExp then
                drinkDuration, drinkExp = dur, exp
            end
        end
    end

    local hasManaPool = (not manaMaxPublic and maxMana ~= nil) or (manaMaxPublic and maxMana > 0)
    local curH = healthCurPublic and curHealth or 0
    local curM = manaCurPublic and curMana or 0
    self:SetResourceActive(self.health, eating, curH, foodRate, foodDuration, foodExp, now)
    self:SetResourceActive(self.mana, drinking and hasManaPool, curM, drinkRate, drinkDuration, drinkExp, now)

    return self.health.active, self.mana.active
end

function Tracker:SetResourceActive(state, isActive, currentValue, tooltipRate, duration, expirationTime, now)
    if isActive then
        if not state.active then
            state.active = true
            state.startTime = now
            state.lastValue = currentValue
            state.lastTickTime = now
            state.tooltipRate = tooltipRate
            state.duration = duration or 0
            state.expirationTime = expirationTime or 0
            state.ticks = {}
        else
            if tooltipRate and not state.tooltipRate then
                state.tooltipRate = tooltipRate
            end
            if expirationTime and expirationTime > 0 then
                state.duration = duration or state.duration
                state.expirationTime = expirationTime
            end
        end
    elseif state.active then
        resetResource(state)
    end
end

function Tracker:RecordSample(state, currentValue, now)
    if not state.active then
        return
    end

    if currentValue > state.lastValue then
        local delta = currentValue - state.lastValue
        state.ticks[#state.ticks + 1] = {
            time = now,
            value = currentValue,
            delta = delta,
        }
        while #state.ticks > MAX_TICK_SAMPLES do
            table.remove(state.ticks, 1)
        end
        state.lastValue = currentValue
        state.lastTickTime = now
    elseif currentValue < state.lastValue then
        -- Reset tick history if the player lost health/mana mid-regen.
        state.ticks = {}
        state.lastValue = currentValue
        state.lastTickTime = now
    end
end

function Tracker:ComputeMetrics(state, currentValue, maxValue, isMana, now)
    if not state.active or maxValue <= 0 or currentValue >= maxValue then
        if state.active and maxValue > 0 and currentValue >= maxValue then
            state.ticks = {}
            state.lastValue = currentValue
            state.lastTickTime = now
        end
        return {
            show = false,
            current = currentValue,
            max = maxValue,
            progress = maxValue > 0 and math.min(1, currentValue / maxValue) or 0,
            secondsToFull = 0,
            percentPerSecond = nil,
            rate = nil,
        }
    end

    self:RecordSample(state, currentValue, now)

    local rate = nil
    local tickCount = #state.ticks
    if tickCount >= 2 then
        local first = state.ticks[1]
        local latest = state.ticks[tickCount]
        local elapsed = latest.time - first.time
        if elapsed >= MIN_SAMPLE_ELAPSED and latest.value > first.value then
            rate = (latest.value - first.value) / elapsed
        end
    end

    if not rate and state.tooltipRate and state.tooltipRate > 0 then
        rate = state.tooltipRate
    end

    if not rate and tickCount == 1 and state.ticks[1].delta > 0 then
        rate = state.ticks[1].delta / DEFAULT_TICK_INTERVAL
    end

    if not rate and isMana then
        rate = getPassiveManaRegen()
    end

    local secondsToFull = nil
    local percentPerSecond = nil
    local progress = math.min(1, math.max(0, currentValue / maxValue))

    if rate and rate > 0 then
        local timeSinceLastTick = math.max(0, now - state.lastTickTime)
        local remainingAtTick = math.max(0, maxValue - state.lastValue)
        secondsToFull = math.max(0, (remainingAtTick / rate) - timeSinceLastTick)
        percentPerSecond = (rate / maxValue) * 100

        -- Smoothly interpolate bar fill between server ticks without reaching 100% prematurely.
        local interpOffset = math.min(timeSinceLastTick, DEFAULT_TICK_INTERVAL * 1.25) * rate
        local estimatedCurrent = math.min(maxValue - 0.001, state.lastValue + interpOffset)
        progress = math.min(0.999, math.max(progress, estimatedCurrent / maxValue))
    end

    return {
        show = true,
        current = currentValue,
        max = maxValue,
        progress = progress,
        secondsToFull = secondsToFull,
        percentPerSecond = percentPerSecond,
        rate = rate,
    }
end

function Tracker:ComputeSecretMetrics(state, rawCurrent, rawMax, maxPublic, isMana, now)
    if not state.active or rawCurrent == nil or rawMax == nil then
        return {
            show = false,
            secret = true,
        }
    end

    local rate = state.tooltipRate
    if not rate and isMana then
        rate = getPassiveManaRegen()
    end

    local buffRemaining = nil
    if state.expirationTime and state.expirationTime > now then
        buffRemaining = state.expirationTime - now
    end

    local fullRegenSeconds = nil
    local percentPerSecond = nil
    if maxPublic and rawMax > 0 and rate and rate > 0 then
        fullRegenSeconds = rawMax / rate
        percentPerSecond = (rate / rawMax) * 100
    end

    return {
        show = true,
        secret = true,
        isMana = isMana,
        rawCurrent = rawCurrent,
        rawMax = rawMax,
        rate = rate,
        percentPerSecond = percentPerSecond,
        fullRegenSeconds = fullRegenSeconds,
        buffRemaining = buffRemaining,
    }
end

function Tracker:GetSnapshot(now)
    now = now or GetTime()
    local curHealth, maxHealth, healthCurPublic, healthMaxPublic = readHealthRaw()
    local curMana, maxMana, manaCurPublic, manaMaxPublic = readManaRaw()

    local health
    if healthCurPublic and healthMaxPublic then
        health = self:ComputeMetrics(self.health, curHealth, maxHealth, false, now)
    else
        health = self:ComputeSecretMetrics(self.health, curHealth, maxHealth, healthMaxPublic, false, now)
    end

    local mana
    if manaCurPublic and manaMaxPublic then
        mana = self:ComputeMetrics(self.mana, curMana, maxMana, true, now)
    else
        mana = self:ComputeSecretMetrics(self.mana, curMana, maxMana, manaMaxPublic, true, now)
    end

    return health, mana
end

function Tracker:DumpDebug()
    local curHealth, maxHealth, hCurPub, hMaxPub = readHealthRaw()
    local curMana, maxMana, mCurPub, mMaxPub = readManaRaw()
    local secretAuras = C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() or false
    local hasCurve = C_CurveUtil and type(C_CurveUtil.CreateCurve) == "function" or false
    local lines = {
        string.format("HP=%s/%s (pub=%s/%s) Mana=%s/%s (pub=%s/%s) eating=%s drinking=%s secretAuras=%s curve=%s",
            hCurPub and tostring(curHealth) or "<secret>",
            hMaxPub and tostring(maxHealth) or "<secret>",
            tostring(hCurPub), tostring(hMaxPub),
            mCurPub and tostring(curMana) or "<secret>",
            mMaxPub and tostring(maxMana) or "<secret>",
            tostring(mCurPub), tostring(mMaxPub),
            tostring(self.health.active), tostring(self.mana.active),
            tostring(secretAuras), tostring(hasCurve)),
    }
    local safeMaxH = hMaxPub and maxHealth or 0
    local safeMaxM = mMaxPub and maxMana or 0
    for index = 1, 40 do
        local aura = getAuraByIndex(index)
        if not aura then
            break
        end
        local name = isSafeString(aura.name) and aura.name or "<secret>"
        local spellId = isFiniteNumber(aura.spellId) and tostring(aura.spellId) or "<secret>"
        local icon = isFiniteNumber(aura.icon) and tostring(aura.icon) or "<secret>"
        local isFood, isDrink, fRate, dRate = classifyAura(aura, safeMaxH, safeMaxM)
        lines[#lines + 1] = string.format("  [%d] %s (id=%s icon=%s) food=%s drink=%s rates=%s/%s",
            index, name, spellId, icon, tostring(isFood), tostring(isDrink),
            tostring(fRate), tostring(dRate))
    end
    return lines
end

addon.Tracker = Tracker
