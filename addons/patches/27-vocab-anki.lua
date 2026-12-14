local logger = require("logger")
local util = require("util")
logger.info("Applying vocab anki patch")

local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local RenderText = require("ui/rendertext")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconButton = require("ui/widget/iconbutton")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local TextViewer = require("ui/widget/textviewer")
local InputDialog = require("ui/widget/inputdialog")
local Event = require("ui/event")
local Utf8Proc = require("ffi/utf8proc")
local GestureRange = require("ui/gesturerange")
local CheckMark = require("ui/widget/checkmark")
local Notification = require("ui/widget/notification")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local SQ3 = require("lua-ljsqlite3/init")
local DataStorage = require("datastorage")
local _ = require("gettext")
local T = require("ffi/util").template
local Windows = require("vocab_windows")
local Ownership = require("kindle_dialog_ownership")
local Layout = require("kindle_action_layout")
local Quote = require("kindle_quote_style")
local Passage = require("kindle_vocab_passage")

local db_location = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"

local card_word_face = Font:getFace("tfont", 26)
local card_note_face = Font:getFace("cfont", 20)
local empty_sub_face = Font:getFace("xx_smallinfofont")
local subtitle_color = Blitbuffer.COLOR_GRAY_6

local list_word_face = Font:getFace("cfont", 18)
local list_info_face = Font:getFace("cfont", 14)

local FLOAT_MARGIN = Screen:scaleBySize(16)

local function completeCards(conn)
    return package.loaded.vocab_notes.completeCardCondition(conn)
end

local function formatTimeUntil(future_time)
    local diff = future_time - os.time()
    if diff <= 0 then return _("now") end
    if diff < 60 then return T(_("%1s"), diff) end
    if diff < 3600 then return T(_("%1m"), math.floor(diff / 60)) end
    if diff < 86400 then return T(_("%1h"), math.floor(diff / 3600)) end
    return T(_("%1d"), math.ceil(diff / 86400))
end

local function readVocabulary(action)
    local opened, conn = pcall(SQ3.open, db_location, "ro")
    if not opened then return nil, conn end
    local ok, result = pcall(action, conn)
    pcall(conn.close, conn)
    if not ok then return nil, result end
    return result
end

local function getWords(query)
    return readVocabulary(function(conn)
        local results = conn:exec([[
            SELECT vocabulary.id AS card_id, word, COALESCE(title.name, '') AS book_title, due_time,
                CASE WHEN count(*) OVER (PARTITION BY word) > 1 THEN substr(note, 1, 200) ELSE '' END AS excerpt
            FROM vocabulary LEFT JOIN title ON title_id = title.id
            WHERE COALESCE(filter, 1) = 1 AND ]] .. completeCards(conn) .. [[
            ORDER BY create_time DESC, word, vocabulary.id
        ]])
        local items = {}
        local needle = query and Utf8Proc.lowercase(query, true) or ""
        for i, word in ipairs(results and results.word or {}) do
            if needle == "" or Utf8Proc.lowercase(word, true):find(needle, 1, true) then
                table.insert(items, {
                    id = results.card_id[i], word = word, book_title = results.book_title[i],
                    due_time = tonumber(results.due_time[i]), excerpt = results.excerpt[i],
                })
            end
        end
        return items
    end)
end

local function getDueCardIds(cutoff)
    return readVocabulary(function(conn)
        local results = conn:exec([[
            SELECT vocabulary.id AS card_id FROM vocabulary LEFT JOIN title ON title_id = title.id
            WHERE COALESCE(filter, 1) = 1 AND ]] .. completeCards(conn) .. [[
            AND due_time <= ]] .. cutoff .. [[ ORDER BY due_time, word, vocabulary.id
        ]])
        return results and results.card_id or {}
    end)
end

local function runStatement(conn, sql, ...)
    local stmt = conn:prepare(sql)
    stmt:bind(...)
    local ok, row = pcall(stmt.step, stmt)
    stmt:close()
    if not ok then error(row, 0) end
    return row
end

local function getReviewCard(id, cutoff)
    return readVocabulary(function(conn)
        local row = runStatement(conn, [[
            SELECT word, create_time, review_time, due_time, review_count, streak_count,
                note, source, prev_context, next_context, highlight, title.name, definition_kind, definition_word
            FROM vocabulary LEFT JOIN title ON title_id = title.id
            WHERE vocabulary.id = ? AND due_time <= ? AND COALESCE(filter, 1) = 1
                AND ]] .. completeCards(conn), id, cutoff)
        if not row then return false end
        return {
            id = id, word = row[1], create_time = tonumber(row[2]),
            review_time = tonumber(row[3]), due_time = tonumber(row[4]),
            review_count = tonumber(row[5]) or 0, streak_count = tonumber(row[6]) or 0,
            note = row[7], source = row[8], prev_context = row[9], next_context = row[10],
            highlight = row[11], book_title = row[12], definition_kind = row[13], definition_word = row[14],
        }
    end)
end

local function summary()
    return readVocabulary(function(conn)
        local count, due, next_due = conn:rowexec([[
            SELECT count(*),
                sum(CASE WHEN COALESCE(filter, 1) = 1 AND due_time <= ]] .. os.time() .. [[ THEN 1 ELSE 0 END),
                min(CASE WHEN COALESCE(filter, 1) = 1 AND due_time > ]] .. os.time() .. [[ THEN due_time END)
            FROM vocabulary LEFT JOIN title ON title_id = title.id
            WHERE ]] .. completeCards(conn))
        return { count = tonumber(count) or 0, due = tonumber(due) or 0, next_due = tonumber(next_due) }
    end)
end

local function writeVocabulary(message, write)
    local conn
    local started = false
    local ok, err = pcall(function()
        conn = SQ3.open(db_location, "rw")
        conn:exec("BEGIN IMMEDIATE")
        started = true
        write(conn)
        conn:exec("COMMIT")
    end)
    if conn then
        if not ok and started then pcall(conn.exec, conn, "ROLLBACK") end
        local closed, close_err = pcall(conn.close, conn)
        if not closed then logger.warn("Vocab Anki: failed to close database", close_err) end
    end
    if not ok then
        logger.warn("Vocab Anki: database write failed", err)
        UIManager:show(Notification:new{ text = message })
    end
    return ok
end

local function deleteCards(ids)
    return writeVocabulary(_("Unable to delete vocabulary."), function(conn)
        local stmt = conn:prepare("DELETE FROM vocabulary WHERE id = ?")
        for _, id in ipairs(ids) do
            stmt:bind(id)
            stmt:step()
            stmt:clearbind():reset()
        end
        stmt:close()
    end)
end

local function saveReview(DB, item, is_got)
    local applied
    local saved = writeVocabulary(_("Unable to save review progress."), function(conn)
        -- Grade the answer and schedule shown on this card, even when another device synced during Review.
        local reviewed = {
            review_count = item.review_count, streak_count = item.streak_count,
            review_time = item.review_time, due_time = item.due_time,
        }
        DB:gotOrForgot(reviewed, is_got)
        runStatement(conn, [[
            UPDATE vocabulary
            SET review_count = ?, streak_count = ?, review_time = ?, due_time = ?
            WHERE id = ? AND create_time = ? AND review_time IS ? AND due_time = ?
                AND COALESCE(review_count, 0) = ? AND COALESCE(streak_count, 0) = ?
                AND note IS ? AND source IS ? AND definition_kind IS ? AND definition_word IS ?
                AND COALESCE((SELECT filter FROM title WHERE id = vocabulary.title_id), 1) = 1
        ]], reviewed.review_count, reviewed.streak_count, reviewed.review_time, reviewed.due_time,
            item.id, item.create_time, item.review_time, item.due_time, item.review_count, item.streak_count,
            item.note, item.source, item.definition_kind, item.definition_word)
        applied = tonumber(conn:rowexec("SELECT changes()")) == 1
    end)
    if saved then return applied end
end

local function resetProgress()
    return writeVocabulary(_("Unable to reset review progress."), function(conn)
        runStatement(conn, "UPDATE vocabulary SET review_count = 0, streak_count = 0, due_time = ? WHERE "
            .. completeCards(conn), os.time())
    end)
end

local function touchTarget()
    return math.ceil(9.6 * (Device:getDeviceScreenDPI() or Screen:getDPI()) / 25.4)
end

local action_rule_height = Size.line.medium

local function actionRule(width)
    return LineWidget:new{
        dimen = Geom:new{ w = width, h = action_rule_height },
        background = Blitbuffer.COLOR_GRAY,
    }
end

local ActionButton = Button:extend{}

function ActionButton:init()
    Button.init(self)
    if not self.detail then return end
    local space = self.label_container.dimen.h - self.label_widget:getSize().h
    local face = list_info_face
    if math.ceil(face.ftsize:getHeightAndAscender()) > space then
        local size = TextWidget:getFontSizeToFitHeight("cfont", space, 0)
        face = Font:getFace("cfont", size)
    end
    local detail = TextWidget:new{
        text = self.detail, face = face, fgcolor = subtitle_color, padding = 0,
        max_width = self.label_container.dimen.w,
    }
    self.label_container[1] = VerticalGroup:new{ align = "center", self.label_widget, detail }
end

local function actionRow(width, height, specs)
    local group, buttons = HorizontalGroup:new{ align = "center" }, {}
    local available = width - (#specs - 1) * action_rule_height
    for i, spec in ipairs(specs) do
        local bold = spec[3] == true
        local w = math.floor(i * available / #specs) - math.floor((i - 1) * available / #specs)
        local button = ActionButton:new{
            text = spec[1], detail = spec.detail, callback = spec[2], width = w, height = height,
            padding_v = 0, padding_h = Size.padding.button, margin = 0, bordersize = 0,
            radius = 0, text_font_size = 18, text_font_bold = bold,
        }
        if i > 1 then
            table.insert(group, LineWidget:new{
                dimen = Geom:new{ w = action_rule_height, h = height - 2 * Size.padding.small },
                background = Blitbuffer.COLOR_GRAY,
            })
        end
        table.insert(group, button)
        table.insert(buttons, button)
    end
    return group, buttons
end

local function nonempty(value)
    return value and value ~= "" and value or nil
end

local function definitionSource(item)
    local provider
    if item.definition_kind == "dictionary" then
        provider = _("Dictionary")
    elseif item.definition_kind == "ai" then
        provider = _("Dict AI")
    elseif item.definition_kind == "translate" then
        provider = _("Translate")
    elseif item.definition_kind == "ai_translation" then
        provider = _("AI translation")
    elseif item.definition_kind == "koassistant" then
        provider = "KOAssistant"
    else
        return nil
    end
    local word = item.definition_word
    if word then
        word = word:gsub("%s+", " "):match("^%s*(.-)%s*$")
        if word == item.word:gsub("%s+", " ") then word = nil end
    end
    word = nonempty(word)
    if word then
        word = TextBoxWidget.PTF_BOLD_START .. BD.auto(word) .. TextBoxWidget.PTF_BOLD_END
    end
    local label = word and T(_("Definition source: %1 · %2"), provider, word)
        or T(_("Definition source: %1"), provider)
    return TextBoxWidget.PTF_HEADER .. label
end

local function definitionText(item, show_word, bold_word, source)
    local body = source and item.note:gsub("%s+$", "") or item.note
    local prefix = show_word and (item.word .. "\n\n") or ""
    local copy_end = source and #(prefix .. body) or nil
    if bold_word then
        prefix = TextBoxWidget.PTF_HEADER .. TextBoxWidget.PTF_BOLD_START .. item.word
            .. TextBoxWidget.PTF_BOLD_END .. "\n\n"
    end
    -- Reserve a final row in the same viewport and leave the source out of selectable text.
    if source then body = body .. "\n\u{00A0}" end
    return prefix .. body, copy_end
end

local function attachDefinitionSource(scroller, source)
    if not source then return end
    local textbox = scroller.text_widget
    local line_height = textbox:getLineHeight()
    local font_size = math.min(14, textbox:getFontSizeToFitHeight(line_height))
    local caption = TextBoxWidget:new{
        text = source, width = textbox.width, height = line_height,
        face = font_size == 14 and list_info_face or Font:getFace("cfont", font_size),
        fgcolor = subtitle_color, height_adjust = true,
        height_overflow_show_ellipsis = true, auto_para_direction = true,
    }
    textbox.definition_source = caption
    local paint = textbox.paintTo
    function textbox:paintTo(bb, x, y)
        paint(self, bb, x, y)
        local row = self:getAllLineCount() - self.virtual_line_num
        if row >= 0 and row < self:getVisLineCount() then
            local offset = math.floor((line_height - caption:getSize().h) / 2)
            caption:paintTo(bb, x, y + row * line_height + offset)
        end
    end
    local free = textbox.free
    function textbox:free(full)
        if full ~= false then caption:free(full) end
        free(self, full)
    end
end

local function citation(item)
    local source = package.loaded.vocab_notes.decodeSource(item)
    local title = (source and nonempty(source[5])) or nonempty(item.book_title)
    local before, after = item.prev_context, item.next_context
    if before and not before:find("%S") then before = nil end
    if after and not after:find("%S") then after = nil end
    if not (before or after) then return nil, title, source end
    local selected = (source and nonempty(source[4])) or nonempty(item.highlight)
    local quote = Quote.mark(selected or item.word)
    -- Capture includes its own boundary whitespace, but older rows can lack it.
    if before then quote = before .. (before:match("%s$") and "" or " ") .. quote end
    if after then quote = quote .. (after:match("^%s") and "" or " ") .. after end
    return quote, title, source
end

local function definitionHeight(text, width, inset, face)
    local long = #text > 2048
    local measure = TextBoxWidget:new{
        text = long and "Ag" or text, face = face,
        auto_para_direction = true, for_measurement_only = true,
        width = width - 2 * inset - ScrollTextWidget.scroll_bar_width - ScrollTextWidget.text_scroll_span,
    }
    local line_height = measure:getLineHeight()
    local glyph_overflow = measure.line_glyph_extra_height
    local height = long and math.huge or measure:getAllLineCount() * line_height + 2 * inset
    measure:free()
    return height, 2 * line_height + 2 * inset, glyph_overflow
end

local function comparisonHeading(text, inset, width)
    local label = TextWidget:new{
        text = text, face = list_info_face, bold = true, fgcolor = subtitle_color,
        max_width = width - 2 * inset,
    }
    return FrameContainer:new{
        padding = 0, bordersize = 0, padding_left = inset, padding_right = inset,
        padding_top = Size.padding.default,
        LeftContainer:new{
            dimen = Geom:new{ w = width - 2 * inset, h = label:getSize().h },
            label,
        },
    }
end

-- The non-ASCII characters in Unicode's White_Space property.
local comparison_spaces = {}
for space in ("\u{85}\u{A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}"
        .. "\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}"):gmatch(util.UTF8_CHAR_PATTERN) do
    comparison_spaces[space] = true
end

local function comparisonLineHasText(text)
    if text:find("[^%s\128-\255]") then return true end
    for char in text:gmatch(util.UTF8_CHAR_PATTERN) do
        if #char > 1 and not comparison_spaces[char] then return true end
    end
    return false
end

local function alignComparisonText(scroller)
    local textbox = scroller.text_widget
    local update = textbox._updateLayout
    local logical_top = textbox.virtual_line_num
    local painted_top = logical_top
    local scrolling
    scroller.comparison_position = 1

    local function firstVisibleTextLine(first)
        local last = math.min(first + textbox:getVisLineCount() - 1, textbox:getAllLineCount())
        -- Keep paragraph breaks inside the viewport. Only skip lines at its top.
        for i = first, last do
            local line = textbox.vertical_string_list[i]
            if line.end_offset and line.end_offset >= line.offset then
                local text = textbox.use_xtext and textbox._xtext:getText(line.offset, line.end_offset)
                    or textbox:_getLineText(line)
                if comparisonLineHasText(text) then return i end
            end
        end
        return first
    end
    function textbox:_updateLayout(...)
        if scrolling then
            logical_top = self.virtual_line_num
            painted_top = firstVisibleTextLine(logical_top)
            self.virtual_line_num = painted_top
        end
        return update(self, ...)
    end

    -- Native scrolling and the scrollbar use the original line numbers. Rendering
    -- and selection use the painted position so a blank line cannot shift page steps.
    local function useLogicalTop(method)
        local scroll = textbox[method]
        textbox[method] = function(self, ...)
            local before = logical_top
            scrolling = true
            self.virtual_line_num = logical_top
            scroll(self, ...)
            self.virtual_line_num = painted_top
            scrolling = false
            if logical_top ~= before then
                scroller.comparison_position = self.vertical_string_list[logical_top].offset
            end
        end
    end
    for _, method in ipairs{ "scrollUp", "scrollDown", "scrollLines", "scrollToTop", "scrollToBottom", "scrollToRatio" } do
        useLogicalTop(method)
    end
    function textbox:getVisibleHeightRatios()
        local count = self:getAllLineCount()
        if count == 0 then return 0, 1 end
        return (logical_top - 1) / count, (logical_top - 1 + self:getVisLineCount()) / count
    end
    function scroller:onScrollUp()
        if logical_top <= 1 then return end
        self:scrollText(-1)
        return true
    end
    function scroller:onScrollDown()
        if logical_top + textbox:getVisLineCount() > textbox:getAllLineCount() then return end
        self:scrollText(1)
        return true
    end
    painted_top = firstVisibleTextLine(logical_top)
    if painted_top ~= logical_top then
        textbox.virtual_line_num = painted_top
        textbox:_updateLayout()
    end
end

local function restoreComparisonPosition(scroller, position)
    if not position or position <= 1 then return end
    local box = scroller.text_widget
    if scroller.v_scroll_bar.enable then
        local lines = box.vertical_string_list
        local first, last = 1, #lines
        while first < last do
            local middle = math.floor((first + last + 1) / 2)
            if lines[middle].offset <= position then first = middle else last = middle - 1 end
        end
        box:scrollLines(first - 1)
        scroller:updateScrollBar()
    end
    -- Keep the original character even if the new wrapping or height changes the top line.
    scroller.comparison_position = position
end

local function passagePage(item, reader)
    if reader then
        local position, source_matches, range = package.loaded.vocab_notes.resolveSource(item, reader)
        local page, page_count = Passage.pageFor(reader, position)
        return page, page_count, source_matches, range
    end
end

local function passageUnavailable()
    UIManager:show(Notification:new{ text = _("This passage is no longer available.") })
end

local function viewInBook(item, reader, owner, on_source_lost)
    local page, page_count, source_matches, range = passagePage(item, reader)
    if not page then return false end
    Passage.show(owner, reader, page, page_count, source_matches, { range = range, on_lost = on_source_lost })
    return true
end

local function tappableQuote(panel, action)
    if not action then return panel end
    local container = InputContainer:new{ dimen = panel:getSize():copy(), panel }
    container.ges_events.TapQuote = { GestureRange:new{ ges = "tap", range = container.dimen } }
    function container:onTapQuote()
        if not action.enabled then return end
        action.callback()
        return true
    end
    return container
end

local function quoteArrow(label, callback)
    local icon_size = Quote.face().size
    local button = Button:new{
        icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right",
        icon_width = icon_size, icon_height = icon_size,
        width = icon_size + 2 * Size.padding.default, height = touchTarget(),
        padding_h = 0, padding_v = 0, bordersize = 0, radius = 0, margin = 0,
        background = Quote.background, callback = callback,
    }
    button.label_widget:free()
    button.label_widget.alpha = true
    button.action_label = label
    return button
end

local function linkedQuote(panel, action, align)
    if not action then return panel end
    local row = HorizontalGroup:new{ align = align or "center", panel, action }
    return tappableQuote(Quote.panel(row, 0), action)
end

local function reviewSourceAction(self, item)
    if not passagePage(item, self.ui) then return end
    local button
    local function hideUnavailableAction()
        if not button.enabled then return end
        button:disable()
        button:hide()
        UIManager:setDirty(self, "ui", button.dimen)
    end
    button = quoteArrow(_("View in book"), function()
        if self.review_item == item and not viewInBook(item, self.ui, self, hideUnavailableAction) then
            hideUnavailableAction()
            passageUnavailable()
        end
    end)
    return button
end

local function renderReviewContent(self, item, quote_line)
    local quote = citation(item)
    local revealed = self.review_revealed
    local padding = Size.padding.default
    local width = self.item_width
    local body_h = self._float_h - self._title_height - touchTarget() - action_rule_height - 2 * padding
    local stack = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = padding } }
    local word = TextBoxWidget:new{
        text = item.word, face = card_word_face, width = width, auto_para_direction = true,
        height = math.floor(card_word_face.size * 2.6 + 0.5), height_adjust = true,
        height_overflow_show_ellipsis = true,
    }
    table.insert(stack, word)
    table.insert(stack, VerticalSpan:new{ width = padding })
    stack:resetLayout()

    local available = body_h - stack:getSize().h - padding
    local source_button
    self.review_quote_widget = nil
    if quote then
        source_button = reviewSourceAction(self, item)
        local quote_w = width - (source_button and source_button:getSize().w or 0)
        local quote_h = revealed and math.max(touchTarget(), math.floor(available / 3)) or available
        local quote_panel = Quote.body(quote, quote_w, quote_h, self)
        local excerpt = quote_panel[1]
        if quote_line and quote_line > 1 and excerpt.text_widget then
            excerpt.text_widget:scrollLines(quote_line - excerpt.text_widget.virtual_line_num)
            excerpt:updateScrollBar()
        end
        local link = linkedQuote(quote_panel, source_button)
        table.insert(stack, link)
        self.review_quote_widget = quote_panel
        available = available - link:getSize().h
    end

    self.review_answer_widget = nil
    if revealed then
        local show_word = word.line_with_ellipsis ~= nil
        local source = definitionSource(item)
        local answer = definitionText(item, show_word, show_word, source)
        self.review_answer_widget = ScrollTextWidget:new{
            text = answer, face = card_note_face, width = width, height = available - padding,
            auto_para_direction = true, dialog = self,
        }
        table.insert(stack, VerticalSpan:new{ width = padding })
        attachDefinitionSource(self.review_answer_widget, source)
        table.insert(stack, self.review_answer_widget)
    end
    stack:resetLayout()
    local spare_height = body_h - stack:getSize().h
    if spare_height > 0 then
        table.insert(stack, VerticalSpan:new{ width = spare_height })
        stack:resetLayout()
    end
    table.insert(self.main_content, CenterContainer:new{
        dimen = Geom:new{ w = self._float_w, h = body_h }, stack,
    })
    return source_button
end

local function editDefinition(owner, item, on_saved)
    local dialog
    dialog = InputDialog:new{
        title = _("Definition"), input = item.note or "", allow_newline = true,
        use_available_height = true, add_scroll_buttons = true,
        buttons = {{
            { id = "close", text = _("Cancel"), font_bold = false, height = touchTarget(),
                callback = function() UIManager:close(dialog) end },
            { id = "save_definition", text = _("Save definition"), height = touchTarget(), is_enter_default = true,
                callback = function()
                    local text = dialog:getInputText()
                    if text == "" then return end
                    package.loaded.vocab_selection(item.word, text, nil, nil, {
                        owner = dialog,
                        expected = item,
                        on_saved = function()
                            UIManager:close(dialog)
                            on_saved()
                        end,
                    })
                end,
            },
        }},
    }
    Windows.show(owner, dialog)
    dialog:onShowKeyboard()
end

local CardView = TextViewer:extend{ frame_refresh_mode = "ui" }

function CardView:onShow()
    UIManager:setDirty(self, function() return self.frame_refresh_mode, self.frame.dimen end)
    return true
end

function CardView:onCloseWidget()
    UIManager:setDirty(nil, function() return self.frame_refresh_mode, self.frame.dimen end)
end

function CardView:onSwipe(arg, ges)
    local frame = self.new_definition_frame
    if frame and ges.pos:intersectWith(frame.dimen) then
        local direction = BD.flipDirectionIfMirroredUILayout(ges.direction)
        if direction == "west" or direction == "east" then
            self.new_definition_scroll:scrollText(direction == "west" and 1 or -1)
            return true
        end
        UIManager:setDirty(nil, "full")
        return false
    end
    return TextViewer.onSwipe(self, arg, ges)
end

function CardView:onForwardingTouch(arg, ges)
    local frame = self.new_definition_frame
    if frame and ges.pos:intersectWith(frame.dimen) then
        self.movable._touch_pre_pan_was_inside = false
        return
    end
    return TextViewer.onForwardingTouch(self, arg, ges)
end

function CardView:onForwardingPanRelease(arg, ges)
    local frame = self.new_definition_frame
    local delta = ges.from_mousewheel and ges.relative and ges.relative.y
    if frame and delta and ges.pos and ges.pos:intersectWith(frame.dimen) then
        if delta ~= 0 then self.new_definition_scroll:scrollText(delta < 0 and 1 or -1) end
        return true
    end
    return TextViewer.onForwardingPanRelease(self, arg, ges)
end

function CardView:handleTextSelection(text, duration, first, last, sourceIndex)
    local copy_end = self.definition_copy_end
    if copy_end and sourceIndex and sourceIndex(last) > copy_end then
        local copy_start = first > 1 and sourceIndex(first - 1) or 0
        if copy_start >= copy_end then return end
        text = text:sub(1, copy_end - copy_start)
        local _, characters = text:gsub("[^\128-\191]", "")
        last = first + characters - 1
    end
    TextViewer.handleTextSelection(self, text, duration, first, last, sourceIndex)
end

function CardView:buildHeader(inset)
    local target = touchTarget()
    local gap = Size.padding.default
    local label_gap = Size.padding.large
    local icon_size = math.min(target,
        Screen:scaleBySize(G_defaults:readSetting("DGENERIC_ICON_SIZE") * TitleBar.left_icon_size_ratio))
    local before = math.floor((target - icon_size) / 2)
    local after = target - icon_size - before
    local function iconButton(icon, callback, allow_flash, left)
        left = left or before
        return IconButton:new{
            icon = icon, width = icon_size, height = icon_size,
            padding_top = before, padding_bottom = after,
            padding_left = left, padding_right = target - icon_size - left,
            show_parent = self, callback = callback, allow_flash = allow_flash,
        }
    end
    local menu_inset = math.max(0, TitleBar.button_padding - gap)
    local menu = iconButton("appbar.menu", function() self:onShowMenu() end, true, menu_inset)
    local title_offset = menu_inset + icon_size + TitleBar.title_h_padding
    local controls = HorizontalGroup:new{ align = "center" }
    local navigation = self.navigation
    local page_label, close_inset
    if navigation and navigation.count > 1 then
        local page_face = Font:getFace("cfont", math.max(22, G_reader_settings:readSetting("dict_font_size") or 20))
        local function counter(index, count)
            return TextWidget:new{
                text = T("%1 / %2", index, count), face = page_face, padding = 0,
            }
        end
        local position = counter(navigation.index, navigation.count)
        -- Reserve room for the widest digits so the arrows stay put past card 9.
        local widest_digit, digit_width = "0", 0
        for digit = 0, 9 do
            local glyph = TextWidget:new{ text = tostring(digit), face = page_face, padding = 0 }
            local width = glyph:getWidth()
            glyph:free()
            if width > digit_width then widest_digit, digit_width = tostring(digit), width end
        end
        local widest = counter(widest_digit:rep(#tostring(navigation.count)), navigation.count)
        local counter_width = math.max(position:getWidth(), widest:getWidth())
        widest:free()
        local pager_width = math.max(2 * (target + Size.padding.small), counter_width + 2 * (icon_size + gap))
        local arrow_inset = math.floor((pager_width - counter_width) / 2) - icon_size - gap
        close_inset = math.max(0, before - arrow_inset)
        local mirrored = BD.mirroredUILayout()
        local function arrow(icon, step, enabled, left)
            local button = iconButton(icon, function() if enabled then navigation.show(step) end end, false, left)
            button.enabled = enabled
            if not enabled then button.image.dim = true end
            return button
        end
        self.previous_card = arrow(mirrored and "chevron.right" or "chevron.left", -1, navigation.index > 1, arrow_inset)
        self.next_card = arrow(mirrored and "chevron.left" or "chevron.right", 1, navigation.index < navigation.count,
            target - icon_size - arrow_inset)
        local ink = RenderText:sizeUtf8Text(0, nil, page_face, position.text)
        page_label = FrameContainer:new{
            overlap_align = "center", padding = 0, bordersize = 0,
            padding_top = math.floor((target - ink.y_top - ink.y_bottom) / 2)
                + ink.y_top - position:getBaseline(),
            position,
        }
        -- Let the counter use the inner padding of the arrow targets. Its center stays untappable.
        controls[1] = OverlapGroup:new{
            HorizontalGroup:new{
                self.previous_card, HorizontalSpan:new{ width = pager_width - 2 * target }, self.next_card,
            },
            page_label,
        }
        controls[2] = HorizontalSpan:new{ width = 2 }
    end
    local close = iconButton("close", function() self:onClose() end, false, close_inset)
    table.insert(controls, close)

    local width = self.width - 3 * gap - title_offset - controls:getSize().w
    local title = TextWidget:new{
        text = self.item.word:gsub("[\r\n]+", " "), face = TitleBar.title_face_not_fullscreen,
        padding = 0, max_width = width,
    }
    self.show_full_word = title:isTruncated()
    if self.show_full_word then title:setText(_("Details")) end
    self.title = title.text
    local labels = HorizontalGroup:new{ align = "top", title }
    self.schedule_widget = TextWidget:new{ text = self.schedule, face = list_info_face, fgcolor = subtitle_color, padding = 0 }
    local schedule_row
    if not self.show_full_word and title:getWidth() + label_gap + self.schedule_widget:getWidth() <= width then
        labels[2] = HorizontalSpan:new{ width = label_gap }
        labels[3] = FrameContainer:new{
            padding = 0, bordersize = 0,
            padding_top = title:getBaseline() - self.schedule_widget:getBaseline(),
            self.schedule_widget,
        }
    else
        self.schedule_widget:free()
        self.schedule_widget = TextBoxWidget:new{
            text = self.schedule, face = list_info_face, fgcolor = subtitle_color,
            width = self.width - 2 * inset, auto_para_direction = true,
            alignment = BD.mirroredUILayout() and "left" or "right", alignment_strict = true,
        }
        schedule_row = FrameContainer:new{
            padding = 0, padding_left = inset, padding_right = inset,
            padding_top = gap, padding_bottom = gap, bordersize = 0, self.schedule_widget,
        }
    end

    -- Use the Dictionary's visual gap while keeping the menu's full touch area.
    local heading = FrameContainer:new{
        padding = 0, bordersize = 0, padding_left = title_offset,
        padding_top = math.max(0, math.floor((target - labels:getSize().h) / 2)),
        labels,
    }
    local leading = OverlapGroup:new{ menu, heading }
    local header = FrameContainer:new{
        padding = 0, bordersize = 0,
        left_button = menu, right_button = close, title_widget = title, labels = labels, page_label = page_label,
        heading = heading,
        VerticalGroup:new{
            VerticalSpan:new{ width = gap },
            HorizontalGroup:new{
                align = "center",
                HorizontalSpan:new{ width = gap }, leading,
                HorizontalSpan:new{ width = self.width - 2 * gap - leading:getSize().w - controls:getSize().w }, controls,
                HorizontalSpan:new{ width = gap },
            },
            VerticalSpan:new{ width = gap },
            LineWidget:new{ dimen = Geom:new{ w = self.width, h = Size.line.thick } },
        },
    }
    return header, schedule_row
end

function CardView:reinit()
    if not self.comparison then return TextViewer.reinit(self) end
    local settings = G_reader_settings:readSetting("textviewer_text_types", {})
    settings[self.text_type] = {
        monospace_font = self.monospace_font, font_size = self.text_font_size, justified = self.justified,
    }
    self:init(true)
    UIManager:setDirty("all", function() return "partial", self.frame.dimen end)
end

function CardView:init(reinit)
    local inset = self.text_padding + self.text_margin
    local padding = Size.padding.default
    local header, schedule_row = self:buildHeader(inset)
    local dock = ButtonTable:new{
        width = self.width - 2 * self.button_padding, buttons = self.buttons_table, zero_sep = true,
    }
    local dock_height = dock:getSize().h
    dock:free()
    local available = self.max_frame_height - 2 * Size.border.window - header:getSize().h - dock_height
        - (schedule_row and schedule_row:getSize().h or 0)
    local settings = G_reader_settings:readSetting("textviewer_text_types", {})
    local lookup = settings[self.text_type] or self.text_types[self.text_type]
    local face = Font:getFace(lookup.monospace_font and "smallinfont" or "x_smallinfofont",
        self.text_font_size or lookup.font_size)
    local definition_source = not self.comparison and definitionSource(self.item)
    self.text, self.definition_copy_end = definitionText(self.item, self.show_full_word, false, definition_source)
    local desired_definition, min_definition, glyph_overflow = definitionHeight(self.text, self.width, inset, face)
    if self.fixed_preview then
        available = available - glyph_overflow
    end
    local source, quote, source_action
    local saved_heading, new_heading, new_text, new_height
    local saved_position, new_position
    if self.comparison then
        if reinit then
            saved_position = self.scroll_text_w.comparison_position
            new_position = self.new_definition_scroll.comparison_position
        else
            new_position = self.navigation.new_definition_position
        end
        saved_heading = comparisonHeading(_("Saved definition"), inset, self.width)
        new_heading = comparisonHeading(_("New definition"), inset, self.width)
        new_text = self.comparison.entry.note
        local desired_new, _, new_overflow = definitionHeight(new_text, self.width, inset, face)
        local budget = available - saved_heading:getSize().h - new_heading:getSize().h - Size.line.thin
            - glyph_overflow - new_overflow
        -- Either short section gives its unused space to the long one.
        available = math.min(desired_definition, math.max(math.floor(budget / 2), budget - desired_new))
        new_height = math.min(desired_new, budget - available)
    elseif self.quote then
        source_action = self.open_source and quoteArrow(_("View in book"), self.open_source)
        local quote_width = self.width - 2 * inset - (source_action and source_action:getSize().w or 0)
        local book = FrameContainer:new{
            padding = 0, padding_left = padding, padding_right = padding, padding_top = padding,
            bordersize = 0,
            TextWidget:new{
                text = self.book_label, face = list_info_face, bold = true, fgcolor = Quote.ink,
                max_width = quote_width - 2 * padding,
            },
        }
        local remaining = available - book:getSize().h - padding
        -- Fit short content to its text and share the viewport when both sections overflow.
        local quote_height = math.min(
            math.max(remaining - desired_definition, math.floor(remaining * 0.45)),
            remaining - math.min(desired_definition, min_definition))
        quote = Quote.body(self.quote, quote_width, quote_height, self)
        if source_action and quote[1].v_scroll_bar then
            -- Swipes and the scrollbar navigate the quote. A tap opens the book.
            quote[1].ges_events.TapScrollText = nil
        end
        source = linkedQuote(Quote.panel(VerticalGroup:new{ align = "left", book, quote }, 0),
            source_action, "top")
        available = available - source:getSize().h - padding
    end
    -- TextViewer sizes its scroll viewport using its own title bar's height.
    self.height = self.title_height + dock_height + math.min(desired_definition, available)
    local previous_frame = reinit and self.frame.dimen
    if reinit then self.frame:free() end
    TextViewer.init(self, reinit)
    attachDefinitionSource(self.scroll_text_w, definition_source)
    local native_titlebar = self.titlebar
    local group = self.frame[1]
    self.titlebar = header
    group[1] = header
    if self.comparison then
        self.new_definition_scroll = ScrollTextWidget:new{
            text = new_text, face = self.scroll_text_w.face, fgcolor = self.fgcolor, dialog = self,
            width = self.width - 2 * inset, height = new_height - 2 * inset,
            alignment = self.alignment, justified = self.justified, lang = self.lang,
            para_direction_rtl = self.para_direction_rtl, auto_para_direction = self.auto_para_direction,
            alignment_strict = self.alignment_strict,
        }
        alignComparisonText(self.scroll_text_w)
        alignComparisonText(self.new_definition_scroll)
        restoreComparisonPosition(self.scroll_text_w, saved_position)
        restoreComparisonPosition(self.new_definition_scroll, new_position)
        table.insert(group, 2, saved_heading)
        table.insert(group, 4, LineWidget:new{ dimen = Geom:new{ w = self.width, h = Size.line.thin } })
        table.insert(group, 5, new_heading)
        self.new_definition_frame = FrameContainer:new{
            padding = inset, bordersize = 0, self.new_definition_scroll,
        }
        table.insert(group, 6, self.new_definition_frame)
    elseif source then
        local dock_index = #group
        table.insert(group, dock_index, CenterContainer:new{
            dimen = Geom:new{ w = self.width, h = source:getSize().h }, source,
        })
        table.insert(group, dock_index + 1, VerticalSpan:new{ width = padding })
    end
    if self.fixed_preview then
        group:resetLayout()
        local remaining = self.max_frame_height - self.frame:getSize().h
            - (schedule_row and schedule_row:getSize().h or 0)
        if remaining > 0 then table.insert(group, #group, VerticalSpan:new{ width = remaining }) end
    end
    if schedule_row then table.insert(group, #group, schedule_row) end
    local layout = self.button_table.layout
    if layout then
        if layout[1] and layout[1][1] == native_titlebar.left_button then
            layout[1][1] = header.left_button
        end
        if source_action then table.insert(layout, 2, { source_action }) end
        if self.previous_card then
            table.insert(layout, 2, { self.previous_card, self.next_card })
        end
    end
    native_titlebar:free()
    group:resetLayout()
    self.source_quote = quote
    self.source_action = source_action
    local size = self.frame:getSize()
    local screen_width, screen_height = Screen:getWidth(), Screen:getHeight()
    local center_x = math.floor((screen_width - size.w) / 2)
    local center_y = math.floor((screen_height - size.h) / 2)
    local left, top = center_x, self.fixed_top or center_y
    if self.owner_frame then
        local owner = self.owner_frame
        left = math.max(0, math.min(owner.x + math.floor((owner.w - size.w) / 2), screen_width - size.w))
        if self.center_in_owner then
            local margin = self.comparison_margin or 0
            top = math.max(margin, math.min(owner.y + math.floor((owner.h - size.h) / 2),
                screen_height - size.h - margin))
        end
    end
    self.movable:setMovedOffset(Geom:new{
        x = left - center_x,
        y = top - center_y,
    })
    if previous_frame then UIManager:setDirty("all", self.frame_refresh_mode, previous_frame) end
end

local function readFailed(err)
    logger.warn("Vocab: unable to read card", err)
    UIManager:show(Notification:new{ text = _("Unable to read Vocabulary.") })
end

local openCardById

local function showCard(item, owner, reader, words, navigation, comparison)
    local id = item.id
    local function refreshWords()
        if words and UIManager:isWidgetShown(words) then words:vocabularyCardChanged(id) end
    end
    local viewer
    local function confirmDelete()
        Windows.show(viewer, ConfirmBox:new{
            text = _("Delete this Vocabulary card?"), ok_text = _("Delete"),
            keep_dialog_open = true,
            ok_callback = function()
                if not deleteCards({ id }) then return end
                viewer:onClose()
                refreshWords()
                if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
                if navigation then navigation.show(0) end
            end,
        })
    end

    local width = math.min(Screen:getWidth() - Screen:scaleBySize(44), Screen:scaleBySize(620))
    local anchor = owner
    if comparison and getmetatable(owner) == ButtonDialog then
        anchor = owner._kindle_dialog_owner
    end
    local vocab_frame = anchor and anchor._vocab_frame
    local parent_frame = vocab_frame or (anchor and (anchor.dict_frame or (comparison and anchor.frame)))
    local owner_frame = parent_frame and parent_frame.dimen
        or anchor and anchor.getContentSize and anchor:getContentSize()
    local frame_gap = Screen:scaleBySize(18)
    local gap = parent_frame and frame_gap or Size.padding.large
    local fixed_preview = not comparison and (words ~= nil or (owner and owner.dict_frame ~= nil))
    if not owner_frame or owner_frame.w <= 0 or owner_frame.h <= 0 then
        owner_frame = nil
    end
    if fixed_preview then
        -- Use the standard Dictionary margins for both saved-card entry points.
        local dictionary_width = Screen:getWidth() - Screen:scaleBySize(80)
        width = math.min(width, dictionary_width - 2 * (frame_gap + Size.border.window))
    elseif owner_frame then
        width = math.min(width, owner_frame.w - 2 * (gap + Size.border.window))
    end
    local margin = Screen:scaleBySize(24)
    local fixed_top = margin
    if owner_frame then
        fixed_top = vocab_frame and (owner_frame.y + gap)
            or math.max(0, math.min(owner_frame.y + margin, 2 * margin))
    end
    local max_frame_height = Screen:getHeight() - fixed_top - margin
    if fixed_preview then
        fixed_top = nil
        max_frame_height = math.min(Screen:getHeight() - 2 * margin, Screen:scaleBySize(420))
    elseif comparison then
        fixed_top = nil
        max_frame_height = Screen:getHeight() - 2 * margin
    end
    if vocab_frame and owner_frame and not fixed_preview then
        max_frame_height = math.min(max_frame_height, owner_frame.h - 2 * gap)
    end
    local probe = TitleBar:new{
        width = width, align = "left", with_bottom_line = true,
        left_icon = "appbar.menu", close_callback = function() end,
    }
    local title_height = probe:getHeight()
    probe:free()
    local actions = {
        {
            text = _("Edit definition"),
            font_bold = true, callback = function()
                editDefinition(viewer, item, function()
                    refreshWords()
                    if navigation then
                        navigation.show(0)
                    else
                        if not owner then viewer:onClose() end
                        openCardById(id, owner, reader, words)
                    end
                end)
            end,
        },
    }
    if comparison then
        actions = {
            { id = "add_new_card", text = _("Add new card"), font_bold = true,
                callback = function() comparison.save(nil, viewer) end },
            { id = "replace_card", text = _("Replace this card"), font_bold = false,
                callback = function() comparison.save(item, viewer) end },
        }
    end
    for _, action in ipairs(actions) do
        action.font_size = 18
        if action.font_bold == nil then action.font_bold = false end
    end
    local dock_width = width - 2 * TextViewer.button_padding
    local rows = Layout.toolbarRows(actions, dock_width)
    local schedule = item.due_time and (item.due_time <= os.time() and _("Due now")
        or T(_("Due in %1"), formatTimeUntil(item.due_time))) or _("No review scheduled")
    local quote, book_title, source = citation(item)
    local book = { book_title or "" }
    if source and nonempty(source[6]) then table.insert(book, source[6]) end
    if source and type(source[3]) == "number" then table.insert(book, T(_("Page %1"), source[3])) end
    local function hideUnavailableAction()
        viewer.open_source = nil
        local action = viewer.source_action
        if not action or not action.enabled then return end
        action:disable()
        action:hide()
        UIManager:setDirty(viewer, "ui", action.dimen)
    end
    local function openPassage()
        if not viewInBook(item, reader, viewer, hideUnavailableAction) then
            hideUnavailableAction()
            passageUnavailable()
        end
    end
    viewer = CardView:new{
        item = item, text_type = "lookup", schedule = schedule,
        width = width, title_height = title_height, buttons_table = rows,
        quote = quote, book_label = table.concat(book, " · "),
        open_source = passagePage(item, reader) and openPassage or nil,
        max_frame_height = max_frame_height, owner_frame = owner_frame,
        navigation = navigation, fixed_top = fixed_top, comparison = comparison,
        fixed_preview = fixed_preview, center_in_owner = comparison ~= nil or words ~= nil,
        comparison_margin = comparison and margin,
    }
    function viewer:onShowMenu()
        local actions = {}
        if not self.quote and self.open_source then
            table.insert(actions, { id = "view_in_book", text = _("View in book"), callback = self.open_source })
        end
        if comparison then
            table.insert(actions, { id = "open_new_definition", text = _("Open new definition"),
                callback = function() comparison.preview(self) end })
        else
            table.insert(actions, { text = _("Delete"), callback = confirmDelete })
        end
        Windows.showTextMenu(self, actions)
    end
    Windows.show(owner, viewer, "_vocab_card")
    return viewer
end

openCardById = function(id, owner, reader, words)
    local notes = package.loaded.vocab_notes
    if not notes or (owner and (not UIManager:isWidgetShown(owner)
            or Ownership.isClosing(owner))) then return end
    local item, err = notes.getCardById(id)
    if item == false then
        if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
        if words and UIManager:isWidgetShown(words) then words:vocabularyCardChanged(id) end
        return
    elseif not item then
        return readFailed(err)
    end
    return showCard(item, owner, reader, words)
end

local function openCard(word, owner, reader, comparison)
    local notes = package.loaded.vocab_notes
    if not notes then return end

    local standalone
    local function showAt(previous_id, previous_index, step, new_definition_position)
        if owner and (not UIManager:isWidgetShown(owner) or Ownership.isClosing(owner)) then return end
        local cards, err = notes.getCards(word)
        if not cards then return readFailed(err) end
        if #cards == 0 then
            if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
            return
        end

        local index = math.min(previous_index, #cards)
        for i, card in ipairs(cards) do
            if card.id == previous_id then
                index = math.max(1, math.min(i + step, #cards))
                break
            end
        end
        local item = cards[index]
        local id = item.id
        if not owner then Ownership.close(standalone) end
        local viewer
        viewer = showCard(item, owner, reader, nil, {
            index = index,
            count = #cards,
            new_definition_position = new_definition_position,
            show = function(direction)
                local incoming = viewer.new_definition_scroll
                return showAt(id, index, direction, incoming and incoming.comparison_position)
            end,
        }, comparison)
        if not owner then standalone = viewer end
        return true
    end

    return showAt(nil, 1, 0)
end

package.loaded.vocab_card = openCard
package.loaded.vocab_compare = openCard

local function reviewInterval(DB, item, remembered)
    local trial = { review_count = item.review_count, streak_count = item.streak_count }
    DB:gotOrForgot(trial, remembered)
    return formatTimeUntil(trial.due_time)
end

local show_installed = false
userpatch.registerPatchPluginFunc("vocabbuilder", function()
    if show_installed then return end
    local DB = package.loaded["db"]
    if not DB then
        logger.warn("Vocab anki patch: DB not found")
        return
    end

    local patchVocabWidget

    show_installed = true
    local orig_uimanager_show = UIManager.show
    function UIManager:show(widget, ...)
        if widget and widget._populateItems and widget.vocabbuilder and not widget._anki_patched then
            local original = {}
            for key, value in pairs(widget) do original[key] = value end
            local ok, err = pcall(patchVocabWidget, widget)
            if ok then
                widget._anki_patched = true
            else
                for key in pairs(widget) do
                    if original[key] == nil then widget[key] = nil end
                end
                for key, value in pairs(original) do widget[key] = value end
                logger.warn("Vocab anki patch error:", err)
            end
        end
        return orig_uimanager_show(self, widget, ...)
    end

    patchVocabWidget = function(vbw)
        -- Floating window dimensions
        local border_w = Size.border.window
        local frame_w = Screen:getWidth() - FLOAT_MARGIN * 2
        local frame_h = Screen:getHeight() - FLOAT_MARGIN * 2
        -- Content area inside inner_frame (border_w on each side)
        local inner_w = frame_w - border_w * 2
        local inner_h = frame_h - border_w * 2
        vbw._float_w = inner_w
        vbw._float_h = inner_h
        vbw.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }

        local padding = Size.padding.large
        vbw.item_width = inner_w - 2 * padding

        -- Rebuild title bar with new width
        vbw.title_bar = TitleBar:new{
            width = inner_w,
            align = "left",
            title_face = Font:getFace("x_smalltfont"),
            bottom_v_padding = 0,
            left_icon = "appbar.menu",
            left_icon_tap_callback = function()
                if vbw._view_mode == "list" then vbw:onShowMenu() else vbw:_backToWords() end
            end,
            title = vbw.title,
            close_callback = function() vbw:onClose() end,
            show_parent = vbw,
        }

        local target = touchTarget()
        local hit_height = 0
        for _, button in ipairs({ vbw.title_bar.left_button, vbw.title_bar.right_button }) do
            local extra_height = target - button:getSize().h
            if extra_height > 0 then
                button.padding_bottom = button.padding_bottom + extra_height
                button:update()
            end
            hit_height = math.max(hit_height, button:getSize().h)
        end
        local title_gap = math.max(0, hit_height - vbw.title_bar:getHeight())
        local title_panel = VerticalGroup:new{
            vbw.title_bar,
            VerticalSpan:new{ width = title_gap },
            LineWidget:new{
                dimen = Geom:new{ w = vbw.item_width, h = Size.line.thick },
                background = Blitbuffer.COLOR_LIGHT_GRAY,
            },
            VerticalSpan:new{ width = Size.padding.default },
        }
        vbw._title_height = title_panel:getSize().h
        if vbw.key_events.Close then
            -- Keep the original key event table intact until initialization succeeds.
            local events = {}
            for key, value in pairs(vbw.key_events) do events[key] = value end
            events.Back = events.Close
            events.Close = nil
            vbw.key_events = events
        end

        -- Rebuild footer (temporarily set dimen to float size for width calculations)
        vbw.page_info = HorizontalGroup:new{}
        vbw.footer_left = nil
        local saved_dimen = vbw.dimen
        vbw.dimen = Geom:new{ w = inner_w, h = inner_h }
        vbw:refreshFooter()
        vbw.dimen = saved_dimen

        local bottom_line = LineWidget:new{
            dimen = Geom:new{ w = vbw.item_width, h = Size.line.thick },
            background = Blitbuffer.COLOR_LIGHT_GRAY,
        }
        local vertical_footer = VerticalGroup:new{
            bottom_line,
            vbw.page_info,
        }
        vbw.footer_height = vertical_footer:getSize().h

        local float_dimen = Geom:new{ w = inner_w, h = inner_h }
        local footer = BottomContainer:new{
            dimen = float_dimen:copy(),
            vertical_footer,
        }
        vbw._overlay_footer = footer
        vbw._overlay_footer_paintTo = footer.paintTo

        vbw.main_content = VerticalGroup:new{}

        -- Review state
        vbw.review_queue = nil
        vbw.review_index = 0
        vbw.review_revealed = false
        vbw.review_stats = { total = 0, correct = 0 }

        -- List view state
        vbw._view_mode = "list"
        vbw._list_page = 1
        vbw._list_items = nil
        vbw._list_selected = {}
        vbw._list_items_per_page = nil
        vbw._list_pages = 1
        vbw._review_status = nil

        -- Override _populateItems (dispatcher)
        function vbw:_populateItems()
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}

            if self._view_mode == "list" then
                self.title_bar:setLeftIcon("appbar.menu")
                local ok, err = pcall(self._populateListView, self)
                if not ok then
                    logger.warn("Vocab Words: unable to render", err)
                    self:_showState(_("Couldn’t load your cards"), nil, {
                        { _("Retry"), function() self:reloadItems() end },
                    })
                end
            elseif self._review_status == "error" then
                self:_showReviewStatus(_("Couldn’t load your cards"), nil, { _("Retry"), function() self:_startReview() end })
            elseif self._review_status == "done" or self._review_status == "empty" then
                self:_showReviewComplete()
            else
                self:_renderCurrentCard()
            end
        end

        function vbw:_startReview()
            self.review_cutoff = os.time()
            local queue, err = getDueCardIds(self.review_cutoff)
            self._view_mode = "card"
            self.review_index = 1
            self.review_revealed = false
            self.review_queue = queue
            self.review_item = nil
            self.review_stats = { total = 0, correct = 0 }
            self._review_status = not queue and "error" or (#queue == 0 and "empty" or nil)
            if err then logger.warn("Vocab Review: unable to load queue", err) end
            self:_populateItems()
        end

        function vbw:_backToWords()
            self._view_mode = "list"
            self._list_items = nil
            self.review_queue = nil
            self.review_item = nil
            self.review_quote_widget = nil
            self.review_answer_widget = nil
            self._review_status = nil
            self:_populateItems()
        end

        function vbw:reloadItems()
            self._list_items = nil
            if self._view_mode ~= "list" then
                self:_startReview()
            else
                self:_populateItems()
            end
        end

        function vbw:_showOverlayFooter(visible)
            if not self._overlay_footer then return end
            if visible then
                self._overlay_footer.paintTo = self._overlay_footer_paintTo
            else
                self._overlay_footer.paintTo = function() end
            end
        end

        function vbw:_appendButtons(specs, height, rule_below)
            local group, buttons = actionRow(self.item_width, height, specs)
            local rule = actionRule(self.item_width)
            local panel = VerticalGroup:new{ align = "center" }
            if not rule_below then table.insert(panel, rule) end
            table.insert(panel, group)
            if rule_below then table.insert(panel, rule) end
            table.insert(self.layout, buttons)
            table.insert(self.main_content, CenterContainer:new{
                dimen = Geom:new{ w = self._float_w, h = panel:getSize().h }, panel,
            })
        end

        function vbw:_showState(title, text, buttons)
            self.review_quote_widget = nil
            self.review_answer_widget = nil
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}
            self:_showOverlayFooter(false)
            self.title_bar:setTitle(title, true)
            local usable_h = self._float_h - self._title_height - touchTarget() - action_rule_height
                - 2 * Size.padding.default
            local body = text and text ~= "" and ScrollTextWidget:new{
                text = text, face = empty_sub_face, auto_para_direction = true, dialog = self,
                width = self.item_width, height = usable_h,
            } or VerticalSpan:new{ width = usable_h }
            table.insert(self.main_content, CenterContainer:new{
                dimen = Geom:new{ w = self._float_w, h = usable_h },
                body,
            })
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
            if #buttons == 1 then buttons[1][3] = true end
            self:_appendButtons(buttons, touchTarget())
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end

        function vbw:_showReviewStatus(title, text, extra)
            self.title_bar:setLeftIcon(BD.mirroredUILayout() and "chevron.right" or "chevron.left")
            local commands = {{ _("Back to Words"), function() self:_backToWords() end }}
            if extra then table.insert(commands, extra) end
            self:_showState(title, text, commands)
        end

        function vbw:_renderCurrentCard(quote_line)
            local queue = self.review_queue
            local item = self.review_item
            while not item and queue and queue[self.review_index] do
                local loaded, err = getReviewCard(queue[self.review_index], self.review_cutoff)
                if loaded == nil then
                    logger.warn("Vocab Review: unable to read the current card", err)
                    self:_showReviewStatus(_("Couldn’t load your cards"), nil, {
                        _("Retry"), function() self:_renderCurrentCard() end, true,
                    })
                    return
                end
                item = loaded
                if not item then
                    -- A card removed, hidden, or postponed since this session began is no longer eligible.
                    self.review_index = self.review_index + 1
                    self.review_revealed = false
                end
            end
            if not item then
                self.review_queue = nil
                self._review_status = "done"
                self:_showReviewComplete()
                return
            end
            self.review_item = item
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}
            self:_showOverlayFooter(false)
            self.title_bar:setLeftIcon(BD.mirroredUILayout() and "chevron.right" or "chevron.left")
            self.title_bar:setTitle(T(_("Review · %1 of %2"), self.review_index, #self.review_queue), true)

            local actions
            if not self.review_revealed then
                actions = {{ _("Show answer"), function()
                    local quote = self.review_quote_widget
                    local excerpt = quote and quote[1].text_widget
                    self.review_revealed = true
                    self:_renderCurrentCard(excerpt and excerpt.virtual_line_num)
                end, true }}
            else
                local again = reviewInterval(DB, item, false)
                local remembered = reviewInterval(DB, item, true)
                actions = {
                    { _("Again"), function() self:_reviewAnswer(false, item) end, true, detail = again },
                    { _("Remembered"), function() self:_reviewAnswer(true, item) end, true, detail = remembered },
                }
            end

            local source_button = renderReviewContent(self, item, quote_line)
            if source_button then table.insert(self.layout, { source_button }) end
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
            self:_appendButtons(actions, touchTarget())
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end

        function vbw:_reviewAnswer(is_got, item)
            if not self.review_revealed or not item or self.review_item ~= item then return end
            local saved = saveReview(DB, item, is_got)
            if saved == nil then return end
            if not saved then
                self.review_item = nil
                self.review_revealed = false
                self:_renderCurrentCard()
                if self.review_item and self.review_item.id == item.id then
                    UIManager:show(Notification:new{ text = _("This card changed. Show the answer again.") })
                end
                return
            end
            self.review_stats.total = self.review_stats.total + 1
            if is_got then self.review_stats.correct = self.review_stats.correct + 1 end
            self:advanceReview()
        end

        function vbw:advanceReview()
            self.review_index = self.review_index + 1
            self.review_revealed = false
            self.review_item = nil
            self:_renderCurrentCard()
        end

        function vbw:_showReviewComplete()
            local counts, err = summary()
            if not counts then
                logger.warn("Vocab Review: unable to read schedule", err)
                self:_showReviewStatus(_("Couldn’t load the schedule"), nil, { _("Retry"), function() self:_showReviewComplete() end, true })
                return
            end
            local parts = {}
            if self._review_status == "done" then
                table.insert(parts, T(_("Reviewed: %1 · Remembered: %2"), self.review_stats.total, self.review_stats.correct))
            end
            if counts.due > 0 then
                table.insert(parts, T(_.ngettext("%1 card due", "%1 cards due", counts.due), counts.due))
            elseif counts.next_due then
                table.insert(parts, T(_("Next review in %1"), formatTimeUntil(counts.next_due)))
            end
            self:_showReviewStatus(self._review_status == "done" and _("Review complete") or _("No cards due"),
                table.concat(parts, "\n\n"))
        end

        -- ===== LIST VIEW =====

        function vbw:_setupListLayout()
            local total_h = self._float_h - self._title_height - touchTarget() - action_rule_height
            local word_face = Font:getAdjustedFace(list_word_face, true)
            local due_face = Font:getAdjustedFace(list_info_face, true)
            local word_h = math.ceil(word_face.ftsize:getHeightAndAscender())
            local info_h = math.ceil(list_info_face.ftsize:getHeightAndAscender())
            local due_h = math.ceil(due_face.ftsize:getHeightAndAscender())
            local text_h = word_h + Screen:scaleBySize(2) + info_h + math.max(info_h, due_h)
            local row_h = math.max(Screen:scaleBySize(68), touchTarget(), text_h)
            local sep_h = Size.line.medium
            self._list_row_height = row_h
            self._list_sep_height = sep_h

            if not self._action_bar_h then
                local probe = Button:new{ text = "X", bordersize = 0, radius = 0, margin = 0 }
                self._action_btn_h = math.max(probe:getSize().h, touchTarget())
                probe:free()
                local nav_probe = Button:new{ icon = "chevron.right", bordersize = 0, radius = 0, width = Screen:scaleBySize(30) }
                local ppi = Device:getDeviceScreenDPI() or Screen:getDPI()
                local target_px = math.ceil(9.6 * ppi / 25.4)
                self._nav_button_w = math.min(math.max(Screen:scaleBySize(40), target_px), math.floor(self.item_width / 5))
                self._nav_row_h = math.max(nav_probe:getSize().h, target_px)
                nav_probe:free()
                self._action_bar_h = self._action_btn_h + action_rule_height + Size.padding.default + self._nav_row_h + Size.padding.default
            end
            local usable_h = total_h - self._action_bar_h
            self._list_items_per_page = math.max(1, math.floor(usable_h / (row_h + sep_h)))
            self._list_pages = math.max(1, math.ceil(#self._list_items / self._list_items_per_page))
            self._list_page = math.max(1, math.min(self._list_pages, self._list_page))
        end

        function vbw:_buildListItem(item, content_w)
            local is_selected = self._list_selected[item.id] == true
            local pad = Size.padding.default
            local row_h = self._list_row_height
            local list_self = self

            local checkmark = CheckMark:new{
                checked = is_selected,
                face = Font:getFace("smallinfofont"),
            }
            local cm_zone_w = touchTarget()

            local word_max_w = content_w - cm_zone_w - 2 * pad
            local word_widget = TextWidget:new{
                text = item.word:gsub("[\r\n]+", " "),
                face = list_word_face,
                bold = true,
                padding = 0,
                max_width = word_max_w,
            }

            local due_widget
            local book_max_w = word_max_w
            if item.due_time and item.due_time <= os.time() then
                due_widget = TextWidget:new{
                    text = _("Due"), face = list_info_face, bold = true,
                    fgcolor = Blitbuffer.COLOR_GRAY_3,
                    padding = 0,
                    max_width = math.floor(word_max_w / 2),
                }
                book_max_w = book_max_w - due_widget:getWidth() - pad
            end
            local book_widget = TextWidget:new{
                text = item.book_title:gsub("[\r\n]+", " "),
                face = list_info_face, fgcolor = subtitle_color, padding = 0, max_width = book_max_w,
            }
            local details = HorizontalGroup:new{ align = "center", book_widget }
            if due_widget then
                table.insert(details, HorizontalSpan:new{
                    width = word_max_w - book_widget:getWidth() - due_widget:getWidth(),
                })
                table.insert(details, due_widget)
            end
            local text_group = VerticalGroup:new{
                align = "left", word_widget, VerticalSpan:new{ width = Screen:scaleBySize(2) }, details,
            }
            if item.excerpt ~= "" then
                table.insert(text_group, 3, TextWidget:new{
                    text = item.excerpt:gsub("%s+", " "):match("^%s*(.-)%s*$"),
                    face = list_info_face, padding = 0, max_width = word_max_w,
                })
            end
            local text_y = math.floor((row_h - text_group:getSize().h) / 2)

            -- Checkbox zone: separate InputContainer for reliable tap handling
            local cm_container = InputContainer:new{
                dimen = Geom:new{ w = cm_zone_w, h = row_h },
            }
            cm_container[1] = CenterContainer:new{
                dimen = Geom:new{ w = cm_zone_w, h = row_h },
                checkmark,
            }
            local function rowTouchRange(container)
                return function()
                    -- Geom:contains includes its right edge. Each seam pixel belongs to one zone.
                    local box = container.dimen
                    return Geom:new{ x = box.x, y = box.y, w = box.w - 1, h = box.h }
                end
            end
            local checkbox_range = rowTouchRange(cm_container)
            cm_container.ges_events = {
                Tap = { GestureRange:new{ ges = "tap", range = checkbox_range } },
                Hold = { GestureRange:new{ ges = "hold", range = checkbox_range } },
            }
            cm_container.onTap = function()
                list_self:_toggleListSelection(item)
                return true
            end
            cm_container.onHold = function()
                list_self:_toggleListSelection(item)
                return true
            end

            local text_zone_w = content_w - cm_zone_w
            local text_container = InputContainer:new{
                dimen = Geom:new{ w = text_zone_w, h = row_h },
                FrameContainer:new{
                    width = text_zone_w,
                    height = row_h,
                    padding = 0,
                    padding_left = pad,
                    padding_top = math.max(text_y, 0),
                    bordersize = 0,
                    text_group,
                },
            }
            local text_range = rowTouchRange(text_container)
            text_container.ges_events = {
                Tap = { GestureRange:new{ ges = "tap", range = text_range } },
                Hold = { GestureRange:new{ ges = "hold", range = text_range } },
            }
            text_container.onTap = function()
                openCardById(item.id, list_self, list_self.ui, list_self)
                return true
            end
            text_container.onHold = function()
                list_self:_toggleListSelection(item)
                return true
            end

            local row_bg = FrameContainer:new{
                width = content_w,
                height = row_h,
                padding = 0,
                bordersize = 0,
                background = is_selected and Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE,
                HorizontalGroup:new{
                    cm_container,
                    text_container,
                },
            }

            return row_bg
        end

        function vbw:_showNoMatchingWords(query)
            local dialog
            local function changeSearch()
                UIManager:close(dialog)
                self:_showWordsSearch(query)
            end
            dialog = ButtonDialog:new{
                title = _("No matching words"),
                use_info_style = false,
                width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.74),
                buttons = {{
                    { id = "clear_search", text = _("Clear search"), font_bold = false,
                        height = touchTarget(), callback = function()
                            self:_setWordsSearch(nil, dialog)
                        end },
                    { id = "edit_search", text = _("Edit search"), font_bold = true,
                        height = touchTarget(), callback = changeSearch },
                }},
            }
            dialog:addWidget(TextBoxWidget:new{
                not_focusable = true,
                text = query:gsub("[\r\n]+", " "), face = list_word_face,
                width = dialog:getAddedWidgetAvailableWidth(),
                height = 2 * math.floor(list_word_face.size * 1.3 + 0.5),
                height_adjust = true, height_overflow_show_ellipsis = true,
                auto_para_direction = true,
            })
            Windows.show(self, dialog)
        end

        function vbw:_setWordsSearch(query, dialog)
            if query == "" then query = nil end
            local items
            if query ~= self._search_query then
                local err
                items, err = getWords(query)
                if not items then
                    logger.warn("Vocab Words: unable to search", err)
                    UIManager:show(Notification:new{ text = _("Couldn’t load your cards") })
                    return
                end
            end
            if dialog then UIManager:close(dialog) end
            if not items then return end
            if query and #items == 0 then
                self:_showNoMatchingWords(query)
                return
            end
            self._search_query = query
            self._list_items = items
            self._list_page = 1
            self._list_selected = {}
            self:_populateItems()
        end

        function vbw:_showWordsSearch(draft)
            local dialog
            dialog = InputDialog:new{
                title = _("Search words"), input = draft or self._search_query or "",
                buttons = {{
                    { id = "close", text = _("Cancel"), font_bold = false, callback = function() UIManager:close(dialog) end },
                    { text = _("Search"), is_enter_default = true, callback = function()
                        self:_setWordsSearch(dialog:getInputText(), dialog)
                    end },
                }},
            }
            Windows.show(self, dialog)
            dialog:onShowKeyboard()
        end

        function vbw:_populateListView()
            local counts = summary()
            if not self._list_items then
                self._list_items = getWords(self._search_query)
                if self._list_items then
                    local visible_selection = {}
                    for _, item in ipairs(self._list_items) do
                        if self._list_selected[item.id] then visible_selection[item.id] = true end
                    end
                    self._list_selected = visible_selection
                end
            end
            if self._search_query and self._list_items and #self._list_items == 0 then
                -- The book filter or the database may remove an applied search's last result.
                self._search_query = nil
                self._list_page = 1
                self._list_selected = {}
                self._list_items = getWords(nil)
            end
            if not counts or not self._list_items then
                self:_showState(_("Couldn’t load your cards"), nil, {{ _("Retry"), function() self:reloadItems() end }})
                return
            end
            if #self._list_items == 0 then
                if counts.count == 0 then
                    self:_showState(_("No saved words yet"), _("Look up a word while reading and choose Add to Vocabulary."),
                        {{ _("Return"), function() self:onClose() end }})
                else
                    self:_showState(_("No words in these books"), nil, {
                        { _("Filter books"), function() self:onShowFilter() end },
                    })
                end
                return
            end
            self:_setupListLayout()

            local search_label = self._search_query and _("Search active") or _("Search words")
            self:_appendButtons({
                { search_label, function() self:_showWordsSearch() end, self._search_query ~= nil },
                { _("Filter books"), function() self:onShowFilter() end },
            }, touchTarget(), true)

            local content_w = self.item_width
            local idx_start = (self._list_page - 1) * self._list_items_per_page + 1
            local idx_end = math.min(idx_start + self._list_items_per_page - 1, #self._list_items)

            local center_w = self._float_w
            for idx = idx_start, idx_end do
                local item = self._list_items[idx]
                local row = self:_buildListItem(item, content_w)
                table.insert(self.main_content, CenterContainer:new{
                    dimen = Geom:new{ w = center_w, h = self._list_row_height },
                    row,
                })
                if idx < idx_end then
                    table.insert(self.main_content, CenterContainer:new{
                        dimen = Geom:new{ w = center_w, h = self._list_sep_height },
                        LineWidget:new{
                            dimen = Geom:new{ w = content_w, h = self._list_sep_height },
                            background = Blitbuffer.COLOR_LIGHT_GRAY,
                        },
                    })
                end
            end

            local selected_count = 0
            for _ in pairs(self._list_selected) do selected_count = selected_count + 1 end

            local footer_h = self._action_btn_h + action_rule_height + Size.padding.default
            if self._list_pages > 1 then footer_h = footer_h + Size.padding.default + self._nav_row_h end

            local n_rows = idx_end - idx_start + 1
            local rows_h = n_rows * self._list_row_height + math.max(0, n_rows - 1) * self._list_sep_height
            local total_content_h = self._float_h - self._title_height - touchTarget() - action_rule_height
            local filler_h = math.max(0, total_content_h - rows_h - footer_h)
            if filler_h > 0 then
                table.insert(self.main_content, VerticalSpan:new{ width = filler_h })
            end

            if selected_count > 0 then
                self:_appendButtons({
                    { _("Delete"), function() self:_deleteSelectedItems() end },
                    { _("Clear selection"), function()
                        self._list_selected = {}
                        self:_populateItems()
                    end, detail = T(_("%1 selected"), selected_count) },
                }, self._action_btn_h)
            else
                self:_appendButtons({
                    { _("Start review"), function() self:_startReview() end, true,
                        detail = T(_.ngettext("%1 card due", "%1 cards due", counts.due), counts.due) },
                }, self._action_btn_h)
            end

            -- Hide overlay footer entirely (line + buttons) so it doesn't overlap inline nav
            self:_showOverlayFooter(false)

            self.pages = self._list_pages
            self.show_page = self._list_page

            if self._list_pages > 1 then
                local nav_btn_w, nav_btn_h = self._nav_button_w, self._nav_row_h
                local nav_page_btn = Button:new{
                    text = T(_("Page %1 of %2"), self._list_page, self._list_pages),
                    bordersize = 0, radius = 0, margin = 0,
                    width = content_w - 4 * nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    text_font_face = "pgfont",
                    text_font_bold = false,
                    hold_input = {
                        title = _("Enter page number"),
                        input_type = "number",
                        hint_func = function()
                            return string.format("(1 - %s)", self._list_pages)
                        end,
                        callback = function(input)
                            local page = tonumber(input)
                            if page and page >= 1 and page <= self._list_pages then
                                self:goToPage(page)
                            end
                        end,
                        ok_text = _("Go to page"),
                    },
                    call_hold_input_on_tap = true,
                }
                local chevron_left = "chevron.left"
                local chevron_right = "chevron.right"
                local chevron_first = "chevron.first"
                local chevron_last = "chevron.last"
                if BD.mirroredUILayout() then
                    chevron_left, chevron_right = chevron_right, chevron_left
                    chevron_first, chevron_last = chevron_last, chevron_first
                end
                local nav_first = Button:new{
                    icon = chevron_first,
                    width = nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    bordersize = 0, radius = 0,
                    enabled = self._list_page > 1,
                    callback = function() self:goToPage(1) end,
                }
                local nav_prev = Button:new{
                    icon = chevron_left,
                    width = nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    bordersize = 0, radius = 0,
                    callback = function() self:prevPage() end,
                }
                local nav_next = Button:new{
                    icon = chevron_right,
                    width = nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    bordersize = 0, radius = 0,
                    callback = function() self:nextPage() end,
                }
                local nav_last = Button:new{
                    icon = chevron_last,
                    width = nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    bordersize = 0, radius = 0,
                    enabled = self._list_page < self._list_pages,
                    callback = function() self:goToPage(self._list_pages) end,
                }
                table.insert(self.main_content, CenterContainer:new{
                    dimen = Geom:new{ w = center_w, h = Size.padding.default },
                    actionRule(content_w),
                })
                table.insert(self.main_content, CenterContainer:new{
                    dimen = Geom:new{ w = center_w, h = self._nav_row_h },
                    HorizontalGroup:new{ nav_first, nav_prev, nav_page_btn, nav_next, nav_last },
                })
            end
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })

            -- Update title
            self.title_bar:setTitle(T(_("Words (%1)"), #self._list_items), true)

            UIManager:setDirty(self, function()
                return "ui", self.dimen
            end)
        end

        function vbw:_toggleListSelection(item)
            if self._list_selected[item.id] then
                self._list_selected[item.id] = nil
            else
                self._list_selected[item.id] = true
            end
            local ok, err = pcall(self._populateItems, self)
            if not ok then logger.warn("Vocab anki: toggle selection error:", err) end
        end

        function vbw:_deleteSelectedItems()
            local ids = {}
            for id in pairs(self._list_selected) do table.insert(ids, id) end
            if #ids == 0 then return end
            Windows.show(self, ConfirmBox:new{
                text = T(_.ngettext("Delete %1 selected card?", "Delete %1 selected cards?", #ids), #ids),
                ok_text = _("Delete"),
                ok_callback = function()
                    if not deleteCards(ids) then return end
                    self._list_selected = {}
                    self._list_items = nil
                    self.review_queue = nil
                    local ok2, err2 = pcall(self._populateItems, self)
                    if not ok2 then logger.warn("Vocab anki: delete refresh error:", err2) end
                    UIManager:show(Notification:new{
                        text = T(_.ngettext("%1 card deleted.", "%1 cards deleted.", #ids), #ids),
                    })
                end,
            })
        end

        function vbw:vocabularyCardChanged(id)
            if self._view_mode == "list" then
                self:reloadItems()
            elseif self.review_item and self.review_item.id == id then
                self.review_item = nil
                self.review_revealed = false
                self:_renderCurrentCard()
            end
        end

        -- Pagination overrides (mode-aware)
        local orig_nextPage = vbw.nextPage
        function vbw:nextPage()
            if self._view_mode == "list" then
                if self._list_pages > 1 then
                    self._list_page = self._list_page >= self._list_pages and 1 or self._list_page + 1
                    self:_populateItems()
                end
            elseif orig_nextPage then
                orig_nextPage(self)
            end
        end

        local orig_prevPage = vbw.prevPage
        function vbw:prevPage()
            if self._view_mode == "list" then
                if self._list_pages > 1 then
                    self._list_page = self._list_page <= 1 and self._list_pages or self._list_page - 1
                    self:_populateItems()
                end
            elseif orig_prevPage then
                orig_prevPage(self)
            end
        end

        local orig_goToPage = vbw.goToPage
        function vbw:goToPage(page)
            if self._view_mode == "list" then
                self._list_page = math.max(1, math.min(page, self._list_pages))
                self:_populateItems()
            elseif orig_goToPage then
                orig_goToPage(self, page)
            end
        end

        -- Re-register Swipe gesture with current dimen
        vbw.ges_events.Swipe = {
            GestureRange:new{
                ges = "swipe",
                range = function() return vbw.dimen end,
            }
        }

        -- Swipe handling (mode-aware)
        local orig_onSwipe = vbw.onSwipe
        function vbw:onSwipe(arg, ges_ev)
            local direction = BD.flipDirectionIfMirroredUILayout(ges_ev.direction)
            if direction == "northwest" or direction == "northeast"
                    or direction == "southwest" or direction == "southeast" then
                return orig_onSwipe(self, arg, ges_ev)
            end
            if self._view_mode == "list" then
                if direction == "west" then
                    self:nextPage()
                elseif direction == "east" then
                    self:prevPage()
                elseif direction == "south" then
                    self:onClose()
                end
                return true
            end
            if direction == "south" then
                self:_backToWords()
            end
            return true
        end

        function vbw:onBack()
            if self._view_mode == "list" then
                self:onClose()
            else
                self:_backToWords()
            end
            return true
        end

        -- Close the window and refresh the exposed screen.
        local orig_onClose = vbw.onClose
        function vbw:onClose()
            self.review_queue = nil
            self.review_item = nil
            if orig_onClose then
                local ok, err = pcall(orig_onClose, self)
                if not ok then
                    logger.warn("Vocab anki: orig onClose error:", err)
                    pcall(UIManager.close, UIManager, self)
                end
            end
            UIManager:setDirty("all", function()
                return "ui", Geom:new{ w = Screen:getWidth(), h = Screen:getHeight(), x = 0, y = 0 }
            end)
        end

        -- Menu (mode-aware)
        function vbw:onShowMenu()
            if self._actions_menu then return end
            local dialog
            local buttons = {}

            if self.getSaveContextButton then
                table.insert(buttons, { self:getSaveContextButton(function() UIManager:close(dialog) end) })
            end

            if self.showSyncSettings then
                table.insert(buttons, {
                    {
                        id = "cloud_sync",
                        text = _("Cloud sync"),
                        callback = function()
                            self:showSyncSettings(function() UIManager:close(dialog) end)
                        end,
                    },
                })
            end

            if self._view_mode == "list" then
                table.insert(buttons, {
                    {
                        text = _("Select all"),
                        callback = function()
                            UIManager:close(dialog)
                            if self._list_items then
                                for _, it in ipairs(self._list_items) do
                                    self._list_selected[it.id] = true
                                end
                                self:_populateItems()
                            end
                        end,
                    },
                })
            end

            table.insert(buttons, {
                {
                    text = _("Reset all progress"),
                    callback = function()
                        UIManager:close(dialog)
                        Windows.show(self, ConfirmBox:new{
                            text = _("Reset progress of all words?"),
                            ok_text = _("Reset"),
                            ok_callback = function()
                                if resetProgress() then self:reloadItems() end
                            end,
                        })
                    end,
                },
            })

            local target = touchTarget()
            local inner_width = target
            local button_face = Font:getFace("cfont", 18)
            for _, row in ipairs(buttons) do
                local button = row[1]
                local label = TextWidget:new{
                    text = button.checked_func and button.text .. Button.checkmark or button.text,
                    face = button_face,
                }
                inner_width = math.max(inner_width, label:getSize().w + 2 * Size.padding.large)
                label:free()
                button.close_on_tap = true
                button.align = "left"
                button.font_size = 18
                button.font_bold = false
                button.height = target - 2 * Size.padding.buttontable
            end
            local gap = Size.margin.default
            local width = math.min(self._float_w - 2 * gap,
                inner_width + 2 * (Size.border.window + Size.padding.button))
            dialog = ButtonDialog:new{
                width = width,
                buttons = buttons,
                dismissable = true,
                onCloseWidget = function(closing)
                    if self._actions_menu == closing then self._actions_menu = nil end
                    UIManager:setDirty(nil, function()
                        return "ui", closing.movable.dimen
                    end)
                end,
            }
            local layout = package.loaded.kindle_action_layout
            if layout then
                layout.attachTitleMenu(dialog, self.title_bar, self)
            end
            self._actions_menu = dialog
            Windows.show(self, dialog)
        end

        -- Build floating window frame
        vbw:_populateItems()

        local main_group = VerticalGroup:new{
            title_panel,
            vbw.main_content,
        }
        vbw._main_group = main_group
        local content_with_footer = OverlapGroup:new{
            dimen = float_dimen:copy(),
            main_group,
            footer,
        }

        local inner_frame = FrameContainer:new{
            width = frame_w,
            height = frame_h,
            padding = 0,
            bordersize = border_w,
            radius = 0,
            background = Blitbuffer.COLOR_WHITE,
            content_with_footer,
        }
        vbw._vocab_frame = inner_frame

        local screen_dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }

        vbw[1] = CenterContainer:new{
            dimen = screen_dimen,
            inner_frame,
        }

        vbw.covers_fullscreen = false -- The margins show the underlying window.

    end

    logger.info("Vocab anki patch applied successfully")
end)

logger.info("Vocab anki patch loaded")
