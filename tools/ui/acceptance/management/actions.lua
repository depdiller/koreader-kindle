local controls = ...
local ui = controls.ui
local editor = controls.editor
local top = controls.top
local bounds = controls.bounds
local press = controls.press
local button = controls.button
local tap = controls.tap
local dismiss = controls.dismiss
local row = controls.row
local saved = controls.saved

return function(plugin, probe)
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
