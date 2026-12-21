local api = require("api")
local Store = require("GatherLog/store")
local Tracker = require("GatherLog/tracker")
local ui = require("GatherLog/util/flatui")
local ExportWin = require("GatherLog/exportwin")

-- ============================================================================
-- Today window: gathers per kind and the items they gave, the Export...
-- button, and two toggles (chat messages, raw event log), both off by default. The data itself is in
-- GatherLog/.data/yield_<date>.txt; this is only a quick look.
-- ============================================================================

local Window = {}

local C = ui.COLOR
local W, H = 540, 380
local LINES = 13
local LINE_H = 18

local win = nil
local header = nil
local lines = {}
local chatBtn, rawBtn = nil, nil

local function summary()
    local d = Store.Day(Tracker.Clock().key)
    local kinds, items = {}, {}
    local gathers, labor = 0, 0
    for _, r in ipairs(d.records or {}) do
        gathers = gathers + 1
        labor = labor + (tonumber(r.labor) or 0)
        local k = r.kind or "unknown"
        kinds[k] = (kinds[k] or 0) + 1
        for _, it in ipairs(r.items or {}) do
            local key = k .. "|" .. tostring(it.id)
            local e = items[key]
            if e == nil then
                e = { kind = k, name = it.name or ("Item #" .. tostring(it.id)), n = 0 }
                items[key] = e
            end
            e.n = e.n + (tonumber(it.n) or 0)
        end
    end
    local list = {}
    for _, e in pairs(items) do table.insert(list, e) end
    table.sort(list, function(a, b)
        if a.kind ~= b.kind then return a.kind < b.kind end
        return a.n > b.n
    end)
    return gathers, labor, kinds, list, d.date
end

local function toggleText(label, on)
    return label .. ": " .. (on and "on" or "off")
end

function Window.Refresh()
    if win == nil then return end
    local gathers, labor, kinds, list, date = summary()
    local kindParts = {}
    for k, n in pairs(kinds) do table.insert(kindParts, k .. " " .. n) end
    table.sort(kindParts)
    header:SetText(string.format("%s - %d gathers, %d labor   %s", tostring(date), gathers, labor,
        table.concat(kindParts, ", ")))
    for i = 1, LINES do
        local e = list[i]
        if e == nil then
            lines[i]:SetText(i == 1 and gathers == 0 and "Nothing gathered yet today." or "")
        elseif i == LINES and #list > LINES then
            lines[i]:SetText(string.format("... and %d more (see the yield file)", #list - LINES + 1))
        else
            lines[i]:SetText(string.format("[%s] %s  x%d", e.kind, e.name, e.n))
        end
    end
    local s = Store.Settings()
    chatBtn:SetFlatText(toggleText("Chat messages", s.chat))
    rawBtn:SetFlatText(toggleText("Raw event log", s.raw))
end

function Window.Build()
    if win ~= nil then return win end
    win = ui.Shell("gatherlog_wnd", W, H, "GatherLog - today")
    header = ui.Label(win, "gatherlog_hdr", "", 14, 46, W - 28, 13, C.GOLD, ALIGN.LEFT)
    for i = 1, LINES do
        lines[i] = ui.Label(win, "gatherlog_line" .. i, "", 18, 70 + (i - 1) * LINE_H, W - 36, 12, C.TEXT, ALIGN.LEFT)
    end
    chatBtn = ui.Button(win, "gatherlog_chat", "", 14, H - 40, 200, 26, function()
        local s = Store.Settings()
        s.chat = not s.chat
        Store.SaveSettings()
        Window.Refresh()
    end)
    ui.Button(win, "gatherlog_export_open", "Export...", 222, H - 40, 96, 26, function()
        ExportWin.Toggle()
    end)
    rawBtn = ui.Button(win, "gatherlog_raw", "", W - 214, H - 40, 200, 26, function()
        local s = Store.Settings()
        s.raw = not s.raw
        Store.SaveSettings()
        Store.FlushRaw()
        Window.Refresh()
    end)
    win:Show(false)
    return win
end

function Window.Toggle()
    Window.Build()
    local shown = false
    pcall(function() shown = win:IsVisible() end)
    if shown then
        win:Show(false)
    else
        pcall(ui.RefreshPxGeometry)
        Window.Refresh()
        win:Show(true)
    end
end

function Window.Destroy()
    pcall(ExportWin.Destroy)
    if win ~= nil then
        pcall(function() win:Show(false) end)
        pcall(function() api.Interface:Free(win) end)
        win = nil
        header = nil
        lines = {}
        chatBtn, rawBtn = nil, nil
    end
end

return Window
