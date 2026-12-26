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

local function manage(plugin, probe)
    local f = plugin.settings:readSetting("features")
    f.custom_behaviors = {{ id="custom_1", name="Brief notes", text="Use short sentences." }}
    f.custom_domains = {{ id="custom_1", name="Harbour", context="Use nautical terms." }}
    plugin.settings:saveSetting("features", f)
    plugin.settings:flush()
    local function details(kind, name)
        local menu = top("Manage " .. kind .. "s")
        press(row(menu, function(i) return i.text:find(name, 1, true) end), "hold")
        local info = top(kind .. " Details")
        assert(info.text:find(name, 1, true))
        return info
    end
    local function delete(name)
        tap("Delete")
        top("Delete '" .. name .. "'?")
        tap("OK")
        coroutine.yield()
    end
    plugin:onKOAssistantManageBehaviors()
    local info = details("Behavior", "Brief notes")
    probe(behaviors, "behavior-details", info.text:gsub("\n", " "))
    tap("Edit")
    local name = top("Edit Behavior - Name")
    assert(name:getInputText() == "Brief notes")
    name:setInputText("Plain notes")
    tap("Next")
    local body = top("Edit Behavior - Content")
    assert(body:getInputText() == "Use short sentences.")
    body:setInputText("Prefer concrete examples.")
    probe(behaviors, "behavior-rewrite", bounds(body._input_widget))
    tap("Save")
    dismiss("Updated: Plain notes")
    coroutine.yield()
    local changed = saved(plugin).features.custom_behaviors[1]
    assert(changed.id == "custom_1" and changed.name == "Plain notes" and changed.text == "Prefer concrete examples.")
    assert(details("Behavior", changed.name).text:find(changed.text, 1, true))
    delete(changed.name)
    local count = #saved(plugin).features.custom_behaviors
    assert(count == 0)
    probe(behaviors, "behavior-deleted", tostring(count))
    ui:close(top("Manage Behaviors"))

    plugin:onKOAssistantManageDomains()
    press(row(top("Manage Domains"), function(i) return i.text == "+ Create New Domain" end))
    tap("Use Template...")
    tap("Harbour")
    local form = top("New Domain - Name")
    assert(form:getInputText() == "Harbour (custom)")
    form:setInputText("Channel")
    tap("Next")
    local context = top("New Domain - Context")
    assert(context:getInputText() == "Use nautical terms.")
    probe(domains, "domain-template", context:getInputText())
    context:setInputText("Use navigation terms.")
    tap("Save")
    dismiss("Created: Channel")
    coroutine.yield()
    ui:close(top("Manage Domains"))
    local list = saved(plugin).features.custom_domains
    assert(#list == 2 and list[2].context == "Use navigation terms." and list[1].context == "Use nautical terms.")
    for _, domain in ipairs(list) do
        plugin:onKOAssistantChangeDomain()
        tap(domain.name)
        assert(saved(plugin).features.selected_domain == domain.id)
        plugin:onKOAssistantChangeDomain()
        local selected = button("✓ " .. domain.name)
        probe(domains, "selected-" .. domain.name:lower(), selected.text)
        tap("Close")
    end
    plugin:onKOAssistantManageDomains()
    details("Domain", "Channel")
    delete("Channel")
    local remaining = saved(plugin).features
    assert(not remaining.selected_domain and #remaining.custom_domains == 1 and remaining.custom_domains[1].id == list[1].id)
    probe(domains, "domain-deleted", remaining.custom_domains[1].name)
    ui:close(top("Manage Domains"))
end

local function reorder(plugin, probe)
    local manager = require("koassistant_ui.prompts_manager"):new(plugin)
    for _, spec in ipairs({
        {"highlight", "showHighlightMenuManager", "in_menu"},
        {"dictionary", "showDictionaryPopupManager", "in_popup"},
        {"browser", "showFileBrowserActionsManager", "in_file_browser"},
        {"input", "showInputActionsManager", "in_input", "book"},
    }) do
        local id, method, field, context = unpack(spec)
        manager[method](manager, context)
        local menu = top()
        local function order()
            local ids = {}
            for _, item in ipairs(menu.item_table) do
                if item[field] then ids[#ids+1] = item.action.id end
            end
            return ids
        end
        local function toggle()
            press(menu.item_group[2])
            coroutine.yield()
        end
        local function reset()
            press(menu.title_bar.left_button)
            tap("Reset to defaults")
            top("Reset")
            tap("OK")
            coroutine.yield()
            if not top().item_table then
                assert(top().text:find("actions reset", 1, true), top().text)
                ui:close(top())
            end
            menu = top()
        end
        reset() -- the highlight fixture starts with a non-default list
        local defaults = table.concat(order(), ",")
        for _ = #order(), 2 do
            local before = #order()
            press(row(menu, function(i) return i.action and not i[field] end))
            coroutine.yield()
            assert(#order() == before + 1, id .. " failed to enable")
        end
        local original = order()
        press(menu.item_group[2], "hold")
        assert(not button("↑").enabled and button("↓").enabled)
        tap("↓")
        local moved = order()
        assert(moved[2] == original[1] and moved[1] == original[2])
        probe(menus, id .. "-moved", table.concat(moved, ","))
        top():onClose()
        toggle()
        local after = order()
        assert(#after == #original-1 and after[1] == original[1])
        probe(menus, id .. "-toggled", table.concat(after, ","))
        reset()
        assert(table.concat(order(), ",") == defaults)
        probe(menus, id .. "-restored", menu.title .. ":" .. defaults)
        ui:close(menu)
    end
end

local function wizard(plugin, probe)
    G_reader_settings:saveSetting("chat_storage_version", 2)
    local f = plugin.settings:readSetting("features")
    f.interaction_languages, f.user_languages = nil, nil
    plugin.settings:delSetting("setup_wizard_completed")
    local path = require("datastorage"):getSettingsDir() .. "/gestures.lua"
    local slots = require("luasettings"):open(path)
    slots:saveSetting("gesture_reader", {})
    slots:saveSetting("gesture_fm", {})
    slots:flush()
    plugin:checkSetupWizard()
    local welcome = top("Welcome to KOAssistant!")
    probe(setup, "welcome", welcome.text:match("^[^\n]+"))
    press(welcome)
    top("LANGUAGE SETUP")
    tap("Keep English")
    top("EMOJI DISPLAY TEST")
    tap("Yes, enable")
    top("GESTURE SETUP")
    probe(settings, "gesture-setup", bounds(button("Set up")))
    tap("Set up")
    top("GETTING STARTED")
    local g = dofile(path)
    assert(g.gesture_reader.tap_right_bottom_corner.koassistant_quick_actions)
    assert(g.gesture_fm.tap_right_bottom_corner.koassistant_ai_settings)
    local profile = saved(plugin)
    assert(profile.setup_wizard_completed and profile.features.enable_emoji_icons)
    assert(profile.features.interaction_languages[1] == "English")
    probe(setup, "wizard-finished", profile.features.interaction_languages[1])
    dismiss("GETTING STARTED")
    local previous = top()
    plugin:checkSetupWizard()
    assert(top() == previous)
end

local function provider(plugin, probe)
    local fixture = "offline-fixture-123456"
    local function open()
        plugin:showApiKeyDialog("openai", "OpenAI")
        return top("OpenAI API Key")
    end
    local form = open()
    assert(not button("Clear").enabled)
    form:setInputText(fixture)
    tap("Save")
    dismiss("OpenAI API key saved")
    local f = saved(plugin).features
    assert(f.provider == "openai" and f.api_keys.openai == fixture and not f.model)
    form = open()
    assert(form:getInputText() == "" and not form.input_hint:find(fixture, 1, true))
    assert(button("Clear").enabled and form.input_hint:find("Current: ", 1, true))
    probe(setup, "masked-key", form.input_hint)
    form:setInputText("cancelled")
    tap("Cancel")
    assert(saved(plugin).features.api_keys.openai == fixture)
    plugin:showQuickModelPicker()
    local picker = top("Model")
    local model = require("koassistant_model_lists").openai[2]
    local target = row(picker, function(i) return i.text:find(model, 1, true) == 1 end)
    probe(setup, "model-selection", model .. ":" .. bounds(target))
    press(target)
    assert(saved(plugin).features.model == model and not ui:isWidgetShown(picker))
    dismiss("Model: ")
    local query = require("koassistant_gpt_query")
    for _, success in ipairs({true, false}) do
        local observed
        replace(query, "query", function(messages, config, callback)
            observed = config
            callback(success, success and "Connection successful" or nil, "offline")
        end, function() plugin:testProviderConnection() end)
        dismiss("Testing connection...")
        coroutine.yield(0.15)
        assert(observed and observed.model == model and observed.provider == "openai" and not observed.features.enable_streaming)
        local result = top(success and "Connection test successful!" or "Connection test failed: offline")
        if success then assert(result.text:find(model, 1, true) and result.text:find("Connection successful", 1, true)) end
        probe(setup, success and "diagnostic-success" or "diagnostic-failure", (result.text:gsub("\n", " ")))
        ui:close(result)
    end
    open()
    tap("Clear")
    dismiss("OpenAI API key cleared")
    assert(not saved(plugin).features.api_keys.openai)
    form = open()
    assert(not button("Clear").enabled and form.input_hint == "Enter API key...")
    probe(setup, "key-cleared", form.input_hint)
    tap("Cancel")
end

local function updates(plugin, probe)
    local version = assert(require("koassistant_update_checker").getCurrentVersion())
    plugin:showAbout()
    local about = top("KOAssistant Plugin")
    assert(about.text:find(version, 1, true) and about.text:find("Gesture Support", 1, true))
    probe(settings, "assistant-about", version)
    ui:close(about)
    for _, ok in ipairs({true, false}) do
        replace(require("ui/network/manager"), "runWhenOnline", function(_, fn) fn() end, function()
            replace(require("koassistant_async_pipe"), "start", function(_, callback)
                callback(ok, ok and ('[{"tag_name":"v' .. version .. '"}]') or "timeout")
                return function() end
            end, function() plugin:checkForUpdates() end)
        end)
        local result = top(ok and "You are running the latest version" or "Failed to check for updates (timed out)")
        probe(settings, ok and "update-current" or "update-timeout", result.text)
        ui:close(result)
    end
end

local function backups(plugin, probe)
    local manager = require("koassistant_backup_manager"):new()
    local function mark(value)
        local f = plugin.settings:readSetting("features")
        f.backup_probe = value
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
    end
    mark("archive")
    local date = os.date
    replace(os, "date", function(fmt, t) return date(fmt, t or 1704103200) end, function()
        replace(os, "time", function() return 1704103200 end, function()
            plugin:_performBackup(manager, { include_settings=true })
        end)
    end)
    dismiss("Backup created successfully!")
    local archive = assert(manager:listBackups()[1])
    assert(archive.manifest.contents.settings and not archive.manifest.contents.api_keys)
    mark("working")
    local function restore()
        plugin:_performRestore(manager, archive, { restore_settings=true, merge_mode=false })
        top("Restore from backup?")
    end
    restore()
    probe(settings, "restore-confirm", bounds(button("Restore")))
    tap("Cancel")
    assert(saved(plugin).features.backup_probe == "working")
    restore()
    local storage = require("koassistant_file_storage")
    local write = storage.writeTable
    local failed = false
    replace(storage, "writeTable", function(path, data, ...)
        local ok, err = write(path, data, ...)
        if path == plugin.settings_file and ok and not failed then
            failed = saved(plugin).features.backup_probe == "archive"
            error("fixture interrupted after settings write", 0)
        end
        return ok, err
    end, function() tap("Restore") end)
    top("Restore failed:\n\nRestore failed and was rolled back")
    assert(failed and saved(plugin).features.backup_probe == "working")
    assert(not require("libs/libkoreader-lfs").attributes(manager.LOCK_FILE))
    probe(settings, "restore-rollback", saved(plugin).features.backup_probe)
    dismiss("Restore failed:")
    restore()
    tap("Restore")
    top("Restore completed successfully!")
    assert(saved(plugin).features.backup_probe == "archive")
    probe(settings, "restore-complete", saved(plugin).features.backup_probe)
    tap("OK")
end

local function actions(plugin, probe)
    -- Exercise the real template resolution and revert a persisted override.
    local key = "highlight:explain"
    plugin.settings:saveSetting("builtin_action_overrides", {[key]={ skip_domain=true }})
    plugin.settings:flush()
    plugin:showPromptsManager()
    local function explain(i) return i.prompt and i.prompt.id == "explain" end
    local menu = top("Manage Actions")
    local target = row(menu, explain)
    local prompt = menu.item_table[target.idx].prompt
    local template = require("prompts/templates").get("explain")
    assert(prompt.has_override and prompt.skip_domain and prompt.prompt == template)
    press(target, "hold")
    local details = top("Action Details")
    assert(details.text:find(template, 1, true))
    probe(editor, "template-explain", tostring(#template))
    tap("Reset to Default")
    top("Reset this action")
    tap("OK")
    dismiss("Settings reset to default")
    coroutine.yield()
    menu = top("Manage Actions")
    target = row(menu, explain)
    assert(not saved(plugin).builtin_action_overrides[key] and not menu.item_table[target.idx].prompt.has_override)
    probe(editor, "builtin-reset", menu.item_table[target.idx].text)
    press(row(menu, function(i) return i.text == "+ Add Action" end))
    local name = "Compare the narrator's changing perspective across chapters and identify contradictions in character descriptions"
    top("Step 1/3"):setInputText(name)
    tap("Context: Not set")
    tap("○ Highlight")
    for _, flag in ipairs({"☑ Include book info", "☐ Skip language", "☐ Skip domain"}) do
        top("Step 1/3"):onCloseKeyboard()
        tap(flag)
    end
    local input = top("Step 1/3")
    input:onCloseKeyboard()
    assert(input:getInputText() == name)
    local left, right = button("☑ Skip language"), button("☑ Skip domain")
    assert(left.dimen.x + left.dimen.w <= right.dimen.x)
    probe(editor, "action-flags", bounds(left) .. "/" .. bounds(right))
    tap("Next →")
    tap("○ None")
    local body = top("Step 3/4")
    body:setInputText("Summarize ")
    body:onCloseKeyboard()
    tap("Insert...")
    top("Insert Placeholder")
    tap("Selected Text")
    body = top("Step 3/4")
    assert(body:getInputText() == "Summarize {highlighted_text}")
    body:onCloseKeyboard()
    probe(editor, "action-placeholder", bounds(body._input_widget))
    tap("Next →")
    top("Step 4/4")
    tap("Temperature: Global")
    local increment = top().value_widget.frame[1][1][1]
    assert(increment.text == "▲")
    press(increment)
    local spin = top().vgroup[3][1].buttons_layout
    press(spin[#spin][2])
    button("Temperature: 0.8")
    tap("Reasoning:")
    tap("Force OFF")
    tap("Provider: Global")
    tap("○ deepseek")
    tap("Model: deepseek-chat")
    tap("○ deepseek-reasoner")
    local model = button("Model: deepseek-reasoner")
    probe(editor, "action-advanced", bounds(model) .. "/" .. bounds(button("Create")))
    tap("Create")
    dismiss("Action added successfully")
    coroutine.yield()
    local a = saved(plugin).custom_actions[1]
    assert(a.text == name and not a.include_book_context and a.skip_domain and a.skip_language_instruction)
    assert(a.behavior_variant == "none" and a.prompt == "Summarize {highlighted_text}")
    assert(a.api_params.temperature == 0.8 and a.reasoning_config == "off")
    assert(a.provider == "deepseek" and a.model == "deepseek-reasoner")
    menu = top("Manage Actions")
    local long = row(menu, function(i) return i.prompt and i.prompt.text == name end)
    probe(editor, "long-action-row", bounds(long))
    press(long, "hold")
    details = top("Action Details")
    assert(details.text:find(name, 1, true) == 1 and details.text:find(a.prompt, 1, true))
    probe(editor, "long-action-details", name)
    ui:close(details)
    ui:close(menu)
end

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
