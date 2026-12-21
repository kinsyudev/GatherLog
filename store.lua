local api = require("api")

-- ============================================================================
-- GatherLog storage: one file per day in GatherLog/.data/.
--
--   yield_<Character>_YYYY-MM-DD.txt
--                                 { version, date, character, records = {...} }
--   yield_<Character>_YYYY-MM-DD_backup.txt   same, written second (File:Write truncates
--                                 before writing, so a crash mid-save can
--                                 empty one file; the other survives)
--   raw_<Character>_YYYY-MM-DD.txt  raw event log (only while it's switched on)
--   settings.txt                  window toggles
--   index_<Character>.txt         { days = { "2026-12-21", ... } } - the add-on
--                                 can't list a folder, so it keeps its own list
--                                 of day files for "Export all days"
--
-- How File:Write behaves, from the client's own api.lua (game_pak,
-- x2ui/addons/api.alb of 2026-12-12): it io.open()s baseDir/path with "w"
-- and writes serializeTable(tbl). It can't create folders, so .data ships
-- with the addon. Numbers go through tostring() and this client's Lua uses
-- 4-byte floats, so anything that needs more than ~7 digits (item ids,
-- timestamps) is stored as a string.
-- ============================================================================

local Store = {}

local DIR = "GatherLog/.data/"
local RAW_MAX = 4000

local day = nil          -- { stem = "Name_2026-12-21", data = {...} }
local raw = nil          -- { key = ..., data = { events = {...} }, dirty = bool }
local settings = nil
local saveWarned = false

local function tryRead(path)
    local ok, t = pcall(function() return api.File:Read(path) end)
    if ok and type(t) == "table" then return t end
    return nil
end

local function write(path, tbl)
    local ok, err = pcall(function() api.File:Write(path, tbl) end)
    if not ok and not saveWarned then
        saveWarned = true
        api.Log:Err("[GatherLog] could not save to " .. DIR .. " - is the GatherLog/.data folder missing? ("
            .. tostring(err) .. ")")
    end
    return ok
end

-- ---------------------------------------------------------------- settings

function Store.Settings()
    if settings == nil then
        settings = tryRead(DIR .. "settings.txt") or {}
        -- Raw event log is for checking the add-on itself; off unless switched on.
        if settings.raw == nil then settings.raw = false end
        if settings.chat == nil then settings.chat = false end
    end
    return settings
end

function Store.SaveSettings()
    write(DIR .. "settings.txt", Store.Settings())
end

-- ---------------------------------------------------------------- character
-- The character's name goes into every file name and file, so players can
-- send their .txt files and they never clash or get mixed up.

local character = nil    -- { name = "Real Name", file = "Real_Name" }

function Store.Character()
    if character == nil then
        local ok, name = pcall(function() return api.Unit:UnitName("player") end)
        if ok and type(name) == "string" and name ~= "" then
            local file = string.gsub(name, "[^%w_%-]", "_")
            character = { name = name, file = file }
        end
    end
    return character
end

local function stem(key)
    local c = Store.Character()
    if c == nil then return key end
    return c.file .. "_" .. key
end

-- ---------------------------------------------------------------- records

local function yieldPath(st) return DIR .. "yield_" .. st .. ".txt" end
local function backupPath(st) return DIR .. "yield_" .. st .. "_backup.txt" end

local function validDay(t)
    return type(t) == "table" and type(t.records) == "table"
end

local function openDay(key)
    local st = stem(key)
    if day ~= nil and day.stem == st then return day end
    local t = tryRead(yieldPath(st))
    if not validDay(t) then t = tryRead(backupPath(st)) end
    if not validDay(t) then
        local c = Store.Character()
        t = { version = 1, date = key, character = c and c.name or nil, records = {} }
    end
    day = { stem = st, data = t }
    return day
end

function Store.Day(key)
    return openDay(key).data
end

local index = nil        -- { path = ..., data = { days = {...} } }

local function loadIndex()
    local c = Store.Character()
    local path = DIR .. (c and ("index_" .. c.file .. ".txt") or "index.txt")
    if index == nil or index.path ~= path then
        local t = tryRead(path)
        if type(t) ~= "table" or type(t.days) ~= "table" then t = { days = {} } end
        index = { path = path, data = t }
    end
    return index
end

local function remember(key)
    local idx = loadIndex()
    for _, k in ipairs(idx.data.days) do
        if k == key then return end
    end
    table.insert(idx.data.days, key)
    table.sort(idx.data.days)
    write(idx.path, idx.data)
end

-- Every day that has a yield file, oldest first.
function Store.Days()
    local out = {}
    for _, k in ipairs(loadIndex().data.days) do table.insert(out, k) end
    return out
end

function Store.AddRecord(key, rec)
    remember(key)
    local d = openDay(key)
    table.insert(d.data.records, rec)
    local okM = write(yieldPath(d.stem), d.data)
    local okB = write(backupPath(d.stem), d.data)
    return okM or okB
end

-- ---------------------------------------------------------------- raw log

function Store.FlushRaw()
    if raw == nil or not raw.dirty then return end
    raw.dirty = false
    write(DIR .. "raw_" .. raw.key .. ".txt", raw.data)
end

local function openRaw(key)
    local st = stem(key)
    if raw ~= nil and raw.key == st then return raw end
    Store.FlushRaw()
    local t = tryRead(DIR .. "raw_" .. st .. ".txt")
    if type(t) ~= "table" or type(t.events) ~= "table" then
        t = { version = 1, date = key, events = {} }
    end
    raw = { key = st, data = t, dirty = false }
    return raw
end

function Store.Raw(key, entry)
    local r = openRaw(key)
    local ev = r.data.events
    table.insert(ev, entry)
    while #ev > RAW_MAX do table.remove(ev, 1) end
    r.dirty = true
end

return Store
