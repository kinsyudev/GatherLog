local Store = require("GatherLog/store")

-- ============================================================================
-- Turns saved gathers into text players can copy out of the game and paste
-- into a spreadsheet or send on: CSV (one row per item per gather) or JSON
-- lines (one object per gather).
--
-- Add-ons can't write anything but Lua-table files (the sandbox has no io;
-- api.File:Write always serializes a table - client x2ui/addons/api), and
-- can't touch the clipboard. So the text goes into a multi-line edit box,
-- the player presses Ctrl+A then Ctrl+C. Long exports are cut into parts
-- that each fit in the box, at row boundaries; every CSV part repeats the
-- header row, so each paste stands on its own.
-- ============================================================================

local Export = {}

Export.CSV_COLUMNS = {
    "character", "date", "time", "kind", "source", "cast", "labor", "proficiency", "proficiency_gain", "proficiency_level",
    "zone", "x", "y", "z", "item_id", "item_name", "count", "grade", "task", "hover",
}

local function str(v)
    if v == nil then return "" end
    return tostring(v)
end

local function csvField(v)
    local s = str(v)
    if string.find(s, '[,"\r\n]') then
        s = '"' .. string.gsub(s, '"', '""') .. '"'
    end
    return s
end

local JSON_ESC = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }

local function jsonString(s)
    s = string.gsub(tostring(s), '[%c"\\]', function(c)
        return JSON_ESC[c] or string.format("\\u%04x", string.byte(c))
    end)
    return '"' .. s .. '"'
end

local function jsonValue(v)
    local t = type(v)
    if v == nil then return "null" end
    if t == "boolean" then return v and "true" or "false" end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "null" end
        if v == math.floor(v) then return string.format("%d", v) end
        return tostring(v)
    end
    if t == "string" then return jsonString(v) end
    return "null"
end

-- Name, points gained and the level after the gather (what the chat line calls
-- "Current proficiency"; gear and buff bonuses are not visible to add-ons).
local function proficiencySummary(rec)
    local names, levels, gain = {}, {}, 0
    for _, p in ipairs(rec.proficiency or {}) do
        table.insert(names, str(p.name))
        table.insert(levels, str(p.total))
        gain = gain + (tonumber(p.gain) or 0)
    end
    if #names == 0 then return "", "", "" end
    return table.concat(names, "+"), gain, table.concat(levels, "+")
end

local function csvRows(who, date, rec, out)
    local pname, pgain, plevel = proficiencySummary(rec)
    for _, it in ipairs(rec.items or {}) do
        local row = {
            who, date, rec.time, rec.kind, rec.source, rec.cast, rec.labor, pname, pgain, plevel,
            rec.zone, rec.x, rec.y, rec.z, it.id, it.name, it.n, it.grade, it.task, rec.hover,
        }
        local cells = {}
        for i = 1, #Export.CSV_COLUMNS do cells[i] = csvField(row[i]) end
        table.insert(out, table.concat(cells, ","))
    end
end

local function jsonLine(who, date, rec)
    local parts = {}
    local function add(k, v) table.insert(parts, jsonString(k) .. ":" .. v) end
    add("character", jsonValue(who))
    add("date", jsonValue(date))
    add("time", jsonValue(rec.time))
    add("epoch", jsonValue(rec.epoch))
    add("kind", jsonValue(rec.kind))
    add("source", jsonValue(rec.source))
    add("hover", jsonValue(rec.hover))
    add("cast", jsonValue(rec.cast))
    add("labor", jsonValue(tonumber(rec.labor)))
    local prof = {}
    for _, p in ipairs(rec.proficiency or {}) do
        table.insert(prof, "{" .. '"id":' .. jsonValue(tonumber(p.id)) .. ',"name":' .. jsonValue(p.name)
            .. ',"gain":' .. jsonValue(tonumber(p.gain)) .. ',"total":' .. jsonValue(tonumber(p.total)) .. "}")
    end
    add("proficiency", "[" .. table.concat(prof, ",") .. "]")
    add("zone", jsonValue(rec.zone))
    add("x", jsonValue(tonumber(rec.x)))
    add("y", jsonValue(tonumber(rec.y)))
    add("z", jsonValue(tonumber(rec.z)))
    local items = {}
    for _, it in ipairs(rec.items or {}) do
        table.insert(items, "{" .. '"id":' .. jsonValue(str(it.id)) .. ',"name":' .. jsonValue(it.name)
            .. ',"count":' .. jsonValue(tonumber(it.n)) .. ',"grade":' .. jsonValue(tonumber(it.grade))
            .. ',"task":' .. jsonValue(tonumber(it.task)) .. "}")
    end
    add("items", "[" .. table.concat(items, ",") .. "]")
    return "{" .. table.concat(parts, ",") .. "}"
end

-- Lines (without header) for the chosen days. days = list of "YYYY-MM-DD".
function Export.Lines(days, format)
    local out = {}
    for _, key in ipairs(days) do
        local d = Store.Day(key)
        local c = Store.Character()
        local who = d.character or (c and c.name) or nil
        for _, rec in ipairs(d.records or {}) do
            if format == "json" then
                table.insert(out, jsonLine(who, key, rec))
            else
                csvRows(who, key, rec, out)
            end
        end
    end
    return out
end

function Export.Header(format)
    if format == "json" then return nil end
    return table.concat(Export.CSV_COLUMNS, ",")
end

-- Cut lines into parts of at most maxChars each (a single over-long line
-- still gets a part of its own). CSV parts each start with the header.
function Export.Paginate(lines, header, maxChars)
    local parts = {}
    local cur, size = {}, 0
    local function start()
        cur, size = {}, 0
        if header ~= nil then
            table.insert(cur, header)
            size = string.len(header) + 1
        end
    end
    start()
    local hasRows = false
    for _, line in ipairs(lines) do
        local len = string.len(line) + 1
        if hasRows and size + len > maxChars then
            table.insert(parts, table.concat(cur, "\n"))
            start()
            hasRows = false
        end
        table.insert(cur, line)
        size = size + len
        hasRows = true
    end
    if hasRows then table.insert(parts, table.concat(cur, "\n")) end
    return parts
end

return Export
