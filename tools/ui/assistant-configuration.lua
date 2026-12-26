-- Only the isolated KO_HOME is used. No provider requests or credentials.
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local screen = require("device").screen
local time = require("ui/time")
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local log = assert(io.open(output .. "/configuration.tsv", "w"))
local deadline = time.now() + time.s(30)
local function record(...)
    local row = {}
    for i = 1, select("#", ...) do row[i] = tostring(select(i, ...)) end
    log:write(table.concat(row, "\t"), "\n")
    log:flush()
end
local function rect(name, box)
    record("box", name, box.x, box.y, box.w, box.h)
end
local function shot(name, widget)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
    record("scene", name, widget.item_group and widget.title_bar.title_widget.text or widget.title)
    rect("frame", (widget.dialog_frame or widget).dimen)
    if widget._input_widget and widget:isKeyboardVisible() then
        rect("keyboard", widget._input_widget.keyboard.dimen)
    end
end
local function tap(name, widget, lower)
    local box = widget.dimen
    rect(name, box)
    local x, y = box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2)
    if lower then y = box.y + box.h - 1 end
    record("tap", name, x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = x, y = y }, time = time.now() }))
end
local function find(title)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title and widget.title:find(title, 1, true) == 1 then return widget end
    end
    error("Missing " .. title)
end
local function action(dialog, label)
    for _, row in ipairs((dialog.button_table or dialog.buttontable).buttons_layout) do
        for _, b in ipairs(row) do
            if b.text == label then return b end
        end
    end
    error("Missing button " .. label)
end
local function notice(text)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.text == text then
            record("notice", widget.text)
            UIManager:close(widget)
            return
        end
    end
    error("Missing notice " .. text)
end
local function snapshot(plugin, name)
    local f = assert(io.open(plugin.settings_file, "rb"))
    local bytes = f:read("*a")
    f:close()
    local out = assert(io.open(output .. "/" .. name .. ".lua", "wb"))
    assert(out:write(bytes))
    assert(out:close())
    return assert(dofile(plugin.settings_file))
end

local function editor(plugin, kind, name, content)
    local behavior = kind == "Behavior"
    local prefix = kind:lower()
    if behavior then plugin:showBehaviorManager() else plugin:showDomainManager() end
    local menu = find("Manage " .. kind .. "s")
    shot(prefix .. "-list", menu)
    local row = menu.item_group[2]
    assert(menu.item_table[row.idx].text == "+ Create New " .. kind)
    tap("create", row)
    local form = find("New " .. kind .. " - Name")
    form:setInputText(name)
    shot(prefix .. "-name", form)
    rect("field", form._input_widget.dimen)
    tap("next", action(form, "Next"))
    local body = find("New " .. kind .. " - " .. (behavior and "Content" or "Context"))
    assert(body:getInputText() == "")
    if behavior then
        shot("behavior-blank", body)
        tap("load", action(body, "Load Built-in..."))
        local selector = find("Load Built-in Behavior")
        shot("templates", selector)
        local first = selector.buttontable.buttons_layout[1][1]
        record("template", first.text)
        tap("choose", first)
        assert(not UIManager:isWidgetShown(selector))
        local template = body:getInputText()
        local file = assert(io.open(output .. "/loaded-template.txt", "wb"))
        assert(file:write(template))
        assert(file:close())
    end
    body:setInputText(content)
    shot(prefix .. "-body", body)
    rect("field", body._input_widget.dimen)
    tap("save", action(body, "Save"))
    assert(not UIManager:isWidgetShown(body))
    notice("Created: " .. name)
    local data = snapshot(plugin, prefix)
    local items = data.features[behavior and "custom_behaviors" or "custom_domains"]
    assert(#items == 1 and items[1].name == name and (items[1].text or items[1].context) == content)
    coroutine.yield()
    local updated = find("Manage " .. kind .. "s")
    assert(updated ~= menu)
    local matches = 0
    for _, item in ipairs(updated.item_table) do
        if item.text:find(name, 1, true) then matches = matches + 1 end
    end
    record("listed", name, matches)
    UIManager:close(updated)
end

local function run(reader)
    for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
    local plugin = assert(reader.koassistant)
    snapshot(plugin, "initial")
    plugin:showAddCustomProviderDialog()
    local form = find("Add Custom Provider")
    shot("provider-empty", form)
    tap("add", action(form, "Add"))
    notice("Provider name is required")
    assert(UIManager:isWidgetShown(form) and #plugin:getCustomProviders() == 0)
    snapshot(plugin, "invalid")
    local values = { "Offline Provider", "http://127.0.0.1:1234/v1/chat/completions", "fixture-model" }
    for i, value in ipairs(values) do form.input_fields[i]:setText(value) end
    shot("provider-filled", form)
    for i, field in ipairs(form.input_fields) do rect("field" .. i, field.dimen) end
    tap("add", action(form, "Add"), true)
    if UIManager:isWidgetShown(form) then
        record("miss", "add", form:getFields()[1])
        for i, value in ipairs(values) do form.input_fields[i]:setText(value) end
        tap("retry", action(form, "Add"))
    end
    notice("Added provider: Offline Provider")
    assert(not UIManager:isWidgetShown(form))
    local saved = snapshot(plugin, "provider")
    assert(#saved.features.custom_providers == 1)
    plugin:showEditCustomProviderDialog(saved.features.custom_providers[1])
    local edit = find("Edit: Offline Provider")
    for i, value in ipairs(values) do assert(edit:getFields()[i] == value) end
    edit.input_fields[3]:setText("edited-model")
    shot("provider-edit", edit)
    for i, field in ipairs(edit.input_fields) do rect("field" .. i, field.dimen) end
    tap("save", action(edit, "Save"), true)
    if UIManager:isWidgetShown(edit) then
        record("miss", "save", edit:getFields()[1])
        edit.input_fields[1]:setText(values[1])
        tap("retry", action(edit, "Save"))
    end
    notice("Updated: Offline Provider")
    assert(not UIManager:isWidgetShown(edit))
    snapshot(plugin, "edited")
    if os.getenv("KINDLE_CONFIGURATION_CASE") == "provider-form" then
        assert(UIManager:getTopmostVisibleWidget() == reader)
        UIManager:forceRePaint()
        screen:shot(output .. "/assistant-settings.png")
        log:close()
        reader:onClose(false)
        return
    end
    plugin:showDictionaryPopupManager()
    local menu = find("Dictionary Popup")
    shot("dictionary-before", menu)
    local row = menu.item_group[2]
    local item = assert(menu.item_table[row.idx])
    record("action", item.action.id, item.in_popup)
    tap("toggle", row)
    coroutine.yield()
    shot("dictionary-after", menu)
    rect("updated", menu.item_group[2].dimen)
    local toggled = 0
    for _, updated in ipairs(menu.item_table) do
        if updated.action and updated.action.id == item.action.id and updated.in_popup ~= item.in_popup then
            toggled = toggled + 1
        end
    end
    record("toggled", item.action.id, toggled)
    snapshot(plugin, "dictionary")
    UIManager:close(menu)
    editor(plugin, "Behavior", "Brief notes", "Answer briefly. Сохрани заголовок. " .. string.rep("One short example. ", 12) .. "End.")
    editor(plugin, "Domain", "Harbour", "Use nautical terms. Порт и навигация.")
    assert(UIManager:getTopmostVisibleWidget() == reader)
    UIManager:forceRePaint()
    screen:shot(output .. "/assistant-settings.png")
    log:close()
    reader:onClose(false)
end

local task
local function verify()
    if not task then
        local reader = ReaderUI.instance
        if not reader or UIManager:getTopmostVisibleWidget() ~= reader then
            assert(time.now() < deadline, "Reader did not become visible")
            UIManager:scheduleIn(0.05, verify)
            return
        end
        task = coroutine.create(function() run(reader) end)
    end
    local ok, err = coroutine.resume(task)
    if ok and coroutine.status(task) == "suspended" then
        UIManager:tickAfterNext(verify)
        return
    end
    if not ok then print(debug.traceback(task, err)) else print("KINDLE_UI_TEST_OK") end
    UIManager:quit(ok and 0 or 1)
end
UIManager:tickAfterNext(verify)
