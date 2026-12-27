local Geom = require("ui/geometry")
local UI = require("ui/uimanager")

local fixture = ...
local close = fixture.close
local gesture = fixture.gesture
local inside = fixture.inside
local languages = fixture.languages
local press = fixture.press
local top = fixture.top

local function quoted(owner, scroll, passage, name, probe)
    assert(top() == owner)
    local text, html = scroll.text_widget, scroll.htmlbox_widget
    assert((text and scroll.text or owner.text):find(passage, 1, true))
    local function offset()
        if text then return text.virtual_line_num - 1 end
        return math.floor(scroll.v_scroll_bar.low * html.dimen.h * html.page_count + 0.5)
    end
    local last = text and text:getAllLineCount() - text:getVisLineCount()
        or html.dimen.h * (html.page_count - 1)
    local step = text and scroll:getLineHeight() or 1
    local area = scroll.dimen
    local distance = math.floor(area.h / (3 * step)) * step
    assert(offset() == 0 and last > distance / step and distance > 0, name)
    probe("reader.scrollable-quote/selection-and-embedded-quote", name .. "-start",
        inside(area) .. "/" .. last)
    local start = Geom:new{ x = area.x + math.floor(area.w / 2), y = area.y + math.floor(area.h * 0.7) }
    local function above(pixels)
        return Geom:new{ x = start.x, y = start.y - pixels }
    end
    gesture("touch", start)
    gesture("pan", above(distance), { start_pos = start, direction = "north", distance = distance })
    assert(offset() == distance / step and top() == owner, name .. " pan " .. offset())
    gesture("pan_release", above(distance + step), { start_pos = start, direction = "north" })
    assert(offset() == distance / step + 1 and top() == owner, name .. " release " .. offset())
    probe("reader.scrollable-quote/selection-and-embedded-quote", name .. "-pan", tostring(offset()))
    -- Keep both ends of each swipe on the panel, including the final partial page.
    local stride = 2 * distance
    while offset() < last do
        local expected = math.min(last, offset() + stride / step)
        gesture("swipe", start, { end_pos = above(stride), distance = stride, direction = "north" })
        assert(offset() == expected, name .. " swipe " .. offset() .. "/" .. expected)
    end
    assert(offset() == last and top() == owner, name .. " end " .. offset() .. "/" .. last)
    probe("reader.scrollable-quote/selection-and-embedded-quote", name .. "-end", tostring(offset()))
    gesture("swipe", above(distance), { end_pos = start, distance = distance, direction = "south" })
    assert(offset() == last - distance / step and top() == owner, name .. " reverse")
end

local function quotes(reader, point, lang, probe)
    local notes = require("vocab_notes")
    local highlight = reader.highlight
    highlight:onHold(nil, { pos = point })
    local selected = assert(highlight.selected_text)
    local entry = notes.capture("reader-" .. lang, "The person reading.", reader, selected)
    highlight:clear()
    entry.prev_context = languages[lang][2]:rep(54)
    entry.next_context = " " .. languages[lang][2] .. "End."
    entry.time = 1700000000
    local passage = entry.prev_context .. "【" .. selected.text .. "】" .. entry.next_context
    assert(entry.source and notes.saveDefinition(entry))
    assert(require("vocab_card")(entry.word, reader, reader))
    local card = top()
    assert(card.quote == passage)
    local definition = card.scroll_text_w.text_widget
    local line = definition.virtual_line_num
    quoted(card, card.source_quote[1], passage, "vocabulary-" .. lang, probe)
    assert(definition.virtual_line_num == line)
    close(card, reader)

    local note = require("kindle_book_passage").viewer:new{
        title = "Book note", text = "Note on this paragraph.", book_passage = passage,
        buttons_table = { { { text = "Close", callback = function() end } } },
    }
    UI:show(note)
    assert(top() == note and note.note_context)
    press(note.button_table:getButtonById("full_book_passage").dimen)
    local viewer = assert(note._book_passage_view)
    quoted(viewer, viewer.scroll_text_w, passage, "notes-" .. lang, probe)
    close(viewer, note)
    assert(not note._book_passage_view)
    close(note, reader)

    local trapper, translator = require("ui/trapper"), require("ui/translator")
    local original = trapper.dismissableRunInSubprocess
    trapper.dismissableRunInSubprocess = function()
        return true, { { { "Fixture translation.", passage } }, nil, "en" }
    end
    local ok, err = pcall(translator._showTranslation, translator, passage, true, "en", "en", false)
    trapper.dismissableRunInSubprocess = original
    assert(ok, err)
    local translation = top()
    assert(translation.original_truncated)
    press(translation.original_preview.dimen)
    viewer = top()
    assert(viewer == translation.child and viewer.text == passage)
    quoted(viewer, viewer.scroll_text_w, passage, "translate-" .. lang, probe)
    close(viewer, translation)
    assert(not translation.child)
    close(translation, reader)

    local answer = require("koassistant_chatgptviewer"):new{
        title = "Chat", text = "Explanation.", original_highlighted_text = passage,
        configuration = { features = { _assistant_passage_preview = true, render_markdown = true } },
    }
    UI:show(answer)
    assert(top() == answer)
    press(answer._passage_button.dimen)
    viewer = top()
    assert(viewer ~= answer and viewer.scroll_text_w.htmlbox_widget)
    quoted(viewer, viewer.scroll_text_w, passage, "assistant-" .. lang, probe)
    close(viewer, answer)
    close(answer, reader)
end

return quotes
