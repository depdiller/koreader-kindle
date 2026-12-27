local controls = ...
local setup = controls.setup
local settings = controls.settings
local top = controls.top
local bounds = controls.bounds
local press = controls.press
local button = controls.button
local tap = controls.tap
local dismiss = controls.dismiss
local saved = controls.saved

return function(plugin, probe)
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
