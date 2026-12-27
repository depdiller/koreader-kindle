local Device = require("device")
local UIManager = require("ui/uimanager")

return function(widget, output)
    local class = getmetatable(widget)
    local plugin = widget.vocabbuilder
    widget:onClose()
    local probe = class:new{ title = widget.title, vocabbuilder = plugin, ui = widget.ui }
    plugin.widget = probe
    local function showProbe()
        if plugin.showVocabularyWidget then
            plugin:showVocabularyWidget(probe)
        else
            UIManager:show(probe) -- legacy distribution
        end
    end
    local original = {}
    for key, value in pairs(probe) do original[key] = value end
    local gestures, swipe = probe.ges_events, probe.ges_events.Swipe
    local key_events = probe.key_events
    local close, back = key_events.Close, key_events.Back
    local footer = probe.refreshFooter
    local calls = 0
    probe.refreshFooter = function(self)
        calls = calls + 1
        footer(self)
        error("WORD_FOOTER_INJECTED_FAILURE")
    end
    showProbe()
    local restored = not probe._anki_patched and probe.key_events == key_events
        and key_events.Close == close and key_events.Back == back
    for _, key in ipairs({1, "dimen", "title_bar", "page_info", "main_content", "footer_left",
        "width_widget", "item_width", "covers_fullscreen"}) do
        restored = restored and probe[key] == original[key]
    end
    local metrics = assert(io.open(output .. "/vocabulary-bootstrap.tsv", "w"))
    metrics:write("stage\tfooter_calls\trestored\tvisible\n")
    metrics:write(("failure\t%d\t%s\t%s\n"):format(calls, tostring(restored),
        tostring(UIManager:getTopmostVisibleWidget() == probe)))
    metrics:close()
    assert(calls == 1 and restored and UIManager:getTopmostVisibleWidget() == probe,
        "WORD_WINDOW_LEFT_PARTIALLY_PATCHED")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-bootstrap-native.png")
    UIManager:close(probe)
    probe.refreshFooter = function(self)
        calls = calls + 1
        return footer(self)
    end
    showProbe()
    assert(calls == 2 and probe._anki_patched and probe._view_mode == "list"
        and UIManager:getTopmostVisibleWidget() == probe, "Vocabulary did not patch the same window on retry")
    assert(probe.ges_events ~= gestures and gestures.Swipe == swipe and probe.ges_events.Swipe ~= swipe,
        "Binding Vocabulary mutated the original swipe map")
    probe.refreshFooter = original.refreshFooter
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-bootstrap-retry.png")
    metrics = assert(io.open(output .. "/vocabulary-bootstrap.tsv", "a"))
    metrics:write(("retry\t%d\t%s\t%s\n"):format(calls, tostring(probe._anki_patched),
        tostring(UIManager:getTopmostVisibleWidget() == probe)))
    metrics:close()
    return probe
end
