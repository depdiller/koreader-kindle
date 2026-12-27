-- All mutations are confined to the AppImage's disposable profile.
local ui = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local screen = require("device").screen
local setup = "assistant.settings/root-provider-model-and-setup"
local settings = "assistant.settings/gestures-context-backup-update-and-about"
local editor = "assistant.action-and-prompt-management/action-list-detail-and-editor-steps"
local menus = "assistant.action-and-prompt-management/context-menu-order-and-toggle-config"
local behaviors = "assistant.behaviors-and-domains/behavior-list-detail-edit-and-template"
local domains = "assistant.behaviors-and-domains/domain-list-details-context-editor-and-template"

local function top(expected)
    ui:forceRePaint()
    local w = assert(ui:getTopmostVisibleWidget())
    if w.inputbox and w.inputbox.parent then w = w.inputbox.parent end
    local title = w.title or w.text or ""
    if expected then assert(title:find(expected, 1, true) == 1, "Expected " .. expected .. ", got " .. title) end
    return w
end

local function bounds(w)
    ui:forceRePaint()
    local b = assert(w.dimen)
    assert(b.w > 0 and b.h > 0)
    return table.concat({ b.x, b.y, b.w, b.h }, ",")
end

local function press(w, kind)
    local box = bounds(w)
    local b = w.dimen
    local x, y = b.x + math.floor(b.w/2), b.y + math.floor(b.h/2)
    assert(x >= 0 and x < screen:getWidth() and y >= 0 and y < screen:getHeight(), "Offscreen " .. box)
    ui:sendEvent(Event:new("Gesture", { ges = kind or "tap", pos = Geom:new{ x=x, y=y }, time=time.now() }))
end

local function button(label)
    local w = top()
    local t = w.button_table or w.buttontable or w.movable[1][1][3] -- ConfirmBox
    local labels = {}
    for _, row in ipairs(t.buttons_layout) do
        for _, b in ipairs(row) do
            if b.text and b.text:find(label, 1, true) == 1 then return b end
            labels[#labels+1] = b.text or "?"
        end
    end
    error("Missing " .. label .. " among " .. table.concat(labels, ","))
end

local function tap(label)
    local target = button(label)
    local scroll = top().cropping_widget
    if scroll then
        local crop = scroll:getCropRegion()
        while target.dimen.y + target.dimen.h/2 >= crop.y + crop.h do
            local before = target.dimen.y
            scroll:onScrollPageDown()
            ui:forceRePaint()
            assert(target.dimen.y < before, "Cannot scroll to " .. label)
        end
    end
    press(target)
end

local function dismiss(text)
    ui:close(top(text))
end

local function row(menu, match)
    for i, item in ipairs(menu.item_table) do
        if match(item) then
            -- Rebuilding an already visible page can overwrite the new title
            -- and merge a synthetic refresh with the preceding real tap.
            for _, r in ipairs(menu.item_group) do
                if r.idx == i then return r end
            end
            menu:switchItemTable(menu.title, menu.item_table, i)
            for _, r in ipairs(menu.item_group) do
                if r.idx == i then return r end
            end
        end
    end
    error("Missing row in " .. menu.title)
end

local function saved(plugin)
    return assert(dofile(plugin.settings_file))
end

local function replace(object, key, value, fn)
    local original = object[key]
    object[key] = value
    local ok, err = xpcall(fn, debug.traceback)
    object[key] = original
    if not ok then error(err) end
end

local assets = os.getenv("KINDLE_UI_DIR")
local dir = assets and assets .. "/acceptance/" or debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local scenarios = dir .. "management/"

local controls = {
    ui = ui,
    setup = setup,
    settings = settings,
    editor = editor,
    menus = menus,
    behaviors = behaviors,
    domains = domains,
    top = top,
    bounds = bounds,
    press = press,
    button = button,
    tap = tap,
    dismiss = dismiss,
    row = row,
    saved = saved,
    replace = replace,
    replaceQuery = dofile(dir .. "../highlight/assistant-query.lua"),
}

local manage = assert(loadfile(scenarios .. "behaviors-and-domains.lua"))(controls)
local reorder = assert(loadfile(scenarios .. "reorder.lua"))(controls)
local wizard = assert(loadfile(scenarios .. "wizard.lua"))(controls)
local provider = assert(loadfile(scenarios .. "provider.lua"))(controls)
local updates = assert(loadfile(scenarios .. "updates.lua"))(controls)
local backups = assert(loadfile(scenarios .. "backups.lua"))(controls)
local actions = assert(loadfile(scenarios .. "actions.lua"))(controls)

return function(reader, point, probe, finish)
    local task = coroutine.create(function()
        local plugin = assert(reader.koassistant)
        manage(plugin, probe)
        reorder(plugin, probe)
        actions(plugin, probe)
        wizard(plugin, probe)
        provider(plugin, probe)
        updates(plugin, probe)
        backups(plugin, probe)
        assert(top() == reader)
    end)
    local function step()
        -- nextTick callbacks can share an event-loop iteration on fast hosts.
        -- Finish their pending paint before the next simulated user action.
        ui:forceRePaint()
        local ok, delay = coroutine.resume(task)
        if not ok then return finish(false, debug.traceback(task, delay)) end
        if coroutine.status(task) == "dead" then return finish(true) end
        if delay then ui:scheduleIn(delay, step) else ui:tickAfterNext(step) end
    end
    step()
end
