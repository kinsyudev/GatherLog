local api = require("api")
local Store = require("GatherLog/store")
local Tracker = require("GatherLog/tracker")
local Window = require("GatherLog/window")

-- ============================================================================
-- GatherLog: records what every gather gives you - seedbeds, farm crops,
-- trees, ore, livestock, wild plants - one record per gather, saved per day
-- to GatherLog/.data/yield_YYYY-MM-DD.txt. The Export... window gives
-- them as CSV or JSON lines to copy out (see export.lua).
--
-- Built the same way as RegradeSniffer: a 1x1 event window that stays shown
-- (hidden windows get no events), data in the addon's own .data folder, and
-- the /reload guard - /reload never calls OnUnload, so the old copy keeps
-- its events; each load claims a session number on the options frame and a
-- copy that sees a newer number stands down, otherwise every gather would
-- be counted twice.
--
-- How a gather is put together, and where every event argument and item
-- task number was checked: see tracker.lua.
-- ============================================================================

local addon = {
    name = "GatherLog",
    author = "kinsyu",
    version = "1.0.2",
    desc = "Records the yield of every gather (crops, seedbeds, trees, ore, ...) to a file",
}

local MENU_TITLE = "GatherLog"
local PREFIX = "[GatherLog] "

local eventWnd = nil
local stale = false
local mySession = 0

-- ---------------------------------------------------------------- session

local function sessionHost()
    local ok, host = pcall(function() return ADDON:GetContent(UIC.SYSTEM_CONFIG_FRAME) end)
    if ok and host ~= nil then return host end
    return nil
end

local function claimSession()
    local host = sessionHost()
    if host == nil then return 0 end
    host.gatherLogSession = (tonumber(host.gatherLogSession) or 0) + 1
    return host.gatherLogSession
end

local function isCurrent()
    if stale then return false end
    local host = sessionHost()
    if host == nil or host.gatherLogSession == nil then return true end
    return host.gatherLogSession == mySession
end

local function standDown()
    stale = true
    pcall(function() eventWnd:Show(false) end)
    pcall(Window.Destroy)
end

-- ---------------------------------------------------------------- records

local function itemsText(rec)
    local parts = {}
    for _, it in ipairs(rec.items or {}) do
        table.insert(parts, tostring(it.name or ("#" .. tostring(it.id))) .. " x" .. tostring(it.n))
    end
    return table.concat(parts, ", ")
end

local function onRecord(rec)
    if Store.Settings().chat then
        local src = rec.source and (" " .. rec.source) or ""
        local levels = ""
        for _, p in ipairs(rec.proficiency or {}) do
            levels = levels .. ", " .. tostring(p.name) .. " " .. tostring(p.total)
        end
        api.Log:Info(PREFIX .. rec.kind .. src .. ": " .. itemsText(rec)
            .. " (" .. tostring(rec.labor) .. " labor" .. levels .. ")")
    end
    Window.Refresh()
end

-- ---------------------------------------------------------------- ESC menu
-- Shared "Addon Options" panel (the michaelClient convention DeathLog,
-- CombatSniffer etc. use): whoever loads first builds it, everyone else calls
-- AddAddon. Re-adding an existing title just rebinds its click, so a /reload
-- points the button at the new copy.

local ESC_PANEL_W = 160
local ESC_PANEL_GAP = 5
local ESC_HEADER_H = 26
local ESC_ROW_H = 24
local ESC_ROW_GAP = 4
local ESC_FIRST_ROW_Y = ESC_HEADER_H + 4

local function styleEscPanelShell(mc)
    mc:SetExtent(ESC_PANEL_W, ESC_HEADER_H)
    pcall(function()
        mc.style:SetFontSize(13)
        mc.style:SetAlign(ALIGN.CENTER)
        mc.style:SetColor(1, 0.84, 0, 1)
    end)
    mc.dlOutline = mc:CreateColorDrawable(0, 0, 0, 0.96, "background")
    mc.dlBody = mc:CreateColorDrawable(0.06, 0.06, 0.068, 0.96, "background")
    local header = mc:CreateColorDrawable(0.09, 0.09, 0.11, 0.98, "background")
    header:AddAnchor("TOPLEFT", mc, 1, 1)
    header:AddAnchor("BOTTOMRIGHT", mc, -1, -1)
    local accent = mc:CreateColorDrawable(0, 0.75, 0.75, 0.85, "background")
    accent:SetExtent(3, ESC_HEADER_H - 2)
    accent:AddAnchor("TOPLEFT", mc, 1, 1)
end

local function styleEscButton(btn, title)
    if not btn or btn.dlStyled then return end
    btn.dlStyled = true
    btn:SetExtent(ESC_PANEL_W - 12, ESC_ROW_H)
    pcall(function() btn:SetText("") end)
    local border = btn:CreateColorDrawable(0, 0, 0, 0.92, "background")
    border:AddAnchor("TOPLEFT", btn, 0, 0)
    border:AddAnchor("BOTTOMRIGHT", btn, 0, 0)
    local fill = btn:CreateColorDrawable(0.14, 0.14, 0.16, 0.95, "background")
    fill:AddAnchor("TOPLEFT", btn, 1, 1)
    fill:AddAnchor("BOTTOMRIGHT", btn, -1, -1)
    local label = btn:CreateChildWidget("label", "glEscLbl_" .. tostring(title), 0, true)
    label:SetExtent(ESC_PANEL_W - 16, 14)
    label:AddAnchor("CENTER", btn, 0, 0)
    label:SetText(title)
    label.style:SetFontSize(12)
    label.style:SetAlign(ALIGN.CENTER)
    label.style:SetColor(0.88, 0.90, 0.93, 1)
    label:Clickable(false)
    btn:SetHandler("OnEnter", function() fill:SetColor(0.17, 0.17, 0.20, 1) end)
    btn:SetHandler("OnLeave", function() fill:SetColor(0.14, 0.14, 0.16, 0.95) end)
    btn:Show(true)
end

local function relayoutEscPanel(mc)
    local titles = {}
    for title in pairs(mc.addons or {}) do table.insert(titles, title) end
    table.sort(titles)
    for index, title in ipairs(titles) do
        local btn = mc.addons[title]
        if btn then
            pcall(function()
                btn:RemoveAllAnchors()
                btn:AddAnchor("TOPLEFT", mc, 6,
                    ESC_FIRST_ROW_Y + (index - 1) * (ESC_ROW_H + ESC_ROW_GAP))
            end)
        end
    end
    local extra = ESC_FIRST_ROW_Y + #titles * (ESC_ROW_H + ESC_ROW_GAP) - ESC_HEADER_H
    if mc.dlOutline then
        pcall(function()
            mc.dlOutline:RemoveAllAnchors()
            mc.dlOutline:AddAnchor("TOPLEFT", mc, 0, 0)
            mc.dlOutline:AddAnchor("BOTTOMRIGHT", mc, 0, extra)
        end)
    end
    if mc.dlBody then
        pcall(function()
            mc.dlBody:RemoveAllAnchors()
            mc.dlBody:AddAnchor("TOPLEFT", mc, 1, 1)
            mc.dlBody:AddAnchor("BOTTOMRIGHT", mc, -1, extra - 1)
        end)
    end
end

local function ensureEscPanel(configMenu)
    if configMenu.michaelClient ~= nil then return end
    local mc = configMenu:CreateChildWidget("label", "mc_GatherLog", 0, true)
    mc:AddAnchor("TOPLEFT", configMenu, -(ESC_PANEL_W + ESC_PANEL_GAP), 5)
    mc:SetText("Addon Options")
    configMenu.michaelClient = mc
    mc.addons = {}
    mc.addonCount = 0
    styleEscPanelShell(mc)

    function mc:AddAddon(title, callback)
        local existing = self.addons[title]
        if existing then
            existing:SetHandler("OnClick", function() callback() end)
            existing:Show(true)
            return
        end
        self.addonCount = self.addonCount + 1
        local btn = self:CreateChildWidget("button", "gl_addon_" .. tostring(self.addonCount), 0, true)
        btn:SetHandler("OnClick", function() callback() end)
        self.addons[title] = btn
        styleEscButton(btn, title)
        relayoutEscPanel(self)
    end

    relayoutEscPanel(mc)
end

local function registerEscMenu()
    pcall(function()
        local configMenu = ADDON:GetContent(UIC.SYSTEM_CONFIG_FRAME)
        if not configMenu then return end
        ensureEscPanel(configMenu)
        if configMenu.michaelClient and configMenu.michaelClient.AddAddon then
            configMenu.michaelClient:AddAddon(MENU_TITLE, function() Window.Toggle() end)
        end
    end)

    -- Native ESCMenu addon queue: inert data if ESCMenu isn't installed. Kept
    -- in main.lua so the global lands where ESCMenu can see it.
    pcall(function()
        ESCMenu = ESCMenu or {}
        ESCMenu.queue = ESCMenu.queue or {}
        table.insert(ESCMenu.queue, {
            name = MENU_TITLE,
            callback = function() Window.Toggle() end,
            category = "Utility",
        })
    end)
end

local function hideEscEntry()
    pcall(function()
        local configMenu = ADDON:GetContent(UIC.SYSTEM_CONFIG_FRAME)
        if configMenu and configMenu.michaelClient and configMenu.michaelClient.addons then
            local entry = configMenu.michaelClient.addons[MENU_TITLE]
            if entry then entry:Show(false) end
        end
    end)
end

-- ---------------------------------------------------------------- lifecycle

local function OnLoad()
    Store.Settings()
    mySession = claimSession()
    Tracker.version = addon.version
    Tracker.SetOnRecord(onRecord)

    eventWnd = api.Interface:CreateEmptyWindow("gatherlog_events")
    eventWnd:SetExtent(1, 1)
    eventWnd:AddAnchor("TOPLEFT", "UIParent", 0, 0)
    if eventWnd.Clickable then pcall(function() eventWnd:Clickable(false) end) end
    eventWnd:SetHandler("OnEvent", function(self, event, a1, a2, a3, a4, a5, a6, a7)
        if not isCurrent() then
            standDown()
            return
        end
        local ok, err = pcall(Tracker.OnEvent, event, a1, a2, a3, a4, a5, a6, a7)
        if not ok then api.Log:Err(PREFIX .. tostring(err)) end
    end)
    eventWnd:SetHandler("OnUpdate", function(self, dt)
        if stale then return end
        local ok, err = pcall(Tracker.OnUpdate, dt)
        if not ok then api.Log:Err(PREFIX .. tostring(err)) end
    end)
    local failed = {}
    for _, ev in ipairs(Tracker.EVENTS) do
        local okR = pcall(function() eventWnd:RegisterEvent(ev) end)
        if not okR then table.insert(failed, ev) end
    end
    if #failed > 0 then api.Log:Err(PREFIX .. "could not register " .. table.concat(failed, ", ")) end
    eventWnd:Show(true)

    pcall(Window.Build)
    registerEscMenu()
    local raw = Store.Settings().raw and " Raw event log is on." or ""
    if Store.Settings().chat then
        api.Log:Info(PREFIX .. "loaded - open it from the ESC menu (Addon Options)." .. raw)
    end
end

local function OnUnload()
    Tracker.Shutdown()
    hideEscEntry()
    standDown()
    if eventWnd ~= nil then
        for _, ev in ipairs(Tracker.EVENTS) do
            pcall(function() eventWnd:UnregisterEvent(ev) end)
        end
        pcall(function() api.Interface:Free(eventWnd) end)
        eventWnd = nil
    end
end

local function OnSettingToggle()
    Window.Toggle()
end

addon.OnLoad = OnLoad
addon.OnUnload = OnUnload
addon.OnSettingToggle = OnSettingToggle

return addon
