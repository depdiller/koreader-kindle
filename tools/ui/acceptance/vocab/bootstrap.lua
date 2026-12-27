local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local controls, layout = ...
local center = controls.center
local gesture = controls.gesture
local openWords = controls.openWords
local override = controls.override
local top = controls.top
local geometry = layout.geometry
local strip = layout.strip

return function(reader, probe)
    local first = openWords(reader)
    local class, plugin = getmetatable(first), first.vocabbuilder
    assert(#first.layout == 1)
    local back = strip(first, "bottom", {{"Return", true}}, true)[1]
    probe("vocabulary.words/empty-one-page-and-multipage", "empty-list", geometry(back))
    gesture("tap", Geom:new{x = back.dimen.x, y = center(back.dimen).y})
    assert(top() == reader and not UIManager:isWidgetShown(first))
    -- Count direct calls in the window builder, excluding nested native widget construction.
    for _, spec in ipairs({
        {"titlebar", 1}, {"verticalspan", 2}, {"linewidget", 2}, {"horizontalgroup", 1},
        {"verticalgroup", 4}, {"container/bottomcontainer", 1}, {"overlapgroup", 1},
        {"container/framecontainer", 1}, {"container/centercontainer", 1},
    }) do
        local constructor = require("ui/widget/" .. spec[1])
        for index = 1, spec[2] do
            local w = class:new{title = first.title, vocabbuilder = plugin, ui = reader}
            plugin.widget = w
            local function show()
                if plugin.showVocabularyWidget then plugin:showVocabularyWidget(w) else UIManager:show(w) end
            end
            local old, calls = constructor.new, 0
            local frame, title, content, keys = w[1], w.title_bar, w.main_content, w.key_events
            local label = spec[1]:gsub("container/", "") .. "-" .. index
            override(constructor, "new", function(self, ...)
                local caller = debug.getinfo(2, "S").source
                local native_builder = caller:match("27%-vocab%-anki%.lua$") and debug.getinfo(3, "f").func == pcall
                if self == constructor and (native_builder or caller:match("/kindlehf/vocabulary/window%.lua$")) then
                    calls = calls + 1
                    if calls == index then error("injected " .. label) end
                end
                return old(self, ...)
            end, show)
            assert(calls == index and top() == w and not w._anki_patched and w[1] == frame
                and w.title_bar == title and w.main_content == content and w.key_events == keys, label)
            probe("vocabulary.words/initialization-and-retry", label .. "-native", tostring(calls))
            UIManager:close(w)
            show()
            assert(top() == w and w._anki_patched and w._view_mode == "list")
            probe("vocabulary.words/initialization-and-retry", label .. "-retry", w._view_mode)
            w:onClose()
        end
    end
end
