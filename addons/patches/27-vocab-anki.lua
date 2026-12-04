local logger = require("logger")
logger.info("Applying vocab anki patch")

local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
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
            SELECT word, due_time, title.name as book_title FROM vocabulary
            LEFT JOIN title ON title_id = title.id
            WHERE COALESCE(filter, 1) = 1 ORDER BY create_time DESC, word
        ]])
        local items = {}
        local needle = query and Utf8Proc.lowercase(query, true) or ""
        for i, word in ipairs(results and results.word or {}) do
            if needle == "" or Utf8Proc.lowercase(word, true):find(needle, 1, true) then
                table.insert(items, {
                    word = word, book_title = results.book_title[i], due_time = tonumber(results.due_time[i]),
                })
            end
        end
        return items
    end)
end

local function getDueWords(cutoff)
    return readVocabulary(function(conn)
        local results = conn:exec([[
            SELECT word FROM vocabulary LEFT JOIN title ON title_id = title.id
            WHERE COALESCE(filter, 1) = 1 AND due_time <= ]] .. cutoff .. [[ ORDER BY due_time, word
        ]])
        return results and results.word or {}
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

local function getReviewCard(word, cutoff)
    return readVocabulary(function(conn)
        local row = runStatement(conn, [[
            SELECT create_time, review_time, due_time, review_count, streak_count,
                note, source, prev_context, next_context, highlight, title.name
            FROM vocabulary LEFT JOIN title ON title_id = title.id
            WHERE word = ? AND due_time <= ? AND COALESCE(filter, 1) = 1
        ]], word, cutoff)
        if not row then return false end
        return {
            word = word, create_time = tonumber(row[1]), review_time = tonumber(row[2]), due_time = tonumber(row[3]),
            review_count = tonumber(row[4]) or 0, streak_count = tonumber(row[5]) or 0,
            note = row[6], source = row[7], prev_context = row[8], next_context = row[9],
            highlight = row[10], book_title = row[11],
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
        ]])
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

local function deleteWords(words)
    return writeVocabulary(_("Unable to delete vocabulary."), function(conn)
        local stmt = conn:prepare("DELETE FROM vocabulary WHERE word = ?")
        for _, word in ipairs(words) do
            stmt:bind(word)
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
            word = item.word, review_count = item.review_count, streak_count = item.streak_count,
            review_time = item.review_time, due_time = item.due_time,
        }
        DB:gotOrForgot(reviewed, is_got)
        runStatement(conn, [[
            UPDATE vocabulary
            SET review_count = ?, streak_count = ?, review_time = ?, due_time = ?
            WHERE word = ? AND create_time = ? AND review_time IS ? AND due_time = ?
                AND COALESCE(review_count, 0) = ? AND COALESCE(streak_count, 0) = ?
                AND note IS ? AND source IS ?
                AND COALESCE((SELECT filter FROM title WHERE id = vocabulary.title_id), 1) = 1
        ]], reviewed.review_count, reviewed.streak_count, reviewed.review_time, reviewed.due_time,
            item.word, item.create_time, item.review_time, item.due_time, item.review_count, item.streak_count,
            item.note, item.source)
        applied = tonumber(conn:rowexec("SELECT changes()")) == 1
    end)
    if saved then return applied end
end

local function resetProgress()
    return writeVocabulary(_("Unable to reset review progress."), function(conn)
        conn:exec(string.format("UPDATE vocabulary SET review_count = 0, streak_count = 0, due_time = %d", os.time()))
    end)
end

local function touchTarget()
    return math.ceil(9.6 * (Device:getDeviceScreenDPI() or Screen:getDPI()) / 25.4)
end

local action_fill = Blitbuffer.COLOR_GRAY_E
local action_rule_height = Size.line.medium

local function actionRule(width)
    return LineWidget:new{
        dimen = Geom:new{ w = width, h = action_rule_height },
        background = Blitbuffer.COLOR_GRAY,
    }
end

local function setActionFill(button)
    button.background = action_fill
    button.frame.background = action_fill
    -- A wrapped Button label uses a TextBoxWidget with its own opaque background.
    local label = button.label_widget
    if label.bgcolor and label.bgcolor ~= action_fill then
        label.bgcolor = action_fill
        label:update()
    end
end

local ActionButton = Button:extend{}

function ActionButton:init()
    Button.init(self)
    if self.background == action_fill then setActionFill(self) end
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
            background = bold and action_fill or Blitbuffer.COLOR_WHITE,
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

local function markPrimary(button_table, id)
    local button = button_table:getButtonById(id or "vocab_primary")
    if button then setActionFill(button) end
end

local VocabularyInput = InputDialog:extend{}

function VocabularyInput:init()
    InputDialog.init(self)
    markPrimary(self.button_table)
end

local function nonempty(value)
    return value and value ~= "" and value or nil
end

local function citation(item)
    local source = package.loaded.vocab_notes.decodeSource(item)
    local title = (source and nonempty(source[5])) or nonempty(item.book_title)
    local selected = (source and nonempty(source[4])) or nonempty(item.highlight)
    local before, after = nonempty(item.prev_context), nonempty(item.next_context)
    if not (selected or before or after) then return nil, title, source end
    local quote = Quote.mark(selected or item.word)
    -- Capture includes its own boundary whitespace, but older rows can lack it.
    if before then quote = before .. (before:match("%s$") and "" or " ") .. quote end
    if after then quote = quote .. (after:match("^%s") and "" or " ") .. after end
    return quote, title, source
end

local function fitViewerHeight(self, maximum, inset, min_lines)
    if #self.text > 2048 then return maximum end
    local settings = G_reader_settings:readSetting("textviewer_text_types", {})
    local lookup = settings[self.text_type] or self.text_types[self.text_type]
    local face = Font:getFace(lookup.monospace_font and "smallinfont" or "x_smallinfofont", lookup.font_size)
    local measure = TextBoxWidget:new{
        text = self.text, face = face, auto_para_direction = true, for_measurement_only = true,
        width = self.width - 2 * inset - ScrollTextWidget.scroll_bar_width - ScrollTextWidget.text_scroll_span,
    }
    local body_h = math.max(min_lines, measure:getAllLineCount()) * measure:getLineHeight() + 2 * inset
    measure:free()
    local dock = ButtonTable:new{
        width = self.width - 2 * self.button_padding, buttons = self.buttons_table, zero_sep = true,
    }
    local height = self.title_height + body_h + dock:getSize().h
    dock:free()
    return math.min(maximum, height)
end

local function passagePage(item, reader)
    if reader then
        local position, source_matches = package.loaded.vocab_notes.resolveSource(item, reader)
        local page, page_count = Passage.pageFor(reader, position)
        return page, page_count, source_matches
    end
end

local function passageUnavailable()
    UIManager:show(Notification:new{ text = _("This passage is no longer available.") })
end

local function viewInBook(item, reader, owner, source, on_source_lost)
    local page, page_count, source_matches = passagePage(item, reader)
    if not page then return false end
    if source then source:onClose() end
    Passage.show(owner, reader, page, page_count, source_matches, on_source_lost)
    return true
end

local SourceView = Quote.viewer:extend{}

function SourceView:init(reinit)
    local inset = self.text_padding + self.text_margin
    local max_height = Screen:getHeight() - Screen:scaleBySize(30)
    self.width = self.width or Screen:getWidth() - Screen:scaleBySize(30)
    local width = self.width - 2 * inset
    local face = Font:getFace("x_smallinfofont", 20)
    local book = VerticalGroup:new{ align = "left",
        TextBoxWidget:new{
            text = self.book_title, width = width, face = face, bold = true, auto_para_direction = true,
            height = math.floor(face.size * 2.6 + 0.5), height_adjust = true,
            height_overflow_show_ellipsis = true,
        },
    }
    if self.book_metadata ~= "" then
        table.insert(book, TextWidget:new{
            text = self.book_metadata, face = list_info_face, fgcolor = subtitle_color, max_width = width,
        })
    end
    local header = FrameContainer:new{ padding = inset, bordersize = 0, book }
    self.height = fitViewerHeight(self, max_height - header:getSize().h, inset, 1)
    if self.has_quote then
        Quote.viewer.init(self, reinit)
    else
        TextViewer.init(self, reinit)
    end
    markPrimary(self.button_table)
    table.insert(self.frame[1], 2, header)
    self.frame[1]:resetLayout()
    self.book_heading = book[1]
end

local function showSource(owner, item, reader)
    local quote, title, source = citation(item)
    local metadata = {}
    if source and nonempty(source[6]) then table.insert(metadata, source[6]) end
    if source and type(source[3]) == "number" then table.insert(metadata, T(_("Page %1"), source[3])) end
    local viewer
    local commands = {{
        text = _("Back"), height = touchTarget(), font_bold = false, callback = function() viewer:onClose() end,
    }}
    if passagePage(item, reader) then
        table.insert(commands, {
            id = "vocab_primary", text = _("View in book"), height = touchTarget(), font_bold = true,
            callback = function()
                if viewInBook(item, reader, owner, viewer) then return end
                commands[2] = nil
                local previous = viewer.movable
                local old_region = previous.dimen:copy()
                viewer:reinit()
                viewer.movable._moved_offset_x = previous._moved_offset_x
                viewer.movable._moved_offset_y = previous._moved_offset_y
                UIManager:setDirty("all", function()
                    return "ui", old_region:combine(viewer.movable.dimen)
                end)
                passageUnavailable()
            end,
        })
    end
    local probe = TitleBar:new{
        title = _("Source details"), width = Screen:getWidth() - Screen:scaleBySize(30),
        left_icon = "appbar.menu", close_callback = function() end,
    }
    local title_height = probe:getHeight()
    probe:free()
    viewer = SourceView:new{
        title = _("Source details"), title_height = title_height, text = quote or _("No saved passage"),
        has_quote = quote ~= nil, text_type = "lookup", buttons_table = { commands },
        book_title = title or _("No book source"), book_metadata = table.concat(metadata, " · "),
    }
    Windows.attachTextMenu(viewer)
    Windows.show(owner, viewer)
end

local function reviewAttribution(self, item, book)
    local target = touchTarget()
    local button
    if passagePage(item, self.ui) then
        local text = _("View in book")
        local font_size = 18
        local padding = Size.padding.large
        local label_width = Layout.measure({
            text = text, font_size = font_size, font_bold = false, label_padding = padding,
        }, target)
        local function hideUnavailableAction()
            button:disable()
            button:setText("", button.width)
            UIManager:setDirty(self, "ui", button.dimen)
        end
        button = Button:new{
            text = text, width = math.min(self.item_width - target, label_width), height = target,
            padding_v = 0, padding_h = padding, margin = 0, bordersize = 0,
            text_font_size = font_size, text_font_bold = false,
            callback = function()
                if self.review_item == item and not viewInBook(item, self.ui, self, nil, hideUnavailableAction) then
                    hideUnavailableAction()
                    passageUnavailable()
                end
            end,
        }
    end
    if not book and not button then return end
    local label = TextWidget:new{
        text = book or "", face = Quote.face(), fgcolor = subtitle_color,
        max_width = self.item_width - (button and (button.width + action_rule_height) or 0) - 2 * Size.padding.default,
    }
    if not button then
        return FrameContainer:new{ bordersize = 0, padding = Size.padding.default, label }
    end
    local attribution = HorizontalGroup:new{ align = "center",
        HorizontalSpan:new{ width = Size.padding.default },
        label, HorizontalSpan:new{
            width = self.item_width - label:getWidth() - button.width - Size.padding.default - action_rule_height,
        },
        LineWidget:new{
            dimen = Geom:new{ w = action_rule_height, h = target - 2 * Size.padding.small },
            background = Blitbuffer.COLOR_GRAY,
        },
        button,
    }
    return attribution, button
end

local function renderReviewContent(self, item, has_definition)
    local quote, book = citation(item)
    local revealed = self.review_revealed
    local padding = Size.padding.default
    local body_h = self._float_h - self._title_height - touchTarget() - action_rule_height - 2 * padding
    local stack = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = padding } }
    local attribution, source_button = reviewAttribution(self, item, book)
    local heading_h = padding
    local answer = revealed and (has_definition and item.note or _("No definition saved"))
    if revealed or quote then
        local word = TextBoxWidget:new{
            text = item.word, face = card_word_face, width = self.item_width, auto_para_direction = true,
            height = math.floor(card_word_face.size * 2.6 + 0.5), height_adjust = true,
            height_overflow_show_ellipsis = true,
        }
        if revealed and word.line_with_ellipsis then
            answer = TextBoxWidget.PTF_HEADER .. TextBoxWidget.PTF_BOLD_START
                .. item.word .. TextBoxWidget.PTF_BOLD_END .. "\n\n" .. answer
            word:free()
        else
            heading_h = heading_h + word:getSize().h + padding
            table.insert(stack, word)
            table.insert(stack, VerticalSpan:new{ width = padding })
        end
    end
    local available = body_h - heading_h - padding - (attribution and attribution:getSize().h or 0)
    local content
    if not revealed and quote then
        content = Quote.body(quote, self.item_width, available, self)
    else
        content = ScrollTextWidget:new{
            text = answer or item.word,
            face = revealed and card_note_face or card_word_face,
            width = self.item_width, height = available, auto_para_direction = true, dialog = self,
        }
    end
    table.insert(stack, content)
    if attribution then table.insert(stack, attribution) end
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
    dialog = VocabularyInput:new{
        title = _("Definition"), input = item.note or "", allow_newline = true,
        use_available_height = true, add_scroll_buttons = true,
        buttons = {{
            { id = "close", text = _("Cancel"), font_bold = false, height = touchTarget(),
                callback = function() UIManager:close(dialog) end },
            { id = "vocab_primary", text = _("Save definition"), height = touchTarget(), is_enter_default = true,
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

local CardView = TextViewer:extend{}

function CardView:init(reinit)
    local inset = self.text_padding + self.text_margin
    local schedule = FrameContainer:new{
        padding = 0, padding_left = inset, padding_right = inset, padding_top = Size.padding.default,
        bordersize = 0,
        TextBoxWidget:new{
            text = self.schedule, face = list_info_face, fgcolor = subtitle_color,
            width = self.width - 2 * inset, auto_para_direction = true,
        },
    }
    local available_h = self.max_frame_height - 2 * Size.border.window - schedule:getSize().h
    self.height = fitViewerHeight(self, available_h, inset, 3)
    local previous_frame = reinit and self.frame.dimen
    if reinit then self.frame:free() end
    TextViewer.init(self, reinit)
    markPrimary(self.button_table)
    -- Keep the glyph size and expand its touch target.
    for _, button in ipairs({ self.titlebar.left_button, self.titlebar.right_button }) do
        local extra_height = touchTarget() - button:getSize().h
        if extra_height > 0 then
            button.padding_bottom = button.padding_bottom + extra_height
            button:update()
        end
    end
    local group = self.frame[1]
    table.insert(group, 2, schedule)
    group:resetLayout()
    self.schedule_widget = schedule[1]
    if self.owner_frame then
        local size = self.frame:getSize()
        local owner = self.owner_frame
        local offset = function(origin, length, frame_length, screen_length)
            local centered = origin + math.floor((length - frame_length) / 2)
            return math.max(0, math.min(centered, screen_length - frame_length))
                - math.floor((screen_length - frame_length) / 2)
        end
        self.movable:setMovedOffset(Geom:new{
            x = offset(owner.x, owner.w, size.w, Screen:getWidth()),
            y = offset(owner.y, owner.h, size.h, Screen:getHeight()),
        })
    end
    if previous_frame then UIManager:setDirty("all", "partial", previous_frame) end
end

local function openCard(word, owner, reader, words)
    local notes = package.loaded.vocab_notes
    if not notes or (owner and (not UIManager:isWidgetShown(owner)
            or Ownership.isClosing(owner))) then return end

    local item, err = notes.getCard(word)
    if item == false then
        if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
        if words and UIManager:isWidgetShown(words) then words:vocabularyCardChanged(word) end
        return
    elseif not item then
        logger.warn("Vocab: unable to read card", err)
        UIManager:show(Notification:new{ text = _("Unable to read Vocabulary.") })
        return
    end

    local viewer
    local function refreshWords()
        if words and UIManager:isWidgetShown(words) then words:vocabularyCardChanged(word) end
    end
    local function confirmDelete()
        Windows.show(viewer, ConfirmBox:new{
            text = _("Delete this Vocabulary card?"), ok_text = _("Delete"),
            keep_dialog_open = true,
            ok_callback = function()
                if not deleteWords({ word }) then return end
                viewer:onClose()
                refreshWords()
                if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
            end,
        })
    end

    local title = word:gsub("[\r\n]+", " ")
    local text = item.note and item.note ~= "" and item.note or _("No definition saved")
    local width = Screen:getWidth() - Screen:scaleBySize(30)
    local max_frame_height = Screen:getHeight() - Screen:scaleBySize(30)
    local owner_frame = owner and (owner.dict_frame and owner.dict_frame.dimen
        or owner.getContentSize and owner:getContentSize())
    if owner_frame and owner_frame.w > 0 and owner_frame.h > 0 then
        local inset = Size.padding.large + Size.border.window
        width = math.min(width, owner_frame.w - 2 * inset)
        if owner_frame.h >= 5 * touchTarget() then
            max_frame_height = math.min(max_frame_height, owner_frame.h - 2 * inset)
        end
    else
        owner_frame = nil
    end
    -- Use TitleBar's own truncation check so long headwords stay fully readable.
    local probe = TitleBar:new{
        title = title, width = width, align = "left", with_bottom_line = true,
        left_icon = "appbar.menu", close_callback = function() end,
    }
    if probe.title_widget:isTruncated() then
        title = _("Word details")
        text = word .. "\n\n" .. text
    end
    local title_height = probe:getHeight()
    probe:free()
    local actions = {
        { text = _("Source details"), callback = function() showSource(viewer, item, reader) end },
        {
            id = "vocab_primary",
            text = item.note and item.note ~= "" and _("Edit definition") or _("Add definition"),
            font_bold = true, callback = function()
                editDefinition(viewer, item, function()
                    refreshWords()
                    if not owner then viewer:onClose() end
                    openCard(word, owner, reader, words)
                end)
            end,
        },
    }
    for _, action in ipairs(actions) do
        action.font_size = 18
        if action.font_bold == nil then action.font_bold = false end
    end
    local dock_width = width - 2 * TextViewer.button_padding
    local rows = Layout.toolbarRows(actions, dock_width)
    local schedule = item.due_time and (item.due_time <= os.time() and _("Due now")
        or T(_("Due in %1"), formatTimeUntil(item.due_time))) or _("No review scheduled")
    viewer = CardView:new{
        title = title, text = text, text_type = "lookup", schedule = schedule,
        width = width, title_height = title_height, buttons_table = rows,
        max_frame_height = max_frame_height, owner_frame = owner_frame,
    }
    Windows.attachTextMenu(viewer, { text = _("Delete"), align = "left", callback = confirmDelete })
    Windows.show(owner, viewer, "_vocab_card")
    return true
end

package.loaded.vocab_card = openCard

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
        if widget and widget._populateItems and widget.vocabbuilder then
            local ok, err = pcall(patchVocabWidget, widget)
            if not ok then logger.warn("Vocab anki patch error:", err) end
        end
        return orig_uimanager_show(self, widget, ...)
    end

    patchVocabWidget = function(vbw)
        if not vbw or not vbw._populateItems then return end
        if vbw._anki_patched then return end
        vbw._anki_patched = true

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
            align = "center",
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
            vbw.key_events.Back = vbw.key_events.Close
            vbw.key_events.Close = nil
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
            local queue, err = getDueWords(self.review_cutoff)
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
            self._review_lookup_callback = nil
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

        function vbw:_renderCurrentCard()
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

            local has_definition = item.note and item.note ~= ""
            local revealed = self.review_revealed

            local function refreshDefinition()
                if self.review_item == item then
                    self.review_item = nil
                    self:_renderCurrentCard()
                end
            end

            local actions
            if not revealed then
                actions = {{ _("Show answer"), function()
                    self.review_revealed = true
                    self:_renderCurrentCard()
                end, true }}
            elseif not has_definition then
                actions = {
                    { _("Skip"), function() self:advanceReview() end },
                    { _("Add definition"), function() editDefinition(self, item, refreshDefinition) end, true },
                }
                if self.ui and self.ui.dictionary then
                    table.insert(actions, 2, { _("Look up"), function()
                        self._review_lookup_callback = refreshDefinition
                        self.ui:handleEvent(Event:new("LookupWord", item.word, true, nil, nil, nil, refreshDefinition))
                    end })
                end
            else
                local again = reviewInterval(DB, item, false)
                local remembered = reviewInterval(DB, item, true)
                actions = {
                    { _("Again"), function() self:_reviewAnswer(false, item) end, true, detail = again },
                    { _("Remembered"), function() self:_reviewAnswer(true, item) end, true, detail = remembered },
                }
            end

            local source_button = renderReviewContent(self, item, has_definition)
            if source_button then table.insert(self.layout, { source_button }) end
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
            self:_appendButtons(actions, touchTarget())
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end

        function vbw:_reviewAnswer(is_got, item)
            if not self.review_revealed or not item or self.review_item ~= item or not item.note or item.note == "" then return end
            local saved = saveReview(DB, item, is_got)
            if saved == nil then return end
            if not saved then
                self.review_item = nil
                self.review_revealed = false
                self:_renderCurrentCard()
                if self.review_item and self.review_item.word == item.word then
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
            local row_h = math.max(Screen:scaleBySize(68), touchTarget())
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
            local is_selected = self._list_selected[item.word] == true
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
                max_width = word_max_w,
            }

            local info_text = (item.book_title or ""):gsub("[\r\n]+", " ")
            if item.due_time and item.due_time <= os.time() then
                info_text = info_text == "" and _("Due") or T(_("Due · %1"), info_text)
            end
            local info_widget = TextWidget:new{
                text = info_text,
                face = list_info_face,
                fgcolor = subtitle_color,
                max_width = word_max_w,
            }

            local text_group = VerticalGroup:new{
                align = "left",
                word_widget,
                VerticalSpan:new{ width = Screen:scaleBySize(2) },
                info_widget,
            }
            local text_h = text_group:getSize().h
            local text_y = math.floor((row_h - text_h) / 2)

            -- Checkbox zone: separate InputContainer for reliable tap handling
            local cm_container = InputContainer:new{
                dimen = Geom:new{ w = cm_zone_w, h = row_h },
            }
            cm_container[1] = CenterContainer:new{
                dimen = Geom:new{ w = cm_zone_w, h = row_h },
                checkmark,
            }
            cm_container.ges_events = {
                Tap = { GestureRange:new{ ges = "tap", range = function() return cm_container.dimen end } },
                Hold = { GestureRange:new{ ges = "hold", range = function() return cm_container.dimen end } },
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
            text_container.ges_events = {
                Tap = { GestureRange:new{ ges = "tap", range = function() return text_container.dimen end } },
                Hold = { GestureRange:new{ ges = "hold", range = function() return text_container.dimen end } },
            }
            text_container.onTap = function()
                openCard(item.word, list_self, list_self.ui, list_self)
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
            markPrimary(dialog.buttontable, "edit_search")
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
            dialog = VocabularyInput:new{
                title = _("Search words"), input = draft or self._search_query or "",
                buttons = {{
                    { id = "close", text = _("Cancel"), font_bold = false, callback = function() UIManager:close(dialog) end },
                    { id = "vocab_primary", text = _("Search"), is_enter_default = true, callback = function()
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
                        if self._list_selected[item.word] then visible_selection[item.word] = true end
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
                table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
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
            if self._list_selected[item.word] then
                self._list_selected[item.word] = nil
            else
                self._list_selected[item.word] = true
            end
            local ok, err = pcall(self._populateItems, self)
            if not ok then logger.warn("Vocab anki: toggle selection error:", err) end
        end

        function vbw:_deleteSelectedItems()
            local words = {}
            for word in pairs(self._list_selected) do table.insert(words, word) end
            if #words == 0 then return end
            Windows.show(self, ConfirmBox:new{
                text = T(_.ngettext("Delete %1 selected word?", "Delete %1 selected words?", #words), #words),
                ok_text = _("Delete"),
                ok_callback = function()
                    if not deleteWords(words) then return end
                    self._list_selected = {}
                    self._list_items = nil
                    self.review_queue = nil
                    local ok2, err2 = pcall(self._populateItems, self)
                    if not ok2 then logger.warn("Vocab anki: delete refresh error:", err2) end
                    UIManager:show(Notification:new{
                        text = T(_.ngettext("%1 word deleted.", "%1 words deleted.", #words), #words),
                    })
                end,
            })
        end

        function vbw:ownsLookup(owner)
            if not (owner and self._review_lookup_callback) then return false end
            local windows = require("ui/widget/dictquicklookup").window_list
            local in_chain = false
            for i = #windows, 1, -1 do
                local lookup = windows[i]
                if lookup == owner then in_chain = true end
                if in_chain and lookup.dict_close_callback == self._review_lookup_callback then return true end
            end
            return false
        end

        function vbw:vocabularyCardChanged(word)
            if self._view_mode == "list" then
                self:reloadItems()
            elseif self.review_item and self.review_item.word == word then
                self.review_item = nil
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
            self._review_lookup_callback = nil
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
                                    self._list_selected[it.word] = true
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
                    return ButtonDialog.onCloseWidget(closing)
                end,
            }
            local layout = package.loaded.kindle_action_layout
            if layout then
                layout.attach(dialog, self.title_bar.left_button.dimen, {
                    prefer_down = true, parents = { self.title_bar.dimen },
                    frames = { self[1][1].dimen },
                })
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
