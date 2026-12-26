local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Bidi = require("ui/bidi")
local Size = require("ui/size")
local Screen = require("device").screen
local time = require("ui/time")
local ButtonDialog = require("ui/widget/buttondialog")
local Layout = require("kindle_action_layout")
local gettext = require("gettext")

local function top()
    UI:forceRePaint()
    return UI:getTopmostVisibleWidget()
end

local function gesture(kind, pos, fields)
    local event = fields or {}
    event.ges, event.pos, event.time = kind, pos, time.now()
    UI:sendEvent(Event:new("Gesture", event))
    UI:forceRePaint()
end

local function inside(box)
    assert(box.w > 0 and box.h > 0 and box.x >= 0 and box.y >= 0
        and box.x + box.w <= Screen:getWidth() and box.y + box.h <= Screen:getHeight())
    return ("%d,%d,%d,%d"):format(box.x, box.y, box.w, box.h)
end

local function press(box, x, kind)
    gesture(kind or "tap", Geom:new{
        x = box.x + (x or math.floor(box.w / 2)), y = box.y + math.floor(box.h / 2),
    })
end

local function close(widget, owner)
    assert(top() == widget)
    UI:close(widget)
    assert(not UI:isWidgetShown(widget) and top() == owner)
end

local languages = {
    en = { "Open", "Compare the words in the following chapter and explain the final sentence. " },
    ru = { "Открыть", "Сопоставьте слова из следующей главы и объясните последнее предложение. " },
    de = { "Öffnen", "Vergleiche die Wörter des nächsten Kapitels und erkläre den letzten Satz. " },
    zh = { "打开", "请对比下一章出现的词语，仔细说明最后一句话和整个故事之间的关系。 " },
    ar = { "فتح", "قارن الكلمات في الفصل التالي واشرح معنى الجملة الأخيرة من الكتاب. " },
}

-- Each row contains an explicitly truncated native Button and its enabled peer.
-- The two last rows exercise disabled input and the project's ellipsis renderer.
local function grid(lang)
    local short, long = unpack(languages[lang])
    long = long:rep(12)
    local rows, calls, metrics = {}, {}, {}
    local function cell(id, label, size)
        return { id = id, text = label, font_size = size, avoid_text_truncation = false,
            callback = function() calls[#calls + 1] = "tap-" .. id end,
            hold_callback = function() calls[#calls + 1] = "hold-" .. id end }
    end
    local fonts = { 14, 16, 18, 20, 24 }
    for i, size in ipairs(fonts) do
        rows[i] = { cell("long" .. i, long, size), cell("short" .. i, short, size) }
    end
    local disabled = cell("disabled", short, 16)
    disabled.enabled = false
    rows[#rows + 1] = { disabled }
    local wrapped = cell("wrapped", long, 18)
    local width = math.floor(Screen:getWidth() * 0.88)
    local labels = Layout.selectionRows({}, { wrapped }, width, nil, true)
    rows[#rows + 1] = labels[1]
    local dialog = ButtonDialog:new{ buttons = rows, width = width }
    Layout.installWrappedLabels(dialog)
    UI:show(dialog)
    assert(top() == dialog and not dialog.cropping_widget)
    local function check(button, kind, x)
        local before = #calls
        press(button.dimen, x, kind)
        assert(top() == dialog and #calls == before + 1)
    end
    for i, size in ipairs(fonts) do
        local first, second = dialog:getButtonById("long" .. i), dialog:getButtonById("short" .. i)
        local a, b = first.dimen, second.dimen
        assert(first.label_widget.face.orig_size == size and first.label_widget:isTruncated())
        assert(second.label_widget.face.orig_size == size and not second.label_widget:isTruncated())
        assert(a.y == b.y and (a.x > b.x) == (lang == "ar"))
        local left, right = a, b
        if a.x > b.x then left, right = b, a end
        assert(right.x - left.x - left.w == Size.line.medium)
        metrics[#metrics + 1] = size .. "=" .. inside(a) .. "/" .. inside(b)
        for _, edge in ipairs({ 0, 1 }) do
            check(first, "tap", edge * (a.w - 1))
            assert(calls[#calls] == "tap-long" .. i)
            check(second, "hold", edge * (b.w - 1))
            assert(calls[#calls] == "hold-short" .. i)
        end
        local n = #calls
        press(left, left.w)
        -- GestureDetector gives taps zero area. Geom:contains includes the trailing edge.
        assert(#calls == n + 1 and calls[#calls] == (a.x < b.x and "tap-long" or "tap-short") .. i)
        if Size.line.medium > 1 then
            press(left, left.w + 1)
            assert(#calls == n + 1)
        end
        assert(top() == dialog)
    end
    local inactive = dialog:getButtonById("disabled")
    local before = #calls
    press(inactive.dimen)
    press(inactive.dimen, 0, "hold")
    assert(#calls == before)
    local button = dialog:getButtonById("wrapped")
    local label = button.label_widget
    assert(label.text == long and label.line_with_ellipsis and label:getVisLineCount() == 3)
    check(button, "tap", 0)
    assert(calls[#calls] == "tap-wrapped")
    return dialog, table.concat(metrics, ";") .. ";" .. inside(button.dimen) .. ";" .. #calls
end

local function project(reader, point, lang, probe)
    local highlight = reader.highlight
    local factories = highlight._highlight_buttons
    local saved = {}
    for id, factory in pairs(factories) do
        if id == "koassistant_dialog" or id:match("^90_%d+_koassistant_") then
            saved[id], factories[id] = factory, nil
        end
    end
    local id, other = "90_101_koassistant_long_label", "90_999_koassistant_label_spacer"
    local title, calls = languages[lang][2]:rep(32), 0
    factories[id] = function()
        return { id = id, text = title, callback = function() calls = calls + 1 end }
    end
    factories[other] = function() return { text = languages[lang][1], callback = function() end } end
    local ok, err = pcall(function()
        gesture("hold", point)
        gesture("hold_release", point)
        local root = assert(highlight.highlight_dialog)
        press(root:getButtonById("highlight_ai").dimen)
        local menu = top()
        local action = assert(menu:getButtonById(id))
        local label = action.label_widget
        assert(label.line_with_ellipsis and label.text == title and label.face.orig_size == 18)
        assert(label.alignment == (lang == "ar" and "right" or "left"))
        assert(label:getSize().h <= action.dimen.h and calls == 0)
        probe("native.button-controls/button-and-button-table-with-overlay", "project-ellipsis-" .. lang,
            inside(action.dimen) .. "/" .. label:getAllLineCount())
        press(action.dimen)
        local full = top()
        assert(full ~= menu and full.text == title and calls == 0)
        local text = full.scroll_text_w.text_widget
        assert(text:getAllLineCount() > text:getVisLineCount())
        full.scroll_text_w:scrollToBottom()
        assert(select(2, text:getVisibleHeightRatios()) == 1)
        probe("native.button-controls/button-and-button-table-with-overlay", "project-full-" .. lang,
            tostring(text.virtual_line_num))
        press(full.button_table:getButtonById("close_full_action").dimen)
        assert(top() == menu and calls == 0)
        highlight:onClose()
        assert(top() == reader and not UI:isWidgetShown(menu))
    end)
    factories[id], factories[other] = nil, nil
    for key, factory in pairs(saved) do factories[key] = factory end
    assert(ok, err)
end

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

-- Hold only the thumbnail completion. Ownership, viewport events and cleanup
-- run through the installed Passage and the live Reader's UIManager.
local function rotate(reader, probe, finish)
    local passage = require("kindle_vocab_passage")
    local mode = Screen:getRotationMode()
    local thumb = reader.thumbnail
    local saved = rawget(thumb, "getPageThumbnail")
    local function open()
        local batch, callback
        thumb.getPageThumbnail = function(_, page, w, h, request, ready)
            assert(page == 1 and w > 0 and h > 0)
            batch, callback = request, ready
        end
        local ok, view = pcall(passage.show, reader, reader, 1, reader.document:getPageCount(),
            function() return true end)
        thumb.getPageThumbnail = saved
        assert(ok, view)
        assert(batch and callback and reader._book_passage == view and top() == view)
        return view, batch, callback
    end
    local function afterRotation(action)
        -- Finish the rotation and any deferred close before the next gesture.
        -- On a fast machine both callbacks can share one event-loop tick.
        UI:forceRePaint()
        UI:tickAfterNext(function()
            UI:forceRePaint()
            local ok, err = xpcall(action, debug.traceback)
            if not ok then finish(false, err) end
        end)
    end
    local old, request, late = open()
    local deadline = assert(request.timeout or old.page_timeout)
    assert(old.status and not old.image)
    probe("reader.scrollable-quote/selection-and-embedded-quote", "preview-before-rotation",
        tostring(old.status.text))
    UI:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    afterRotation(function()
        assert(Screen:getRotationMode() ~= mode and not UI:isWidgetShown(old) and not reader._book_passage)
        assert(not old.page_request and not old.page_timeout and not (old.requests and old.requests.pending))
        for _, task in ipairs(UI._task_queue) do assert(task.action ~= deadline) end
        local new, batch, ready = open()
        assert(new ~= old and request ~= batch)
        late(setmetatable({}, { __index = function() error("Obsolete tile consumed") end }), request, true)
        assert(top() == new and reader._book_passage == new and not old.image and not new.image)
        assert((new.requests and new.requests.pending or new.page_request) == batch)
        probe("reader.scrollable-quote/selection-and-embedded-quote", "preview-replaced-after-rotation",
            tostring(new.status.text))
        ready(nil, batch, true)
        assert(new.status.text == gettext("Unable to display page. Tap to retry."))
        probe("reader.scrollable-quote/selection-and-embedded-quote", "preview-current-completion",
            tostring(new.status.text))
        new:onClose()
        assert(top() == reader and not reader._book_passage)
        UI:broadcastEvent(Event:new("SetRotationMode", mode))
        afterRotation(function()
            assert(Screen:getRotationMode() == mode and top() == reader)
            finish(true)
        end)
    end)
end

return function(reader, point, probe, finish)
    local language = gettext.current_lang
    local function setLocale(lang, catalog)
        local mirrored = Bidi.mirroredUILayout()
        Bidi.setup(lang)
        gettext.changeLang(catalog or lang)
        -- Switching direction in a live reader also moves its footer.
        if mirrored ~= Bidi.mirroredUILayout() then
            UI:setDirty(reader, "ui")
            UI:forceRePaint()
        end
    end
    local ok, err = pcall(function()
        for _, lang in ipairs({ "en", "ru", "de", "zh", "ar" }) do
            setLocale(lang, lang == "zh" and "zh_CN")
            assert(Bidi.mirroredUILayout() == (lang == "ar"))
            local dialog, metrics = grid(lang)
            probe("native.button-controls/button-and-button-table-with-overlay", "native-grid-" .. lang, metrics)
            close(dialog, reader)
            project(reader, point, lang, probe)
            quotes(reader, point, lang, probe)
        end
    end)
    setLocale(language)
    assert(ok, err)
    rotate(reader, probe, finish)
end
