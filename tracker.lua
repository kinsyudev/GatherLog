local api = require("api")
local Store = require("GatherLog/store")

-- ============================================================================
-- Turns the client's item / labor / proficiency events into one record per
-- gather.
--
-- Event arguments, checked against the client's own handlers (current as of
-- the 2026-12-20 client):
--   ADDED_ITEM(itemLinkText, itemCount, itemTaskType, tradeOtherName)
--       globalui/chat/chat_msg_event  (2026-11-23)
--   LABORPOWER_CHANGED(diff, laborPower)               same file
--   ACTABILITY_EXPERT_CHANGED(actabilityId, name, diff, final)   same file
--   SPELLCAST_START(spellName, castingTime, caster, castingUseable)
--   SPELLCAST_SUCCEEDED(caster) / SPELLCAST_STOP(caster)
--       x2ui/components/bar (unchanged since 2024)
--   DRAW_DOODAD_TOOLTIP(info)  info.name = the doodad under the mouse
--       x2ui/interaction/interaction (unchanged since 2024)
-- None of them is on the addon sandbox's blocked list (x2ui/addons/sandbox,
-- 2026-12-04: HOUSE_TAX_INFO, UNIT_ENTERED_SIGHT, UNIT_LEAVED_SIGHT,
-- UNIT_NAME_CHANGED).
--
-- itemTaskType numbers were checked against the client's own list of item
-- tasks (December 2026). The ones a gather can arrive with:
--    9 loot                       17 doodad-interaction
--   10 loot-all                   33 316-autoloot-doodad-item
--   41 skill-effect-gain-item     42 skill-effect-gain-item-with-pos
-- (AAEmu's enum is off by one from 18 up for this client - don't use it.)
--
-- A gather is everything that follows one finished cast, until the next cast
-- finishes or nothing related happens for IDLE_MS: the items, the labor spent
-- and the proficiency gained. With haste a harvest takes under half a second
-- and the next one starts about a second later, so waiting for a quiet moment
-- alone would merge a whole row of crops into one gather. It is kept
-- only if it produced items and cost labor or gave proficiency. Mob loot
-- has neither, so it is left out of the records (it is still in the raw
-- log). The exception is a tree struck by lightning: it is looted like a
-- mob, without a cast or labor, and is kept because of what it gives.
-- ============================================================================

local Tracker = {}

local IDLE_MS = 2000          -- close a gather this long after its last event
local CAST_WINDOW_MS = 8000   -- a cast this recent counts as the gather's action
local TOOLTIP_WINDOW_MS = 15000
local MAX_HOVERS = 10
local SAME_GATHER_MS = 500    -- events this close together are the same gather's
local REPLANT_MS = 150
local REPLANT_TASK = 39       -- "consume": an item used up by a skill

Tracker.TASK_NAMES = {
    [9] = "loot", [10] = "loot-all", [17] = "doodad-interaction",
    [33] = "autoloot-doodad-item", [41] = "skill-effect-gain-item",
    [42] = "skill-effect-gain-item-with-pos",
}
local GATHER_TASKS = { [9] = true, [10] = true, [17] = true, [33] = true, [41] = true, [42] = true }

local now = 0               -- ui msec, advanced from OnUpdate
local seq = 0
local pending = nil
local lastCast = nil        -- { name, at, ms, hover }
local hovers = {}           -- { name, at }, the last few objects hovered, newest last
local lastTooltipRawName = nil
local onRecord = nil        -- callback(rec)

-- ---------------------------------------------------------------- clock

local function uiMsec()
    local ok, t = pcall(function() return api.Time:GetUiMsec() end)
    if ok and tonumber(t) ~= nil then return tonumber(t) end
    return now
end

-- Local wall clock. GetLocalTime is passed straight back into TimeToDate
-- (the chat timestamp does the same) so no precision is lost on the way.
function Tracker.Clock()
    local c = { key = "unknown", hms = "", raw = "" }
    pcall(function()
        local t = api.Time:GetLocalTime()
        c.raw = (type(t) == "number") and string.format("%.0f", t) or tostring(t)
        local d = api.Time:TimeToDate(t)
        if type(d) == "table" and d.year ~= nil then
            c.key = string.format("%04d-%02d-%02d", d.year, d.month, d.day)
            c.hms = string.format("%02d:%02d:%02d", d.hour, d.minute, d.second)
        end
    end)
    return c
end

-- ---------------------------------------------------------------- helpers

local function itemIdFromLink(link)
    if type(link) ~= "string" then return nil end
    return string.match(link, "|i(%d+),")
end

local function gradeFromLink(link)
    if type(link) ~= "string" then return nil end
    return tonumber(string.match(link, "|i%d+,(%d+),"))
end

local function itemName(id)
    local ok, info = pcall(function() return api.Item:GetItemInfoByType(tonumber(id)) end)
    if ok and type(info) == "table" and type(info.name) == "string" then return info.name end
    return nil
end

local function r1(v)
    v = tonumber(v)
    if v == nil then return nil end
    return string.format("%.1f", v)
end

local function position()
    local pos = {}
    pcall(function()
        local x, y, z = api.Unit:UnitWorldPosition("player")
        if type(x) == "table" then x, y, z = x.x or x[1], x.y or x[2], x.z or x[3] end
        pos.x, pos.y, pos.z = r1(x), r1(y), r1(z)
    end)
    pcall(function()
        local zg = api.Unit:GetCurrentZoneGroup()
        if zg ~= nil then pos.zone = tonumber(zg) or tostring(zg) end
    end)
    return pos
end

-- Shallow copy of an event argument, so tables (tooltip info) land in the
-- raw log with their simple fields.
local LUA_KEYWORDS = {}
for w in string.gmatch("and break do else elseif end false for function if in local nil not or "
        .. "repeat return then true until while", "%a+") do LUA_KEYWORDS[w] = true end

local function rawArg(v)
    if type(v) ~= "table" then
        if type(v) == "number" or type(v) == "string" or type(v) == "boolean" then return v end
        return tostring(v)
    end
    local out = {}
    for k, x in pairs(v) do
        local tk = type(x)
        if tk == "number" or tk == "string" or tk == "boolean" then
            -- the client's serializer writes a keyword key bare (`end = 1`), which
            -- can't be read back, so rename those
            local key = tostring(k)
            if LUA_KEYWORDS[key] then key = key .. "_" end
            out[key] = x
        end
    end
    return out
end

-- The sandbox has no select(), so the seven event arguments are named.
local function logRaw(event, a1, a2, a3, a4, a5, a6, a7)
    if not Store.Settings().raw then return end
    local c = Tracker.Clock()
    local e = { ev = event, t = c.hms, ms = string.format("%.0f", uiMsec()), args = {} }
    local args = { a1, a2, a3, a4, a5, a6, a7 }
    local n = 7
    while n > 0 and args[n] == nil do n = n - 1 end   -- drop the trailing padding nils
    for i = 1, n do e.args[i] = rawArg(args[i]) end
    e.nargs = n
    Store.Raw(c.key, e)
end

-- ---------------------------------------------------------------- classify

local ACT_KIND = {
    farming = "crop", husbandry = "livestock", gathering = "plant",
    mining = "ore", logging = "tree", fishing = "fish",
}

local function isThunderstruck(name)
    return string.find(string.lower(name or ""), "thunderstruck", 1, true) ~= nil
end

function Tracker.Classify(rec)
    local src = string.lower(rec.source or "")
    -- The vein in a farmhouse, which gives far more than a wild one.
    if string.lower(rec.cast or "") == "collect mineral vein" then return "house ore" end
    if string.find(src, "bundle") then return "bundle" end
    -- A sown seedbed is called "<crop> Field" (a wild plant isn't).
    if string.find(src, "seedbed") or string.find(src, "seed bed") or string.find(src, " field$") then
        return "seedbed"
    end
    for _, a in ipairs(rec.proficiency or {}) do
        local k = ACT_KIND[string.lower(a.name or "")]
        if k ~= nil then return k end
    end
    local cast = string.lower(rec.cast or "")
    if string.find(cast, "min") then return "ore" end
    if string.find(cast, "log") or string.find(cast, "chop") or string.find(cast, "fell") then return "tree" end
    if string.find(cast, "gather") then return "plant" end
    if string.find(cast, "harvest") then return "crop" end
    -- An instant harvest has no cast, and at a proficiency cap no proficiency
    -- either, so go by what was replanted or what came out.
    if string.find(src, "sapling") then return "tree" end
    for _, it in ipairs(rec.items or {}) do
        local n = string.lower(it.name or "")
        if n == "log" or isThunderstruck(n) then return "tree" end
        if string.find(n, " ore$") then return "ore" end
    end
    if string.find(src, "seed") then return "crop" end
    return "unknown"
end

-- ---------------------------------------------------------------- gather

-- The interact key takes the nearest object, not the one under the mouse, so
-- the hovered name alone can be anything around you (a water barrel, a
-- neighbour's cow). The source is only filled in when something backs it up:
--   1. the seed or sapling used up to replant it. An instant harvest (enough
--      haste) has no cast, so this is all there is to go by;
--   2. the cast names it: "Harvest & Replant Oat Seed Bundle";
--   3. the cast names what you collect, "Collect Mineral Vein": the hovered
--      object with that in its name adds the rank, "Mineral Vein Rank 3";
--   4. a recently hovered object shares a word with an item you got:
--      "Narcissus Field" and Narcissus, "Iron Vein" and Iron Ore;
--   5. you got logs and hovered one kind of tree.
-- Otherwise it stays empty. The hovered name is kept as `hover` either way.

local function sourceFromCast(cast)
    if cast == nil then return nil end
    local s = string.match(cast, "Replant (.+)$")
    if s ~= nil then return s end
    return string.match(cast, "^%a+ (.*[Bb]undle.*)$")
end

local function sourceFromCollect(cast, seen)
    local what = string.match(cast or "", "^Collect (.+)$")
    if what == nil then return nil end
    for i = #seen, 1, -1 do   -- newest first
        if string.find(string.lower(seen[i].name), string.lower(what), 1, true) then return seen[i].name end
    end
    return what
end

local function words(name)
    local out = {}
    for w in string.gmatch(string.lower(name or ""), "%a+") do
        w = string.gsub(w, "s$", "")
        if string.len(w) >= 3 then out[w] = true end
    end
    return out
end

-- One name for all of a plant's stages, and for its seed: "Mature Oat Bundle"
-- and "Small Oat Seed Bundle" are an "Oat Seed Bundle", "Fruited Beech Tree"
-- and "Beech Sapling" a "Beech Tree".
local STAGES = { small = true, young = true, mature = true, fruited = true, dying = true }

local function plantName(name)
    local first, rest = string.match(name, "^(%a+) (.+)$")
    if first ~= nil and STAGES[string.lower(first)] then name = rest end
    local plant = string.match(name, "^(.+) Bundle$")
    if plant ~= nil and not string.find(plant, "Seed$") then return plant .. " Seed Bundle" end
    plant = string.match(name, "^(.+) Sapling$")
    if plant ~= nil then return plant .. " Tree" end
    return name
end

-- A bundle gives a pile of its crop plus one Bait Worm (every one of the 258
-- checked did, and no seedbed), so it isn't mixed up with a seedbed of the
-- same crop next to it.
local BAIT_WORM = "27142"
local BUNDLE_MIN = 10

local function bundleCrop(items)
    local crop, worm = nil, false
    for _, it in ipairs(items) do
        if it.id == BAIT_WORM then worm = true
        elseif it.n >= BUNDLE_MIN and crop == nil then crop = it end
    end
    if worm then return crop end
    return nil
end

local bundleOf = {}   -- crop's item id -> its bundle, for when nothing was hovered

local function sharesWord(name, got)
    for w in pairs(words(name)) do
        if got[w] then return true end
    end
    return false
end

local function sourceFromHover(items, seen)
    local crop = bundleCrop(items)
    if crop ~= nil then
        local got = words(crop.name)
        for i = #seen, 1, -1 do   -- newest first
            if string.find(seen[i].name, "Bundle$") and sharesWord(seen[i].name, got) then
                return plantName(seen[i].name)
            end
        end
        if bundleOf[crop.id] ~= nil then return bundleOf[crop.id] end
    end

    local got, logs = {}, false
    for _, it in ipairs(items) do
        for w in pairs(words(it.name)) do got[w] = true end
        if it.name == "Log" then logs = true end
    end
    for i = #seen, 1, -1 do
        local name = seen[i].name
        if not string.find(name, "Bundle$") and sharesWord(name, got) then return name end
    end
    -- Every tree gives plain logs, so only go by the hovered tree if you
    -- hovered no other kind of tree.
    if logs then
        local tree = nil
        for _, h in ipairs(seen) do
            if string.find(h.name, " Tree$") and not isThunderstruck(h.name) then
                local name = plantName(h.name)
                if tree ~= nil and tree ~= name then return nil end
                tree = name
            end
        end
        return tree
    end
    return nil
end

local function hovered(t)
    local last = hovers[#hovers]
    if last ~= nil and t - last.at <= TOOLTIP_WINDOW_MS then return last.name end
    return nil
end

local function recentHovers(t)
    local out = {}
    for _, h in ipairs(hovers) do
        if t - h.at <= TOOLTIP_WINDOW_MS then table.insert(out, h) end
    end
    return out
end

local function touch()
    local t = uiMsec()
    if pending == nil then
        -- when and where it happened, not when it was closed
        pending = { items = {}, labor = 0, proficiency = {}, tasks = {}, clock = Tracker.Clock(), pos = position() }
        if lastCast ~= nil and t - lastCast.at <= CAST_WINDOW_MS then
            pending.cast = lastCast.name
            pending.castMs = lastCast.ms
            pending.hover = lastCast.hover
            lastCast = nil   -- one cast belongs to one gather
        else
            pending.hover = hovered(t)
        end
        pending.seen = recentHovers(t)
    end
    pending.last = t
    return pending
end

local function finish()
    local p = pending
    pending = nil
    if p == nil or #p.items == 0 then return end
    -- Gathering costs labor (and usually gives proficiency); looting a mob doesn't.
    if p.labor <= 0 and #p.proficiency == 0 and not p.struck then return end

    local c, pos = p.clock, p.pos
    seq = seq + 1
    local rec = {
        seq = seq,
        addon = Tracker.version,   -- 1.0.0 didn't save thunderstruck trees, so the version matters later
        time = c.hms,
        epoch = c.raw,
        kind = "unknown",
        source = p.replant or sourceFromCast(p.cast) or sourceFromCollect(p.cast, p.seen) or sourceFromHover(p.items, p.seen)
            or (p.struck and "Thunderstruck Tree" or nil),
        hover = p.hover,
        cast = p.cast,
        castMs = p.castMs,
        labor = p.labor,
        proficiency = p.proficiency,
        tasks = p.tasks,
        items = p.items,
        zone = pos.zone,
        x = pos.x, y = pos.y, z = pos.z,
    }
    rec.kind = Tracker.Classify(rec)
    if rec.kind == "bundle" then
        local crop = bundleCrop(rec.items)
        if crop ~= nil then bundleOf[crop.id] = rec.source end
    end
    Store.AddRecord(c.key, rec)
    if onRecord ~= nil then pcall(onRecord, rec) end
end

-- ---------------------------------------------------------------- events

Tracker.EVENTS = {
    "ADDED_ITEM", "LABORPOWER_CHANGED", "ACTABILITY_EXPERT_CHANGED",
    "SPELLCAST_START", "SPELLCAST_SUCCEEDED", "SPELLCAST_STOP",
    "DRAW_DOODAD_TOOLTIP", "REMOVED_ITEM",
    -- raw log only, to learn more about gathering on this server:
    "INTERACTION_START", "INTERACTION_END", "DOODAD_PHASE_MSG", "CHAT_MSG_DOODAD",
    "ITEM_ACQUISITION_BY_LOOT", "LOOT_BAG_CLOSE",
}

local handlers = {}

function handlers.ADDED_ITEM(link, count, task)
    task = tonumber(task)
    if task == nil or not GATHER_TASKS[task] then return end
    local id = itemIdFromLink(link)
    if id == nil then return end
    local name = itemName(id)
    local struck = isThunderstruck(name)
    if struck and pending ~= nil and pending.labor > 0 then finish() end   -- not from the tree cut just before
    local p = touch()
    if struck then
        p.struck = true
        p.cast, p.castMs = nil, nil   -- looted, so an earlier cast has nothing to do with it
    end
    table.insert(p.items, {
        id = id,
        name = name,
        n = tonumber(count) or 1,
        grade = gradeFromLink(link),
        task = task,
    })
    p.tasks[Tracker.TASK_NAMES[task] or tostring(task)] = true
end

function handlers.LABORPOWER_CHANGED(diff)
    diff = tonumber(diff)
    if diff == nil or diff >= 0 then return end
    -- Labor comes once, before the items, so labor after them is a new gather
    -- (one without a cast; a cast has already closed the last gather).
    if pending ~= nil and #pending.items > 0
        and (pending.labor > 0 or pending.struck or uiMsec() - pending.last > SAME_GATHER_MS) then finish() end
    local p = touch()
    p.labor = p.labor + (-diff)
end

-- "Used: [Cedar Sapling]" comes with the harvest's items, just before or just
-- after them. Anything else used up (a labor potion) comes at its own time.
function handlers.REMOVED_ITEM(link, count, reason, task)
    if reason ~= "consume" or tonumber(task) ~= REPLANT_TASK then return end
    local p = pending
    if p == nil or p.labor <= 0 or p.replant ~= nil or uiMsec() - p.last > REPLANT_MS then return end
    local id = itemIdFromLink(link)
    local name = id ~= nil and itemName(id) or nil
    if name ~= nil then p.replant = plantName(name) end
end

function handlers.ACTABILITY_EXPERT_CHANGED(id, name, diff, final)
    local p = touch()
    table.insert(p.proficiency, {
        id = tonumber(id), name = name, gain = tonumber(diff), total = tonumber(final),
    })
end

function handlers.SPELLCAST_START(name, castTime, caster)
    if caster ~= "player" then return end
    local t = uiMsec()
    lastCast = { name = name, at = t, ms = tonumber(castTime), hover = hovered(t) }
end

function handlers.SPELLCAST_SUCCEEDED(caster)
    if caster ~= "player" then return end
    finish()   -- whatever comes now belongs to this cast
    if lastCast ~= nil then lastCast.at = uiMsec() end
end

function handlers.DRAW_DOODAD_TOOLTIP(info)
    if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
        local last = hovers[#hovers]
        if last ~= nil and last.name == info.name then
            last.at = uiMsec()
        else
            table.insert(hovers, { name = info.name, at = uiMsec() })
            if #hovers > MAX_HOVERS then table.remove(hovers, 1) end
        end
    end
end

local rawWarned = false   -- one chat line per load, not one per event

function Tracker.OnEvent(event, a1, a2, a3, a4, a5, a6, a7)
    -- The tooltip fires every frame you hover a doodad; only log name changes.
    local logIt = true
    if event == "DRAW_DOODAD_TOOLTIP" then
        local nm = type(a1) == "table" and a1.name or nil
        logIt = (nm ~= lastTooltipRawName)
        lastTooltipRawName = nm
    end
    -- A raw-log problem must never cost a gather, so it can't stop the handler.
    local rawOk, rawErr = true, nil
    if logIt then rawOk, rawErr = pcall(logRaw, event, a1, a2, a3, a4, a5, a6, a7) end
    local h = handlers[event]
    if h ~= nil then h(a1, a2, a3, a4, a5, a6, a7) end
    if not rawOk and not rawWarned then
        rawWarned = true
        api.Log:Err("[GatherLog] raw log: " .. tostring(rawErr))
    end
end

local sinceFlush = 0
function Tracker.OnUpdate(dt)
    now = now + (tonumber(dt) or 0)
    if pending ~= nil and uiMsec() - pending.last >= IDLE_MS then finish() end
    sinceFlush = sinceFlush + (tonumber(dt) or 0)
    if sinceFlush >= 5000 then
        sinceFlush = 0
        Store.FlushRaw()
    end
end

function Tracker.Shutdown()
    pcall(finish)
    pcall(Store.FlushRaw)
end

function Tracker.SetOnRecord(fn) onRecord = fn end

return Tracker
