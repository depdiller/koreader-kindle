local controls = ...
local ui = controls.ui
local setup = controls.setup
local top = controls.top
local bounds = controls.bounds
local press = controls.press
local button = controls.button
local tap = controls.tap
local dismiss = controls.dismiss
local row = controls.row
local saved = controls.saved
local replaceQuery = controls.replaceQuery

return function(plugin, probe)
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
    for _, success in ipairs({true, false}) do
        local observed
        local restore = replaceQuery(function(messages, config, callback)
            observed = config
            callback(success, success and "Connection successful" or nil, "offline")
        end)
        local ok, err = xpcall(function()
            plugin:testProviderConnection()
            dismiss("Testing connection...")
            -- The connection probe sends on a 100 ms timer.
            coroutine.yield(0.15)
        end, debug.traceback)
        restore()
        assert(ok, err)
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
