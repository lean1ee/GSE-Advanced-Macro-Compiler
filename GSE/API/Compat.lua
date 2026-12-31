local _, GSE = ...

local type = type
local tonumber = tonumber

local issecretvalue = _G.issecretvalue
local canaccessvalue = _G.canaccessvalue
local canaccesstable = _G.canaccesstable
local scrubsecretvalues = _G.scrubsecretvalues

local Compat = {}
GSE.Compat = Compat

--- Returns true when val is a Midnight / WoW Forever secret value.
function Compat.IsSecret(val)
    return issecretvalue ~= nil and issecretvalue(val) and true or false
end

--- Returns true when val can be safely inspected, compared, or operated on.
function Compat.IsValueAccessible(val)
    if issecretvalue ~= nil and issecretvalue(val) then
        return false
    end
    if canaccessvalue ~= nil and not canaccessvalue(val) then
        return false
    end
    return true
end

--- Returns true when tbl is a table whose contents can be safely read.
function Compat.IsTableAccessible(tbl)
    if type(tbl) ~= "table" then
        return false
    end
    if not Compat.IsValueAccessible(tbl) then
        return false
    end
    if canaccesstable ~= nil and not canaccesstable(tbl) then
        return false
    end
    return true
end

--- Returns val if accessible, or nil when val is secret/inaccessible.
function Compat.ScrubValue(val)
    if not Compat.IsValueAccessible(val) then
        if scrubsecretvalues ~= nil then
            local scrubbed = scrubsecretvalues(val)
            if Compat.IsValueAccessible(scrubbed) then
                return scrubbed
            end
        end
        return nil
    end
    return val
end

--- Safely coerces val to a boolean; returns default when secret or nil.
function Compat.SafeBoolean(val, default)
    if Compat.IsValueAccessible(val) and val ~= nil then
        return not not val
    end
    return default
end

--- Safely coerces val to a number; returns default when secret or non-numeric.
function Compat.SafeNumber(val, default)
    if Compat.IsValueAccessible(val) then
        local n = tonumber(val)
        if n ~= nil then
            return n
        end
    end
    return default
end

--- Returns val when it is an accessible string, else default.
function Compat.SafeString(val, default)
    if Compat.IsValueAccessible(val) and type(val) == "string" then
        return val
    end
    return default
end

--- Safely compares a and b; returns false if either value is secret/inaccessible.
function Compat.SafeEqual(a, b)
    if not Compat.IsValueAccessible(a) or not Compat.IsValueAccessible(b) then
        return false
    end
    return a == b
end
