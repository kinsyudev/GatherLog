local api = require("api")
local Store = require("GatherLog/store")
local Export = require("GatherLog/export")
local Tracker = require("GatherLog/tracker")
local ui = require("GatherLog/util/flatui")

-- ============================================================================
-- Export window: today's or every day's gathers as CSV or JSON lines in a
-- multi-line edit box (the game's own W_CTRL.CreateMultiLineEdit, as the
-- mail and nation windows use; exposed to add-ons as W_CTRL). Ctrl+A then
-- Ctrl+C copies it - the same way Local_Marks hands out its chat messages.
--
-- An edit box holds a limited amount of text, and the limit isn't
-- documented. So parts start at PART_MAX characters, and if the box hands
-- back less text than it was given, the part size is halved and the export
-- cut again, down to PART_MIN.
-- ============================================================================

local ExportWin = {}

local C = ui.COLOR
local W, H = 640, 470
local PART_MAX = 30000
local PART_MIN = 1500

local win = nil
local edit = nil
local partLbl, msgLbl = nil, nil
local prevBtn, nextBtn = nil, nil
local rangeBtns, formatBtns = {}, {}

local state = { range = "today", format = "csv", parts = {}, page = 1, partMax = PART_MAX }

local function call(obj, method, ...)
    if obj == nil or obj[method] == nil then return false end
    return pcall(obj[method], obj, ...)
end

local function textLen()
    local ok, t = pcall(function() return edit:GetText() end)
    if ok and type(t) == "string" then return string.len(t) end
    return nil
end

local function setTones()
    for k, b in pairs(rangeBtns) do b:SetTone(k == state.range and C.TONE_ON or C.TONE_IDLE) end
    for k, b in pairs(formatBtns) do b:SetTone(k == state.format and C.TONE_ON or C.TONE_IDLE) end
end

local function showPage()
    local n = #state.parts
    local text = state.parts[state.page] or ""
    call(edit, "SetText", text)
    -- Did the box keep all of it? If not, cut smaller parts and start over.
    local got = textLen()
    if got ~= nil and got + 8 < string.len(text) and state.partMax > PART_MIN then
        state.partMax = math.max(PART_MIN, math.floor(state.partMax / 2))
        ExportWin.Rebuild(true)
        return
    end
    prevBtn:Show(n > 1 and state.page > 1)
    nextBtn:Show(n > 1 and state.page < n)
    if n == 0 then
        partLbl:SetText("Nothing to export yet.")
    elseif n == 1 then
        partLbl:SetText("All of it is in the box.")
    else
        partLbl:SetText(string.format("Part %d of %d - copy and paste each part, in order", state.page, n))
    end
    if n > 0 then
        call(edit, "SetFocus")
        call(edit, "SelectAll")
    end
end

function ExportWin.Rebuild(keepPartMax)
    if win == nil then return end
    if not keepPartMax then state.partMax = PART_MAX end
    local days
    if state.range == "all" then days = Store.Days() else days = { Tracker.Clock().key } end
    local lines = Export.Lines(days, state.format)
    state.parts = Export.Paginate(lines, Export.Header(state.format), state.partMax)
    state.page = 1
    local what = state.format == "csv" and (#lines .. " item rows") or (#lines .. " gathers")
    local where = state.range == "all" and (#days .. " day(s)") or "today"
    msgLbl:SetText(what .. " from " .. where .. ".  Click the box, Ctrl+A, Ctrl+C, then paste.")
    setTones()
    showPage()
end

local function choose(field, value)
    state[field] = value
    ExportWin.Rebuild(false)
end

local function makeEdit(parent)
    local e
    if W_CTRL ~= nil and W_CTRL.CreateMultiLineEdit ~= nil then
        local ok, r = pcall(W_CTRL.CreateMultiLineEdit, "gatherlog_export_edit", parent)
        if ok then e = r end
    end
    if e == nil and W_CTRL ~= nil and W_CTRL.CreateEdit ~= nil then
        local ok, r = pcall(W_CTRL.CreateEdit, "gatherlog_export_edit", parent)
        if ok then e = r end
    end
    if e == nil then return nil end
    pcall(function() e:SetExtent(W - 28, H - 170) end)
    pcall(function() e:RemoveAllAnchors() end)
    pcall(function() e:AddAnchor("TOPLEFT", parent, 14, 86) end)
    pcall(function() e:SetMaxTextLength(PART_MAX + 100) end)
    pcall(function() e:Show(true) end)
    return e
end

function ExportWin.Build()
    if win ~= nil then return win end
    win = ui.Shell("gatherlog_export", W, H, "GatherLog - export")

    ui.Label(win, "gatherlog_ex_r", "Days", 14, 50, 40, 12, C.DIM, ALIGN.LEFT)
    rangeBtns.today = ui.Button(win, "gatherlog_ex_today", "Today", 56, 44, 80, 24, function() choose("range", "today") end)
    rangeBtns.all = ui.Button(win, "gatherlog_ex_all", "All days", 140, 44, 80, 24, function() choose("range", "all") end)
    ui.Label(win, "gatherlog_ex_f", "Format", 250, 50, 50, 12, C.DIM, ALIGN.LEFT)
    formatBtns.csv = ui.Button(win, "gatherlog_ex_csv", "CSV (spreadsheet)", 304, 44, 140, 24, function() choose("format", "csv") end)
    formatBtns.json = ui.Button(win, "gatherlog_ex_json", "JSON lines", 448, 44, 100, 24, function() choose("format", "json") end)

    edit = makeEdit(win)

    partLbl = ui.Label(win, "gatherlog_ex_part", "", 14, H - 76, W - 200, 12, C.GOLD, ALIGN.LEFT)
    msgLbl = ui.Label(win, "gatherlog_ex_msg", "", 14, H - 52, W - 28, 11, C.DIM, ALIGN.LEFT)
    prevBtn = ui.Button(win, "gatherlog_ex_prev", "< Prev", W - 176, H - 82, 78, 24, function()
        if state.page > 1 then state.page = state.page - 1; showPage() end
    end)
    nextBtn = ui.Button(win, "gatherlog_ex_next", "Next >", W - 92, H - 82, 78, 24, function()
        if state.page < #state.parts then state.page = state.page + 1; showPage() end
    end)
    if edit == nil then
        api.Log:Err("[GatherLog] this client has no text box add-ons can use - export isn't available")
    end
    win:Show(false)
    return win
end

function ExportWin.Toggle()
    ExportWin.Build()
    local shown = false
    pcall(function() shown = win:IsVisible() end)
    if shown then
        win:Show(false)
    else
        pcall(ui.RefreshPxGeometry)
        win:Show(true)
        ExportWin.Rebuild(false)
    end
end

function ExportWin.Destroy()
    if win ~= nil then
        pcall(function() win:Show(false) end)
        pcall(function() api.Interface:Free(win) end)
        win, edit, partLbl, msgLbl, prevBtn, nextBtn = nil, nil, nil, nil, nil, nil
        rangeBtns, formatBtns = {}, {}
    end
end

return ExportWin
