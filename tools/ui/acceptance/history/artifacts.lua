local controls = ...
local UI = controls.UI
local top = controls.top
local tap = controls.tap
local button = controls.button
local bounds = controls.bounds
local replace = controls.replace
local book = controls.book
local clear = controls.clear
local metadata = controls.metadata

return function(reader, probe)
    local state = "assistant.artifacts/collections-artifacts-and-pinned"
    local Browser = require("koassistant_artifact_browser")
    local Pins = require("koassistant_pinned_manager")
    local Cache = require("koassistant_action_cache")
    local plugin = reader.koassistant
    local path = book("Atlas")
    local base = top()
    G_reader_settings:saveSetting("koassistant_artifact_index", {})
    Browser:showArtifactBrowser()
    local empty = top()
    assert(empty.text:find("No artifacts yet.", 1, true))
    probe(state, "artifacts-empty", bounds(empty))
    UI:close(empty)
    Browser:showPinnedList({}, "Pinned", path)
    assert(top().text == "No pinned artifacts.")
    probe(state, "pins-empty", bounds(top()))
    UI:close(top())
    local entries, sections = {}, {}
    for i = 1, 36 do
        local entry = {name = "Survey " .. i, id = "survey-" .. i, result = "Local findings " .. i,
            timestamp = 1700000000 + i, action_text = "Survey", model = "local"}
        entries[i] = entry
        sections[i] = {key = entry.id, label = entry.name, data = entry}
        assert(Pins.addPin(Pins.GENERAL_KEY, entry))
    end
    assert(Pins.addPin(Pins.MULTI_BOOK_KEY, entries[1]))
    assert(Pins.addPin(path, entries[2]))
    replace(os, "time", function() return 1700000000 end, function()
        assert(Cache.setSummaryCache(path, "Atlas summary", 1, {model = "local"}))
    end)
    Browser:showArtifactBrowser()
    local mixed = top()
    assert(#mixed.item_table == 3 and mixed.item_table[3].text:find("Atlas"))
    probe(state, "artifacts-mixed", mixed.item_table[3].mandatory)
    local selector = tap(mixed.item_group[3])
    assert(#selector.buttontable.buttons_layout >= 3)
    probe(state, "artifacts-book", bounds(selector))
    clear(mixed)
    local pins = tap(mixed.item_group[1])
    assert(#pins.item_table == 36 and pins.item_table[1].text:find("Survey 36"))
    probe(state, "pins-long", pins.item_table[1].text)
    pins:onNextPage()
    assert(top() == pins and pins.page == 2)
    probe(state, "pins-second", pins.item_group[1].entry.text)
    local expected = pins.item_group[1].entry.text
    for _, mode in ipairs({"reader","library","reopen"}) do
        local function open()
            local viewer = tap(pins.item_group[1])
            assert(viewer.simple_view and viewer._book_open == (mode == "reader"))
            assert(viewer.title:find(expected, 1, true) and viewer.text:find("Local findings"))
            probe(mode == "reader" and metadata or state, "pinned-" .. mode, viewer.title)
            viewer:onClose()
            assert(top() == pins and pins.page == 2)
        end
        if mode == "reader" then open() else replace(plugin, "ui", {}, open) end
    end
    clear(base)
    local function group(label, show)
        show()
        local panel = top()
        local first = button(panel, "Survey 1")
        assert(first.enabled ~= false and button(panel, "Survey 36"))
        probe(state, "collection-" .. label:gsub("_", "-"), bounds(first))
        local selected = tap(first)
        assert(selected.simple_view and selected.text == "Local findings 1")
        probe(state, "collection-entry-" .. label:gsub("_", "-"), selected.title)
        clear(base)
    end
    for _, key in ipairs({"xray","summary","analyze","key_arguments","discussion_questions","generate_quiz","extract_insights"}) do
        assert(Cache.SECTION_TYPE_LABELS[key])
        group(key, function()
            if key == "xray" then
                Browser:_showSectionXrayGroupPopup(sections, path, "Atlas", plugin)
            else
                Browser:_showSectionGroupPopup(sections, path, "Atlas", plugin, key)
            end
        end)
    end
    group("wiki", function() Browser:_showWikiGroupPopup(sections, path, plugin, "Atlas") end)
    group("pinned", function() Browser:_showPinnedGroupPopup(entries, path, "Atlas") end)
end
