local api = require("api")

-- The flat dark toolkit TrackThatPlease and BetterBars use: CreateEmptyWindow
-- shells painted from colour drawables instead of the game's window chrome, so
-- the addon looks identical whatever in-game UI skin the player has selected.
local FlatUI = {}

FlatUI.COLOR = {
    OUTLINE   = {0, 0, 0, 0.96},
    BODY      = {0.06, 0.06, 0.068, 0.96},
    HEADER    = {0.09, 0.09, 0.11, 0.98},
    PANEL     = {0.045, 0.045, 0.052, 0.84},
    ACCENT    = {0, 0.75, 0.75, 0.85},
    GOLD      = {1, 0.84, 0, 1},
    TEXT      = {0.88, 0.90, 0.93, 1},
    DIM       = {0.62, 0.66, 0.72, 1},
    RED       = {0.90, 0.40, 0.36, 1},
    TONE_IDLE = {0.14, 0.14, 0.16, 0.95},
    TONE_ON   = {0.12, 0.28, 0.15, 0.95},
    TONE_WARN = {0.38, 0.12, 0.12, 0.95},
    FIELD     = {0.10, 0.10, 0.12, 1},
    POPUP     = {0.08, 0.08, 0.095, 1},
    HOVER     = {0.17, 0.17, 0.20, 1},
}

---------------------------------------------------------------------------
-- device pixels
---------------------------------------------------------------------------

local function uiScaleOrOne()
    local ok, scale = pcall(function() return api.Interface:GetUIScale() end)
    if not ok or type(scale) ~= "number" or scale <= 0 then return 1 end
    return scale
end

-- Fix a size in DEVICE pixels. A thin line built from a colour drawable must
-- not scale: at 85% a 1-unit line is 0.85 device pixels and rasterises to
-- nothing along part of its length. Read live on every use - the scale is not
-- readable while addons load.
function FlatUI.Px(n)
    return n / uiScaleOrOne()
end

local Px = FlatUI.Px

local pxRefreshers = {}
local lastPxScale = 0

-- Everything built at load time is provisional (the scale still reads 1 then),
-- so each construct registers a refresher and the window re-runs them when it
-- is shown and the scale has changed.
function FlatUI.RegisterPxRefresher(fn)
    table.insert(pxRefreshers, fn)
    pcall(fn)
end

function FlatUI.RefreshPxGeometry()
    local scale = uiScaleOrOne()
    if scale == lastPxScale then return end
    lastPxScale = scale
    for _, fn in ipairs(pxRefreshers) do
        pcall(fn)
    end
end

-- The commonest shape: a fill one device pixel inside its parent, so the
-- parent's border drawable reads as a one-pixel ring.
function FlatUI.RegisterPxInset(fill, parent)
    FlatUI.RegisterPxRefresher(function()
        local b = Px(1)
        fill:RemoveAllAnchors()
        fill:AddAnchor("TOPLEFT", parent, b, b)
        fill:AddAnchor("BOTTOMRIGHT", parent, -b, -b)
    end)
end

local RegisterPxInset = FlatUI.RegisterPxInset
local RegisterPxRefresher = FlatUI.RegisterPxRefresher

---------------------------------------------------------------------------
-- primitives
---------------------------------------------------------------------------

local function setStyle(widget, size, align, color)
    if widget == nil or widget.style == nil then return end
    pcall(function()
        widget.style:SetFontSize(size)
        widget.style:SetAlign(align)
        widget.style:SetShadow(false)
        widget.style:SetColor(color[1], color[2], color[3], color[4] or 1)
    end)
end

FlatUI.SetStyle = setStyle

function FlatUI.Label(parent, id, text, x, y, w, size, color, align)
    local l = parent:CreateChildWidget("label", id, 0, true)
    l:SetExtent(w or 120, 16)
    l:AddAnchor("TOPLEFT", parent, x, y)
    l:SetText(text or "")
    setStyle(l, size or 13, align or ALIGN.LEFT, color or FlatUI.COLOR.TEXT)
    return l
end

-- Border + fill ring, the shape every flat control is built from.
function FlatUI.Ring(widget, fillColor, layer)
    layer = layer or "background"
    local border = widget:CreateColorDrawable(0, 0, 0, 0.92, layer)
    border:AddAnchor("TOPLEFT", widget, 0, 0)
    border:AddAnchor("BOTTOMRIGHT", widget, 0, 0)
    local fill = widget:CreateColorDrawable(fillColor[1], fillColor[2], fillColor[3],
        fillColor[4] or 1, layer)
    fill:AddAnchor("TOPLEFT", widget, 1, 1)
    fill:AddAnchor("BOTTOMRIGHT", widget, -1, -1)
    RegisterPxInset(fill, widget)
    return fill, border
end

-- A small triangle built from stacked one-pixel rows. No font glyph, so it
-- renders identically on every UI skin. dir is "up" or "down".
function FlatUI.Arrow(parent, rightInset, dir)
    local rows = {}
    local widths = {9, 7, 5, 3, 1}
    for i, w in ipairs(widths) do
        local step = (dir == "up") and (#widths - i + 1) or i
        local row = parent:CreateColorDrawable(0.62, 0.66, 0.72, 1, "overlay")
        row:SetExtent(w, 1)
        row:AddAnchor("RIGHT", parent, -rightInset - (9 - w) / 2, -2 + step)
        rows[i] = {row = row, w = w, step = step}
    end
    RegisterPxRefresher(function()
        for _, e in ipairs(rows) do
            e.row:SetExtent(Px(e.w), Px(1))
            e.row:RemoveAllAnchors()
            e.row:AddAnchor("RIGHT", parent, -rightInset - Px((9 - e.w) / 2), Px(-2 + e.step))
        end
    end)
    local out = {}
    for i, e in ipairs(rows) do out[i] = e.row end
    return out
end

---------------------------------------------------------------------------
-- window shell
---------------------------------------------------------------------------

local HEADER_H = 34

-- CreateEmptyWindow + outline / body / header / accent, drag and close wired by
-- hand. Returns the window; the caller anchors its content off it.
function FlatUI.Shell(id, w, h, title, onClose)
    local C = FlatUI.COLOR
    local win = api.Interface:CreateEmptyWindow(id, "UIParent")
    win:SetExtent(w, h)
    win:AddAnchor("CENTER", "UIParent", "CENTER", 0, 0)

    local outline = win:CreateColorDrawable(C.OUTLINE[1], C.OUTLINE[2], C.OUTLINE[3], C.OUTLINE[4], "background")
    outline:AddAnchor("TOPLEFT", win, 0, 0)
    outline:AddAnchor("BOTTOMRIGHT", win, 0, 0)

    local bodyFill = win:CreateColorDrawable(C.BODY[1], C.BODY[2], C.BODY[3], C.BODY[4], "background")
    bodyFill:AddAnchor("TOPLEFT", win, 1, 1)
    bodyFill:AddAnchor("BOTTOMRIGHT", win, -1, -1)
    RegisterPxInset(bodyFill, win)

    local header = win:CreateColorDrawable(C.HEADER[1], C.HEADER[2], C.HEADER[3], C.HEADER[4], "background")
    header:SetExtent(w - 2, HEADER_H)
    header:AddAnchor("TOPLEFT", win, 1, 1)

    local accent = win:CreateColorDrawable(C.ACCENT[1], C.ACCENT[2], C.ACCENT[3], C.ACCENT[4], "background")
    accent:SetExtent(4, HEADER_H)
    accent:AddAnchor("TOPLEFT", win, 1, 1)

    RegisterPxRefresher(function()
        local b = Px(1)
        header:SetExtent(w - 2 * b, HEADER_H)
        header:RemoveAllAnchors()
        header:AddAnchor("TOPLEFT", win, b, b)
        accent:RemoveAllAnchors()
        accent:AddAnchor("TOPLEFT", win, b, b)
    end)

    local titleLabel = win:CreateChildWidget("label", id .. "_title", 0, true)
    titleLabel:SetExtent(320, 18)
    titleLabel:AddAnchor("TOPLEFT", win, 16, 9)
    titleLabel:SetText(title or "")
    setStyle(titleLabel, 17, ALIGN.LEFT, C.GOLD)
    win.shellTitle = titleLabel

    pcall(function()
        if win.SetCloseOnEscape then win:SetCloseOnEscape(false) end
    end)

    -- EnableDrag is required for CreateEmptyWindow-based shells
    if win.EnableDrag then pcall(function() win:EnableDrag(true) end) end
    win:SetHandler("OnDragStart", function(self)
        self:StartMoving()
        pcall(function() api.Cursor:ClearCursor() end)
        pcall(function() api.Cursor:SetCursorImage(CURSOR_PATH.MOVE, 0, 0) end)
    end)
    win:SetHandler("OnDragStop", function(self)
        self:StopMovingOrSizing()
        pcall(function() api.Cursor:ClearCursor() end)
    end)

    FlatUI.Button(win, id .. "_close", "X", w - 32, 6, 24, 22, function()
        win:Show(false)
        if onClose ~= nil then pcall(onClose) end
    end)

    return win
end

FlatUI.HEADER_H = HEADER_H

---------------------------------------------------------------------------
-- panels
---------------------------------------------------------------------------

-- Titled section panel: body, header strip, accent stripe, gold title.
function FlatUI.SectionPanel(parent, id, x, y, w, h, titleText)
    local C = FlatUI.COLOR
    local p = parent:CreateChildWidget("emptywidget", id, 0, true)
    p:SetExtent(w, h)
    p:AddAnchor("TOPLEFT", parent, x, y)

    local bg = p:CreateColorDrawable(C.PANEL[1], C.PANEL[2], C.PANEL[3], C.PANEL[4], "background")
    bg:AddAnchor("TOPLEFT", p, 0, 0)
    bg:AddAnchor("BOTTOMRIGHT", p, 0, 0)

    if titleText ~= nil then
        local hdr = p:CreateColorDrawable(C.HEADER[1], C.HEADER[2], C.HEADER[3], 0.95, "background")
        hdr:SetExtent(w, 22)
        hdr:AddAnchor("TOPLEFT", p, 0, 0)
        local accent = p:CreateColorDrawable(C.ACCENT[1], C.ACCENT[2], C.ACCENT[3], C.ACCENT[4], "background")
        accent:SetExtent(4, 22)
        accent:AddAnchor("TOPLEFT", p, 0, 0)
        local t = p:CreateChildWidget("label", id .. "_title", 0, true)
        t:SetExtent(w - 28, 16)
        t:AddAnchor("TOPLEFT", p, 14, 3)
        t:SetText(titleText)
        setStyle(t, 12, ALIGN.LEFT, C.GOLD)
        p.titleLabel = t
    end

    p:Show(true)
    return p
end

-- Untitled panel that stretches with its parent: used behind the lists.
function FlatUI.StretchPanel(parent, id, left, top, right, bottom)
    local C = FlatUI.COLOR
    local p = parent:CreateChildWidget("emptywidget", id, 0, true)
    p:AddAnchor("TOPLEFT", parent, left, top)
    p:AddAnchor("BOTTOMRIGHT", parent, right, bottom)
    local bg = p:CreateColorDrawable(C.PANEL[1], C.PANEL[2], C.PANEL[3], C.PANEL[4], "background")
    bg:AddAnchor("TOPLEFT", p, 0, 0)
    bg:AddAnchor("BOTTOMRIGHT", p, 0, 0)
    p:Show(true)
    return p
end

---------------------------------------------------------------------------
-- controls
---------------------------------------------------------------------------

function FlatUI.Button(parent, id, text, x, y, w, h, onClick)
    local C = FlatUI.COLOR
    local btn = parent:CreateChildWidget("button", id, 0, true)
    btn:SetExtent(w, h)
    btn:AddAnchor("TOPLEFT", parent, x, y)
    btn:SetText("")

    local fill = FlatUI.Ring(btn, C.TONE_IDLE)

    local lbl = btn:CreateChildWidget("label", id .. "_txt", 0, true)
    lbl:SetExtent(w - 4, 14)
    lbl:AddAnchor("CENTER", btn, 0, 0)
    lbl:SetText(text)
    setStyle(lbl, 12, ALIGN.CENTER, {1, 1, 1, 1})
    lbl:Clickable(false)

    btn._fill = fill
    btn._label = lbl
    btn._tone = C.TONE_IDLE
    function btn:SetFlatText(v) self._label:SetText(v or "") end
    function btn:SetTone(c)
        self._tone = c
        self._fill:SetColor(c[1], c[2], c[3], c[4] or 1)
    end
    function btn:SetFlatTextColor(r, g, b, a) self._label.style:SetColor(r, g, b, a or 1) end

    btn:SetHandler("OnEnter", function(self) self._fill:SetColor(C.HOVER[1], C.HOVER[2], C.HOVER[3], 1) end)
    btn:SetHandler("OnLeave", function(self)
        local c = self._tone
        self._fill:SetColor(c[1], c[2], c[3], c[4] or 1)
    end)
    if onClick then btn:SetHandler("OnClick", onClick) end
    btn:Show(true)
    return btn
end

-- Label left, 14px box right - the same shape as TTP's watched-list rows.
function FlatUI.Check(parent, id, labelText, x, y, w, isOn, onToggle)
    local C = FlatUI.COLOR
    local btn = parent:CreateChildWidget("button", id, 0, true)
    btn:SetExtent(w, 20)
    btn:AddAnchor("TOPLEFT", parent, x, y)
    btn:SetText("")

    local border = btn:CreateColorDrawable(0, 0, 0, 0.92, "overlay")
    border:SetExtent(14, 14)
    border:AddAnchor("RIGHT", btn, 0, 0)
    local fill = btn:CreateColorDrawable(0.14, 0.14, 0.16, 1, "overlay")
    fill:SetExtent(12, 12)
    fill:AddAnchor("RIGHT", btn, -1, 0)
    RegisterPxRefresher(function()
        local b = Px(1)
        fill:SetExtent(14 - 2 * b, 14 - 2 * b)
        fill:RemoveAllAnchors()
        fill:AddAnchor("RIGHT", btn, -b, 0)
    end)

    local lbl = btn:CreateChildWidget("label", id .. "_lbl", 0, true)
    lbl:SetExtent(w - 22, 16)
    lbl:AddAnchor("LEFT", btn, 0, 0)
    lbl:SetText(labelText)
    setStyle(lbl, 13, ALIGN.LEFT, C.GOLD)
    lbl:Clickable(false)

    local function refresh()
        if isOn() then
            fill:SetColor(C.ACCENT[1], C.ACCENT[2], C.ACCENT[3], 1)
        else
            fill:SetColor(0.14, 0.14, 0.16, 1)
        end
    end
    function btn:OnClick()
        onToggle()
        refresh()
    end
    btn:SetHandler("OnClick", btn.OnClick)
    refresh()
    return btn, refresh
end

-- Only one popup open at a time, across every dropdown this module makes.
local openDropdown = nil

function FlatUI.CloseDropdowns()
    if openDropdown ~= nil then
        pcall(function() openDropdown:HidePopup() end)
    end
end

-- popupHost is the widget the option list hangs off, normally the window: a
-- popup parented to a panel would be clipped by it.
function FlatUI.Dropdown(parent, popupHost, id, x, y, w, options, defaultIndex, onSelect)
    local C = FlatUI.COLOR
    local dd = parent:CreateChildWidget("button", id, 0, true)
    dd:SetExtent(w, 28)
    dd:AddAnchor("TOPLEFT", parent, x, y)
    dd:SetText("")

    FlatUI.Ring(dd, C.FIELD)

    local text = dd:CreateChildWidget("label", id .. "_txt", 0, true)
    text:SetExtent(w - 28, 14)
    text:AddAnchor("LEFT", dd, 8, 0)
    setStyle(text, 13, ALIGN.LEFT, C.TEXT)
    text:Clickable(false)

    local arrowRows = FlatUI.Arrow(dd, 8, "down")

    local rowHeight = 22
    local popup = popupHost:CreateChildWidget("emptywidget", id .. "_pop", 0, true)
    popup:SetExtent(w, #options * rowHeight + 2)
    popup:AddAnchor("TOPLEFT", dd, "BOTTOMLEFT", 0, 2)
    local popBorder = popup:CreateColorDrawable(0, 0, 0, 0.96, "background")
    popBorder:AddAnchor("TOPLEFT", popup, 0, 0)
    popBorder:AddAnchor("BOTTOMRIGHT", popup, 0, 0)
    local popFill = popup:CreateColorDrawable(C.POPUP[1], C.POPUP[2], C.POPUP[3], 1, "background")
    popFill:AddAnchor("TOPLEFT", popup, 1, 1)
    popFill:AddAnchor("BOTTOMRIGHT", popup, -1, -1)
    RegisterPxInset(popFill, popup)
    popup:Show(false)

    dd.dropdownItem = options
    dd._index = defaultIndex or 1
    dd._popup = popup
    dd._rows = {}

    function dd:HidePopup()
        popup:Show(false)
        if openDropdown == self then openDropdown = nil end
    end

    function dd:GetSelectedIndex() return self._index end

    function dd:Select(index)
        index = tonumber(index) or 1
        if index < 1 or index > #self.dropdownItem then index = 1 end
        self._index = index
        text:SetText(self.dropdownItem[index] or "")
    end

    function dd:SetAllTextColor(color)
        color = color or {1, 1, 1, 1}
        pcall(function() text.style:SetColor(color[1], color[2], color[3], color[4] or 1) end)
        for _, row in ipairs(arrowRows) do
            row:SetColor(color[1], color[2], color[3], color[4] or 1)
        end
    end

    -- Rebuilt rows get fresh ids: the old widgets are only hidden, and two
    -- children of one parent must not share an id.
    local rowGeneration = 0

    local function buildRows()
        for _, row in ipairs(dd._rows) do
            pcall(function() row:Show(false) end)
        end
        dd._rows = {}
        rowGeneration = rowGeneration + 1
        local items = dd.dropdownItem
        popup:SetExtent(w, #items * rowHeight + 2)
        for i, option in ipairs(items) do
            local rowId = id .. "_g" .. rowGeneration .. "_o" .. i
            local row = popup:CreateChildWidget("button", rowId, 0, true)
            row:SetExtent(w - 2, rowHeight)
            row:AddAnchor("TOPLEFT", popup, 1, 1 + (i - 1) * rowHeight)
            row:SetText("")
            local rowFill = row:CreateColorDrawable(C.POPUP[1], C.POPUP[2], C.POPUP[3], 1, "background")
            rowFill:AddAnchor("TOPLEFT", row, 0, 0)
            rowFill:AddAnchor("BOTTOMRIGHT", row, 0, 0)
            local rowLabel = row:CreateChildWidget("label", rowId .. "_lbl", 0, true)
            rowLabel:SetExtent(w - 14, 14)
            rowLabel:AddAnchor("LEFT", row, 7, 0)
            rowLabel:SetText(option)
            setStyle(rowLabel, 13, ALIGN.LEFT, C.TEXT)
            rowLabel:Clickable(false)
            row._label = rowLabel
            row:SetHandler("OnEnter", function() rowFill:SetColor(C.HOVER[1], C.HOVER[2], C.HOVER[3], 1) end)
            row:SetHandler("OnLeave", function() rowFill:SetColor(C.POPUP[1], C.POPUP[2], C.POPUP[3], 1) end)
            row:SetHandler("OnClick", function()
                dd:Select(i)
                dd:HidePopup()
                if onSelect then onSelect(i, dd.dropdownItem[i]) end
            end)
            row:Show(true)
            table.insert(dd._rows, row)
        end
        RegisterPxRefresher(function()
            local b = Px(1)
            popup:SetExtent(w, #dd._rows * rowHeight + 2 * b)
            for i, row in ipairs(dd._rows) do
                row:SetExtent(w - 2 * b, rowHeight)
                row:RemoveAllAnchors()
                row:AddAnchor("TOPLEFT", popup, b, b + (i - 1) * rowHeight)
            end
        end)
    end

    -- The character filter's option list changes as new characters appear, so
    -- the rows are rebuilt rather than fixed at creation.
    function dd:SetOptions(items, selected)
        self.dropdownItem = items
        buildRows()
        self:Select(selected or 1)
    end

    -- Rename one option in place: no rows rebuilt, so it is cheap enough to
    -- call on every keystroke of a name field.
    function dd:SetOptionText(index, value)
        if self.dropdownItem[index] == nil then return end
        self.dropdownItem[index] = value
        local row = self._rows[index]
        if row ~= nil and row._label ~= nil then row._label:SetText(value) end
        if self._index == index then text:SetText(value) end
    end

    buildRows()

    dd:SetHandler("OnClick", function()
        if popup:IsVisible() then
            dd:HidePopup()
            return
        end
        if openDropdown and openDropdown ~= dd then
            openDropdown:HidePopup()
        end
        openDropdown = dd
        popup:Show(true)
        pcall(function() popup:Raise() end)
    end)

    dd:Select(defaultIndex or 1)
    dd:Show(true)
    return dd
end

---------------------------------------------------------------------------
-- engine scroll list, painted flat
---------------------------------------------------------------------------

local function findChild(owner, names)
    if owner == nil then return nil end
    for _, name in ipairs(names) do
        local candidate = owner[name]
        if candidate ~= nil and candidate.CreateColorDrawable ~= nil then
            return candidate
        end
    end
    return nil
end

local function paintFlat(widget, layer, r, g, b, a)
    if widget == nil then return end
    pcall(function()
        local border = widget:CreateColorDrawable(0, 0, 0, 0.92, layer)
        border:AddAnchor("TOPLEFT", widget, 0, 0)
        border:AddAnchor("BOTTOMRIGHT", widget, 0, 0)
        local fill = widget:CreateColorDrawable(r, g, b, a, layer)
        fill:AddAnchor("TOPLEFT", widget, 1, 1)
        fill:AddAnchor("BOTTOMRIGHT", widget, -1, -1)
        RegisterPxInset(fill, widget)
    end)
end

-- The list's scrollbar and column headers are drawn from the player's UI skin.
-- Paint over them so the list matches the rest of the window. Everything here
-- is best effort: the widget names are not part of the api stub.
function FlatUI.StyleScrollList(list, columnCount, aligns)
    local C = FlatUI.COLOR
    aligns = aligns or {}

    pcall(function()
        for i = 1, columnCount do
            local col = list.listCtrl.column[i]
            if col ~= nil then
                -- Header alignment has to follow the cells under it, or a
                -- right-aligned number column reads against a left-hugging title.
                setStyle(col, 12, aligns[i] or ALIGN.LEFT, C.GOLD)
                if col.SetInset then pcall(function() col:SetInset(8, 0, 8, 0) end) end
                if col.SetTextColor then
                    col:SetTextColor(C.GOLD[1], C.GOLD[2], C.GOLD[3], 1)
                    col:SetHighlightTextColor(1, 1, 1, 1)
                    col:SetPushedTextColor(1, 1, 1, 1)
                    col:SetDisabledTextColor(C.DIM[1], C.DIM[2], C.DIM[3], 1)
                end
                paintFlat(col, "background", 0.10, 0.10, 0.12, 1)
            end
        end
    end)

    local scrollWidget = findChild(list, {"scroll", "scrollBar", "scrollbar", "vscroll"})
    if scrollWidget == nil then return end

    paintFlat(scrollWidget, "background", 0.09, 0.09, 0.11, 1)

    local slider = findChild(scrollWidget, {"vs", "slider", "scrollBar"})
    local thumb = findChild(slider or scrollWidget, {"thumb", "handle", "grip", "bar"})
    paintFlat(thumb, "overlay", 0.24, 0.24, 0.28, 1)

    for _, name in ipairs({"upButton", "downButton"}) do
        local btn = scrollWidget[name]
        if btn ~= nil and btn.CreateColorDrawable ~= nil then
            paintFlat(btn, "background", 0.12, 0.12, 0.15, 1)
            pcall(function()
                FlatUI.Arrow(btn, (btn:GetWidth() or 12) / 2 - 4.5,
                    name == "upButton" and "up" or "down")
            end)
        end
    end
end

return FlatUI
