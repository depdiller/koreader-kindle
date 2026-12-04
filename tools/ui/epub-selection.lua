local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function center(box)
    return Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) }
end

local function gesture(name, pos)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
    UIManager:forceRePaint()
end

local function findWord(reader, word, linked)
    for y = 16, math.floor(Device.screen:getHeight() * 0.65), 8 do
        for x = 16, Device.screen:getWidth() - 16, 8 do
            local point = Geom:new{ x = x, y = y }
            local hit = reader.document:getWordFromPosition(point, true)
            if hit and hit.word == word then
                if not linked then return point end
                local link = reader.document:getLinkFromPosition(point)
                if link and link ~= "" then return point end
            end
        end
    end
    error("Could not locate EPUB word " .. word)
end

local function select(reader, word, point)
    point = point or findWord(reader, word)
    gesture("hold", point)
    local selected = assert(reader.highlight.selected_text, "Hold did not select " .. word)
    assert(selected.text == word, "Selected the wrong EPUB text: " .. selected.text)
    gesture("hold_release", point)
    return assert(reader.highlight.highlight_dialog, "Selection menu did not open")
end

local function tapButton(dialog, id)
    gesture("tap", center(assert(dialog:getButtonById(id), "Missing control " .. id).dimen))
end

local function lookupButton(dialog, value)
    for row, specs in ipairs(dialog.buttons) do
        for i, spec in ipairs(specs) do
            if spec.text == value then return dialog.buttontable.buttons_layout[row][i] end
        end
    end
end

return function(current_reader, _, output, finish)
    local ok, err = xpcall(function()
        local filename = assert(os.getenv("KINDLE_SELECTION_EPUB"))
        current_reader:onClose()
        ReaderUI:doShowReader(filename)
        UIManager:forceRePaint()
        local reader = assert(ReaderUI.instance)
        assert(reader.document.file == filename and reader.rolling)
        local highlight = reader.highlight
        Device.screen:shot(output .. "/epub-opening-page.png")
        local anchor = findWord(reader, "Anchorage")
        local link = findWord(reader, "Gateway", true)

        tapButton(select(reader, "Anchorage", anchor), "save_book_highlight")
        local saved = assert(reader.annotation.annotations[1])
        local root = select(reader, "Gateway", link)
        assert(highlight.selected_link and highlight.selected_link.xpointer, "EPUB internal link was missed")
        local target = highlight.selected_link.xpointer
        local old_page = reader.rolling.current_page
        assert(lookupButton(root, "Follow Link"), "Fresh selection lost its link action")
        UIManager:close(root)
        UIManager:forceRePaint()

        local visible = assert(highlight:getHighlightVisibleBoxes(1), "Saved EPUB highlight is not visible")
        gesture("tap", center(visible[1]))
        local saved_menu = UIManager:getTopmostVisibleWidget()
        assert(saved_menu and saved_menu.buttons and saved_menu.buttons[1][6].text == "…",
            "Saved EPUB highlight did not open its editor")
        gesture("tap", center(saved_menu.buttontable.buttons_layout[1][6].dimen))
        root = assert(highlight.highlight_dialog)
        assert(not lookupButton(root, "Follow Link"), "Saved text retained another selection's link")
        assert(root:getButtonById("extend_book_selection").enabled)
        Device.screen:shot(output .. "/epub-saved-selection.png")
        UIManager:close(root)
        UIManager:forceRePaint()

        root = select(reader, "Gateway", link)
        local follow = assert(lookupButton(root, "Follow Link"))
        gesture("tap", center(follow.dimen))
        assert(reader.rolling.current_page ~= old_page and reader.rolling.xpointer == target,
            "Following the EPUB link did not navigate to its target")
        local harbour = findWord(reader, "Harbour")
        root = select(reader, "Harbour", harbour)
        assert(saved == reader.annotation.annotations[1])
        Device.screen:shot(output .. "/epub-linked-selection.png")
        UIManager:close(root)
        saved.note = "A note on the opening page."
        highlight:showHighlightNoteOrDialog(1)
        local book_note = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        gesture("tap", center(assert(book_note.button_table:getButtonById("view_note_page")).dimen))
        local preview = assert(book_note._book_passage)
        assert(preview.page == old_page and reader.rolling.xpointer == target)
        preview:onClose()
        assert(UIManager:getTopmostVisibleWidget() == book_note and reader.rolling.xpointer == target)
        book_note:onClose()
        reader:handleEvent(Event:new("SetViewMode", "scroll"))
        reader:handleEvent(Event:new("SetFontSize", 36))
        UIManager:forceRePaint()
        assert(reader.view.view_mode == "scroll")
        local rtl = "مرفأ"
        root = select(reader, rtl)
        assert(highlight.selected_text.text == rtl)
        Device.screen:shot(output .. "/epub-rtl-scroll-selection.png")
        UIManager:close(root)
    end, debug.traceback)
    finish(ok, err)
end
