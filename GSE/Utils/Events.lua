local _, GSE = ...

local Statics = GSE.Static
local Compat = GSE.Compat
local GCD = nil

-- The "Next Cast" column shows Blizzard's Assisted Highlight recommendation,
-- which only exists on Retail (the C_AssistedCombat API). Gate the column on the
-- API's presence so other game versions don't get a permanently-empty column.
local ASSISTED_HIGHLIGHT_AVAILABLE = C_AssistedCombat ~= nil and C_AssistedCombat.GetNextCastSpell ~= nil

local SequenceDebugColumns = {
    {label = "Timestamp", width = 9, pixelWidth = 76, min = 65},
    {label = "Step", width = 4, pixelWidth = 40, min = 34},
    {label = "Block", width = 14, pixelWidth = 64, min = 42},
    {label = "Sequence", width = 18, pixelWidth = 104, min = 70},
    {label = "GCD Status", width = 16, pixelWidth = 76, min = 60},
    {label = "Action / Spellbook", width = 40, pixelWidth = 204, min = 130},
    {label = "Castable", width = 16, pixelWidth = 76, min = 60},
    {label = "Resources", width = 20, pixelWidth = 90, min = 70},
    {label = "Casting", width = 30, pixelWidth = 112, min = 75}
}
if ASSISTED_HIGHLIGHT_AVAILABLE then
    SequenceDebugColumns[#SequenceDebugColumns + 1] = {label = "Suggested - Spell Assist", width = 30, pixelWidth = 150, min = 110}
end
GSE.SequenceDebugColumns = SequenceDebugColumns

local function StripDebugColor(text)
    text = tostring(text or "")
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return text:gsub("\r", " "):gsub("\n", " ")
end

local function ColumnText(text, width)
    local value = StripDebugColor(text)
    if width and width > 0 and string.len(value) > width then
        value = string.sub(value, 1, math.max(1, width - 1)) .. "~"
    end
    return value .. string.rep(" ", math.max(0, (width or 0) - string.len(value)))
end

function GSE.SequenceDebugColumnHeader()
    local columns = {}
    for i, column in ipairs(SequenceDebugColumns) do
        columns[i] = ColumnText(column.label, column.width)
    end
    return table.concat(columns, " | ")
end

local function SequenceDebugColumnLine(values)
    local columns = {}
    for i, column in ipairs(SequenceDebugColumns) do
        columns[i] = ColumnText(values[i], column.width)
    end
    return table.concat(columns, " | ")
end

local function CurrentDebugTimestamp()
    if date then return date("%H:%M:%S") end
    return tostring(GetServerTime and GetServerTime() or "")
end

local function ColorText(text, color)
    if not color then return tostring(text or "") end
    return color .. tostring(text or "") .. "|r"
end

local function GetSequenceDebugNameWithVersion(sequenceName)
    local cleanName = StripDebugColor(sequenceName)
    if cleanName == "" or cleanName == "nil" then return cleanName end
    if cleanName:match(":%d+$") then return cleanName end

    local version
    -- Called with the button, which is named by the sequence's id; the
    -- debugger shows the sequence's label.
    local id = GSE.StoredSequenceId(cleanName)
    cleanName = (id and GSE.SequenceName(id)) or cleanName
    if id and GSE.GetActiveSequenceVersion then
        local ok, result = pcall(GSE.GetActiveSequenceVersion, id)
        if ok and result ~= nil then version = result end
    end

    if version == nil then
        local sequence = id and GSE.GetSequence(id)
        local metadata = type(sequence) == "table" and sequence.MetaData
        if type(metadata) == "table" and metadata.Default ~= nil then version = metadata.Default end
    end

    if version ~= nil and tostring(version) ~= "" then
        return cleanName .. ":" .. tostring(version)
    end

    return cleanName
end

-- Resolve the player's in-progress cast or channel for the "Casting" column.
-- In 12.0 the spell *name* returned by UnitCastingInfo/UnitChannelInfo is
-- withheld (secret) in combat, so the column kept reading nil and reported "not
-- actively casting". The spell *ID* and the never-secret cast-bar ID were since
-- loosened, so resolve the name from the ID (and still fall back to the name
-- return on older clients / when it isn't withheld). Returns (castName, isCasting)
-- so the column can report a cast even when the name can't be resolved. Every
-- value touch is pcall-guarded because individual returns can still be secret
-- values that throw when read/compared in addon code (which would otherwise
-- abort the whole trace and blank every column).
local function resolveCastFromInfo(name, spellID, castBarID)
    local isCasting = false
    if Compat.IsSecret(castBarID) or castBarID ~= nil then
        isCasting = true
    end
    local safeSpellID = Compat.SafeNumber(spellID)
    if safeSpellID then
        isCasting = true
        local okInfo, info = pcall(GSE.GetSpellInfo, safeSpellID)
        local resolvedName = okInfo and type(info) == "table" and Compat.SafeString(info.name)
        if resolvedName and resolvedName ~= "" then
            return resolvedName, true
        end
    elseif Compat.IsSecret(spellID) or spellID ~= nil then
        isCasting = true
    end
    local safeName = Compat.SafeString(name)
    if safeName and safeName ~= "" then
        return safeName, true
    end
    if Compat.IsSecret(name) or name ~= nil then
        isCasting = true
    end
    return nil, isCasting
end

local function ResolvePlayerCast()
    local castName, isCasting = nil, false
    if type(UnitCastingInfo) == "function" then
        local ok, name, _, _, _, _, _, _, _, spellID, castBarID = pcall(UnitCastingInfo, "player")
        if ok then
            castName, isCasting = resolveCastFromInfo(name, spellID, castBarID)
        end
    end
    if GSE.isEmpty(castName) and type(UnitChannelInfo) == "function" then
        local ok, name, _, _, _, _, _, _, spellID = pcall(UnitChannelInfo, "player")
        if ok then
            local chName, chCasting = resolveCastFromInfo(name, spellID, nil)
            if not GSE.isEmpty(chName) then
                castName = chName
            end
            if chCasting then
                isCasting = true
            end
        end
    end
    return castName, isCasting
end

--- This function is used to debug a sequence and trace its execution.
function GSE.TraceSequence(button, step, spell, blockPath)
    if GSE.UnsavedOptions.DebugSequenceExecution then
        if GSE.isEmpty(spell) then
            spell = "No spell resolved"
        end
        local rawUsable, rawNotEnoughMana = C_Spell.IsSpellUsable(spell)
        local isUsable = Compat.SafeBoolean(rawUsable, false)
        local notEnoughMana = Compat.SafeBoolean(rawNotEnoughMana, false)
        local usableOutput, manaOutput, GCDOutput, CastingOutput
        local spellid = GSE.GetSpellId(spell, Statics.TranslatorMode.ID)
        local foundOutput, FoundInSpellBook
        if GSE.GameMode > 5 then
            if spellid then
                FoundInSpellBook = C_SpellBook.FindSpellBookSlotForSpell(spellid)
                if FoundInSpellBook and FoundInSpellBook > 0 then
                    foundOutput = "(" .. spellid .. ") Found in Spell Book"
                else
                    foundOutput = spell .. " Not Found In Spell Book"
                end
            else
                foundOutput = spell .. " Not Found In Spell Book"
            end
        end
        if isUsable then
            usableOutput = "Able To Cast"
        else
            usableOutput = "Not Able to Cast"
        end
        if notEnoughMana then
            manaOutput = "Resources Not Available"
        else
            manaOutput = "Resources Available"
        end
        -- "Casting" reports the player's live cast/channel at this step. The
        -- resolver reads the (loosened) spell ID and cast-bar ID so it still works
        -- when 12.0 combat withholds the spell name; isCasting is true whenever a
        -- cast is detected, even if the name itself can't be resolved.
        local castingspell, isCasting = ResolvePlayerCast()

        if not GSE.isEmpty(castingspell) then
            CastingOutput = "Casting " .. castingspell
        elseif isCasting then
            CastingOutput = "Casting"
        else
            CastingOutput = "Not Casting"
        end
        GCDOutput = "GCD Free"
        if GCD then
            GCDOutput = "GCD In Cooldown"
        end

        -- "Next Cast" = Blizzard's Assisted Highlight recommendation (Retail
        -- only). pcall-guarded so a secret/return-type quirk in 12.0 combat can't
        -- error out and abort the trace.
        local nextCastName = ""
        if ASSISTED_HIGHLIGHT_AVAILABLE then
            local ok, nextCastSpell = pcall(C_AssistedCombat.GetNextCastSpell)
            local safeNextCastSpell = ok and Compat.SafeNumber(nextCastSpell) or nil
            if safeNextCastSpell then
                local nextCastInfo = GSE.GetSpellInfo(safeNextCastSpell)
                nextCastName = (nextCastInfo and Compat.SafeString(nextCastInfo.name, "")) or ""
            end
        end
        local actionOutput = ColorText(spell and (GSE.GetSpellId(spell, Statics.TranslatorMode.Current) or spell) or "nil", "|cFFFFF569")
        local spellbookColor = FoundInSpellBook and "|cFF00FF00" or "|cFFFF5555"
        if not GSE.isEmpty(foundOutput) then actionOutput = actionOutput .. ColorText(" - " .. foundOutput, spellbookColor) end
        local usableColor = isUsable and "|cFF00FF00" or "|cFFFF5555"
        local manaColor = notEnoughMana and "|cFFFF5555" or "|cFF00FF00"
        local gcdColor = GCD and "|cFFFFAA00" or "|cFF00FF00"
        local castingColor = GSE.isEmpty(castingspell) and "|cFFAAAAAA" or "|cFF00D1FF"
        local serverTimestamp = tostring(GetServerTime and GetServerTime() or CurrentDebugTimestamp())
        local sequenceOutput = GetSequenceDebugNameWithVersion(button)
        local legacyExportLine = table.concat(
            {
                sequenceOutput,
                StripDebugColor(step),
                serverTimestamp,
                StripDebugColor(spell and (GSE.GetSpellId(spell, Statics.TranslatorMode.Current) or spell) or "nil"),
                StripDebugColor(foundOutput or ""),
                StripDebugColor(usableOutput),
                StripDebugColor(manaOutput),
                StripDebugColor(GCDOutput),
                StripDebugColor(CastingOutput),
                StripDebugColor(nextCastName),
                blockPath and ("block:" .. StripDebugColor(blockPath)) or ""
            },
            ","
        )

        local row = {
            ColorText(CurrentDebugTimestamp(), "|cFFAAAAAA"),
            ColorText(step, "|cFFFFFFFF"),
            ColorText(tostring(blockPath or "none"), "|cFFFFD100"),
            ColorText(sequenceOutput, "|cFF00D1FF"),
            ColorText(GCDOutput, gcdColor),
            actionOutput,
            ColorText(usableOutput, usableColor),
            ColorText(manaOutput, manaColor),
            ColorText(CastingOutput, castingColor)
        }
        if ASSISTED_HIGHLIGHT_AVAILABLE then
            row[#row + 1] = ColorText(nextCastName, "|cFFFFD100")
        end

        local canAppendToDebugger =
            type(GSE.GUIDebugAppendEvent) == "function" and type(GSE.GUIDebugIsOpenOrMinimized) == "function" and
            GSE.GUIDebugIsOpenOrMinimized() and not GSE.GUIDebugPaused
        if canAppendToDebugger then
            GSE.GUIDebugAppendEvent(row, legacyExportLine)
        else
            --@debug@
            GSE.PrintDebugMessage(SequenceDebugColumnLine(row), Statics.SequenceDebug)
            --@end-debug@
        end
    end
end

local function clearGCD()
    GCD = nil
    --@debug@
    GSE.PrintDebugMessage("GCD OFF")
    --@end-debug@
end

local function finitePositiveNumber(val)
    local n = Compat.SafeNumber(val)
    if n and n > 0 and n < math.huge and n == n then
        return n
    end
    return nil
end

function GSE:UNIT_SPELLCAST_SUCCEEDED(event, unit, action, sped)
    if Compat.SafeEqual(unit, "player") then
        -- Bail out quietly if GSE core did not finish initialising (e.g. the
        -- main GSE addon aborted before GSE.split / GSE.GameMode were defined).
        -- Without this the handler errors on every successful cast in combat
        -- (the reported "Events.lua:186: attempt to call a nil value").
        if type(GSE.split) ~= "function" or GSE.GameMode == nil then
            return
        end
        local GCD_Timer
        local safeAction = Compat.SafeString(action)
        local elements = safeAction and GSE.split(safeAction, "-") or nil
        local safeSped = Compat.SafeNumber(sped)
        local elementSpellID = elements and tonumber(elements[6]) or nil
        local successfulSpellID = safeSped or elementSpellID
        local successfulSpellLookup = successfulSpellID or (elements and elements[6])
        local successfulSpellName
        if GSE.GameMode > 1 then
            if GSE.GameMode > 11 then
                local cooldownInfo = successfulSpellLookup and Compat.IsValueAccessible(successfulSpellLookup)
                    and GSE.GetSpellCooldown(successfulSpellLookup)
                GCD_Timer = finitePositiveNumber(cooldownInfo and cooldownInfo.duration)
            end
            if not GCD_Timer then
                GCD_Timer = finitePositiveNumber(GSE.GetGCD())
            end
        end
        if not GCD_Timer then
            GCD_Timer = 1.5
        end
        GCD = true

        C_Timer.After(GCD_Timer, clearGCD)
        --@debug@
        GSE.PrintDebugMessage("GCD Delay:" .. " " .. GCD_Timer)
        --@end-debug@
        GSE.CurrentGCD = GCD_Timer

        local foundskill = false
        if GSE.GameMode > 10 then
            local spell
            local found
            if successfulSpellLookup and Compat.IsValueAccessible(successfulSpellLookup)
                and C_SpellBook and C_SpellBook.FindSpellBookSlotForSpell then
                local ok, slot = pcall(C_SpellBook.FindSpellBookSlotForSpell, successfulSpellLookup)
                if ok then
                    found = slot
                end
            end
            if found then
                foundskill = true
                local spellInfo = GSE.GetSpellInfo(successfulSpellLookup)
                spell = spellInfo and Compat.SafeString(spellInfo.name)
                successfulSpellName = spell
            end
            if foundskill and spell then
                if GSE.RecorderActive then
                    GSE.GUIRecordFrame.RecordSequenceBox:SetText(
                        GSE.GUIRecordFrame.RecordSequenceBox:GetText() .. spell .. "\n"
                    )
                end
            end
        elseif successfulSpellLookup and Compat.IsValueAccessible(successfulSpellLookup) then
            local spellInfo = GSE.GetSpellInfo(successfulSpellLookup)
            local spell = spellInfo and Compat.SafeString(spellInfo.name)
            successfulSpellName = spell
            local fskilltype = spell and GetSpellBookItemInfo(spell)
            if not GSE.isEmpty(fskilltype) then
                if GSE.RecorderActive then
                    GSE.GUIRecordFrame.RecordSequenceBox:SetText(
                        GSE.GUIRecordFrame.RecordSequenceBox:GetText() .. "/cast " .. spell .. "\n"
                    )
                end
            end
        end
        if GSE.GUIDebugMarkSuccessfulCast then
            GSE.GUIDebugMarkSuccessfulCast(successfulSpellID, successfulSpellName)
        end
    end
end

local spellcastWatcher = CreateFrame("Frame")
if spellcastWatcher.RegisterUnitEvent then
    spellcastWatcher:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
else
    spellcastWatcher:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
end
local function onPlayerSpellcastSucceeded(_, event, unit, action, sped)
    GSE:UNIT_SPELLCAST_SUCCEEDED(event, unit, action, sped)
end
spellcastWatcher:SetScript("OnEvent", onPlayerSpellcastSucceeded)
