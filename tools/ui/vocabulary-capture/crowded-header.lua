local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local BD = require("ui/bidi")
local RenderText = require("ui/rendertext")
local TitleBar = require("ui/widget/titlebar")

local session = ...
local openSaved = session.cards.openSaved
local turnCard = session.cards.turnCard
local gesture = session.gestures.gesture
local shot = session.gestures.shot
local tap = session.gestures.tap
local top = session.gestures.top
local menuToTitle = session.header.menuToTitle
local registerCard = session.header.registerCard
local notes = session.notes
local output = session.output

return function(seed, parent)
    local word = "Rindfleischetikettierungsüberwachungsaufgabenübertragungsgesetz"
    local unbroken = word:rep(3)
    local long = unbroken .. "\n\n" .. [[
A title for a law assigning responsibility for checking how beef is labelled. The compound names both the work to be done and the legal act that delegates it.

In a German compound, the final element usually tells you what kind of thing the whole word denotes. Here, Gesetz means law. Aufgabenübertragung means the transfer of duties or responsibilities. The earlier words tell you which duties are being transferred.

Rindfleisch is beef. Etikettierung covers the information put on a label, including information that lets someone trace a product to its origin. Überwachung is the work of checking that the rules are followed. Taken together, these elements describe the oversight of beef labelling.

A reader might see the full title in a discussion of legislation, followed by a shorter name or an abbreviation. The title by itself says little about how the checks are carried out. It identifies the area of responsibility and signals that the text concerns its assignment.

Another way to read the compound is to start at the right and ask one question at a time. What is it? A law. What does it do? It assigns duties. Which duties? Oversight. Oversight of what? The labelling of beef. The same information takes an entire phrase to express in English.

The word can be discussed as an example of compounding even when the law itself is not the subject of the text.]]
    local short = "A law assigning responsibility for monitoring beef labelling."
    local timestamp = os.time()
    for index = 1, 12 do
        assert(notes.saveDefinition{
            word = word, note = index == 1 and long or short,
            source = seed.source, book_title = seed.book_title, time = timestamp - index,
            definition_kind = "dictionary", definition_word = "Rindfleischetikettierung",
        })
    end
    local card = openSaved(word, parent)
    assert(card.title == "Details" and not card.titlebar.title_widget:isTruncated()
        and card.text:find(word, 1, true) and card.scroll_text_w.v_scroll_bar)
    local textbox = card.scroll_text_w.text_widget
    assert(textbox.text:find(unbroken, 1, true))
    assert(RenderText:sizeUtf8Text(0, nil, textbox.face, unbroken).x > textbox.width,
        "The definition fixture must force an unbroken word to wrap")
    shot(output, "header-long-word-and-definition")
    assert(not registerCard(card, "header-long-word-and-definition"))
    local schedule_y = card.schedule_widget.dimen.y
    card.scroll_text_w:scrollToBottom()
    shot(output, "header-long-word-scrolled")
    assert(card.schedule_widget.dimen.y == schedule_y and card.scroll_text_w.v_scroll_bar.high == 1,
        "Review time should stay above Edit definition while scrolling")
    local arrow_x, arrow_y = card.next_card.image.dimen.x, card.next_card.image.dimen.y
    for index = 2, 12 do
        card = turnCard(card, "next_card")
        assert(card.navigation.index == index)
        UIManager:forceRePaint()
        assert(card.next_card.image.dimen.x == arrow_x and card.next_card.image.dimen.y == arrow_y,
            "Arrow moved as the index or definition length changed")
    end
    assert(not card.next_card.enabled and card.previous_card.enabled)
    assert(not card.titlebar.title_widget:isTruncated())
    shot(output, "header-last-of-twelve")
    assert(not registerCard(card, "header-last-of-twelve"))
    local close = card.titlebar.right_button.dimen
    gesture("tap", Geom:new{ x = close.x + close.w - 2, y = close.y + 2 })
    assert(top() == parent and not UIManager:isWidgetShown(card))
    local original_font = G_reader_settings:readSetting("dict_font_size")
    G_reader_settings:saveSetting("dict_font_size", 32)
    BD.invert()
    local ok, err = pcall(function()
        local mirrored = openSaved(word, parent)
        shot(output, "header-mirrored-large-font")
        assert(menuToTitle(mirrored.titlebar) == TitleBar.title_h_padding,
            "The menu-to-title gap must mirror in RTL")
        local close_box = mirrored.titlebar.right_button.dimen
        local next_box = mirrored.next_card.dimen
        local count_box = mirrored.titlebar.page_label.dimen
        local prev_icon = mirrored.previous_card.image.dimen
        local next_icon = mirrored.next_card.image.dimen
        assert(close_box.x + close_box.w + 2 == next_box.x
            and next_icon.x + next_icon.w < count_box.x and count_box.x + count_box.w < prev_icon.x,
            "The enlarged pager should fit and mirror its controls around the counter")
        tap(count_box)
        assert(top() == mirrored)
        tap(next_icon)
        mirrored = top()
        assert(mirrored.navigation.index == 2, "Left arrow should advance when mirrored")
        UIManager:forceRePaint()
        tap(mirrored.titlebar.right_button.image.dimen)
        assert(top() == parent)
    end)
    BD.resetInvert()
    if original_font then
        G_reader_settings:saveSetting("dict_font_size", original_font)
    else
        G_reader_settings:delSetting("dict_font_size")
    end
    assert(ok, err)
    UIManager:setDirty("all", "ui")

    local sentence = "The market was already closing by the time we reached the square."
    local note = "We arrived at the square when the market was about to close."
    assert(notes.saveDefinition{
        word = sentence, note = note,
        source = seed.source, book_title = seed.book_title, time = timestamp,
    })
    card = openSaved(sentence, parent)
    assert(card.text == sentence .. "\n\n" .. note and not card.scroll_text_w.text_widget.definition_source,
        "A card without provenance should show its definition with no source row")
    shot(output, "header-long-selection")
    registerCard(card, "header-long-selection")
    card:onClose()
    assert(top() == parent)
end
