local dbg = require("dbg")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local fixture, checkAiActions = ...
local assertOnScreen = fixture.lookup.assertOnScreen
local dismissNotification = fixture.lookup.dismissNotification
local tapBox = fixture.lookup.tapBox
local vocabularyRow = fixture.state.vocabularyRow

return function(reader, output, finish, original_selection, on_ready)
    local Viewer = require("koassistant_chatgptviewer")
    local response = "A short definition for the offline fixture."
    local history = require("koassistant_message_history"):new()
    history:addAssistantMessage(response)
    local viewer = Viewer:new{
        title = "Quick Define",
        text = response,
        original_history = history,
        original_highlighted_text = "AI fixture",
        configuration = { features = {
            dictionary_view = true,
            minimal_buttons = true,
            vocab_word_auto_added = true, -- A response may have been stored with an old configuration.
        } },
        _ui = reader,
    }
    local screen = Device.screen
    local function shot(name)
        UIManager:forceRePaint()
        screen:shot(output .. "/ai-dictionary" .. name .. ".png")
    end
    UIManager:show(viewer)
    shot("")
    assert(not vocabularyRow("AI fixture"), "AI dictionary lookup saved a word automatically")
    local toolbar = viewer.button_table
    local copy = assert(toolbar:getButtonById("copy_chat"))
    local button = assert(toolbar:getButtonById("vocab_add"), "AI dictionary manual action disappeared")
    local more = assert(toolbar:getButtonById("dictionary_actions"))
    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local geometry = assert(io.open(output .. "/ai-dictionary-buttons.tsv", "w"))
    geometry:write("id\tx\ty\tw\th\n")
    for _, row in ipairs(toolbar.buttons) do
        for _, spec in ipairs(row) do
            if spec.id then
                local box = toolbar:getButtonById(spec.id).dimen
                assertOnScreen(box)
                assert(box.w >= minimum and box.h >= minimum, "AI dictionary touch target is too small: " .. spec.id)
                geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", spec.id, box.x, box.y, box.w, box.h))
            end
        end
    end
    geometry:close()

    local updates = {}
    local original_log = dbg.v
    dbg.v = function(self, message, update, ...)
        if message == "triggering refresh" then updates[#updates + 1] = update end
        return original_log(self, message, update, ...)
    end
    local ok, err = pcall(function()
        tapBox(more.dimen)
        shot("-more")
        local menu = assert(viewer._actions_menu)
        local box = menu.movable.dimen
        assertOnScreen(box)
        assert(box.w < viewer.frame.dimen.w and box.y + box.h <= more.dimen.y,
            "AI actions menu covers its trigger or spills past the frame")
        assert(not menu:getButtonById("save_to_note"), "AI actions expose unavailable note saving")
        local shown = #updates
        tapBox(Geom:new{ x = viewer.frame.dimen.x + 1, y = viewer.frame.dimen.y + 1, w = 1, h = 1 })
        UIManager:forceRePaint()
        assert(not viewer._actions_menu and UIManager:isWidgetShown(viewer),
            "Dismissing AI actions did not return to the response")
        assert(shown > 0 and #updates > shown, "Missing AI menu refresh")
        local refresh = assert(io.open(output .. "/ai-dictionary-refresh.tsv", "w"))
        refresh:write("phase\tmode\tx\ty\tw\th\n")
        for i, update in ipairs(updates) do
            local r = update.region
            assert(r and r.w * r.h < screen:getWidth() * screen:getHeight(),
                "AI actions refreshed the entire screen")
            refresh:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n",
                i <= shown and "open" or "dismiss", update.mode, r.x, r.y, r.w, r.h))
        end
        refresh:close()
    end)
    dbg.v = original_log
    assert(ok, err)

    tapBox(more.dimen)
    UIManager:forceRePaint()
    local markdown = viewer.render_markdown
    local format = assert(viewer._actions_menu:getButtonById("toggle_markdown"))
    tapBox(format.dimen)
    assert(viewer.render_markdown ~= markdown and not viewer._actions_menu,
        "Format switch did not stay in the response")
    viewer.selection_data = {}
    viewer.configuration.document_path = "/offline/original-book.epub"
    viewer:saveToNote()
    dismissNotification("The original book is no longer open")
    viewer.selection_data = nil
    viewer.configuration.document_path = nil

    viewer.original_history = nil
    tapBox(copy.dimen)
    shot("-error")
    dismissNotification("No response to copy")
    viewer.original_history = history
    local live_selection = reader.highlight.selected_text
    reader.highlight.selected_text = original_selection
    viewer.configuration.document_path = "/offline/original-book.epub"
    viewer.selection_data = original_selection
    tapBox(button.dimen)
    reader.highlight.selected_text = live_selection
    assert(not vocabularyRow("AI fixture"), "An old AI response borrowed the live book's source")
    dismissNotification("Select text in a book to save its source.")
    reader:handleEvent(Event:new("WordLookedUp", "AI verified source", "Fixture", true, {
        document_path = reader.document.file, selection = original_selection,
    }))
    assert(not vocabularyRow("AI verified source"), "A manual lookup created a word without a definition")
    local notes = assert(package.loaded.vocab_notes)
    viewer._vocabulary_entry = notes.capture("AI fixture", nil, reader, original_selection)
    tapBox(button.dimen)
    local anchored = assert(notes.getCard("AI fixture"))
    assert(anchored.note == response and notes.resolveSource(anchored, reader) == original_selection.pos0)
    UIManager:close(UIManager:getTopmostVisibleWidget())
    shot("-saved")
    assert(button.text == "Add to Vocabulary" and button.enabled, "Saving replaced the AI Add command")
    tapBox(more.dimen)
    local menu = assert(viewer._actions_menu)
    local view = assert(menu:getButtonById("vocab_view"), "Saved AI result does not offer View card")
    view.callback()
    local saved_card = UIManager:getTopmostVisibleWidget()
    assert(saved_card.title == "AI fixture" and saved_card.scroll_text_w.text_widget.definition_source.text:find("Dict AI", 1, true))
    saved_card:onClose()
    tapBox(more.dimen)
    menu = assert(viewer._actions_menu)
    UIManager:close(viewer)
    assert(not UIManager:isWidgetShown(menu), "AI dictionary left its actions menu open")
    checkAiActions(reader, output, Viewer, shot, screen, minimum, on_ready)
end
