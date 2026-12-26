local logger = require("logger")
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
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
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
local Utf8Proc = require("ffi/utf8proc")
local GestureRange = require("ui/gesturerange")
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

logger.info("Applying vocab anki patch")

local db_location = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
local modules = DataStorage:getDataDir() .. "/patches/kindlehf/vocabulary/"
local SQLite = dofile(modules .. "sqlite.lua")
local Queries = dofile(modules .. "queries.lua")
local Writes = dofile(modules .. "writes.lua")
local Review = dofile(modules .. "review.lua")
local Viewer = dofile(modules .. "viewer.lua")
local WordsRow = dofile(modules .. "words-row.lua")
local function openVocabulary(...)
    return SQ3.open(...)
end
local function completeCards(conn)
    return package.loaded.vocab_notes.completeCardCondition(conn)
end

local vocabulary = Queries.new(SQLite, openVocabulary, db_location, Utf8Proc.lowercase, os.time, completeCards)
local writes = Writes.new(SQLite, openVocabulary, db_location, os.time, completeCards)
local getWords = vocabulary.getWords
local getDueCardIds = vocabulary.getDueCardIds
local getReviewCard = vocabulary.getReviewCard
local summary = vocabulary.summary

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

local function writeVocabulary(message, write, ...)
    local result, problem, cleanup_problem = write(...)
    if cleanup_problem then logger.warn("Vocab Anki: database write cleanup failed", cleanup_problem) end
    if problem then
        logger.warn("Vocab Anki: database write failed", problem)
        UIManager:show(Notification:new{ text = message })
    end
    return result
end

local touchTarget = Layout.target

local function deleteCards(ids)
    return writeVocabulary(_("Unable to delete vocabulary."), writes.deleteCards, ids)
end

local function resetProgress()
    return writeVocabulary(_("Unable to reset review progress."), writes.resetProgress)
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

local function reviewSourceAction(self, item)
    if not passagePage(item, self.ui) then return end
    local button
    local function hideUnavailableAction()
        if not button.enabled then return end
        button:disable()
        button:hide()
        UIManager:setDirty(self, "ui", button.dimen)
    end
    button = Viewer.quoteArrow(_("View in book"), function()
        if self._review.item == item and not viewInBook(item, self.ui, self, hideUnavailableAction) then
            hideUnavailableAction()
            passageUnavailable()
        end
    end)
    return button
end

local function renderReviewContent(self, item, quote_line)
    local quote = citation(item)
    local revealed = self._review.revealed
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
        local link = Viewer.linkedQuote(quote_panel, source_button)
        table.insert(stack, link)
        self.review_quote_widget = quote_panel
        available = available - link:getSize().h
    end

    self.review_answer_widget = nil
    if revealed then
        local show_word = word.line_with_ellipsis ~= nil
        local source = Viewer.definitionSource(item)
        local answer = Viewer.definitionText(item, show_word, show_word, source)
        self.review_answer_widget = ScrollTextWidget:new{
            text = answer, face = card_note_face, width = width, height = available - padding,
            auto_para_direction = true, dialog = self,
        }
        table.insert(stack, VerticalSpan:new{ width = padding })
        Viewer.attachDefinitionSource(self.review_answer_widget, source)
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
    viewer = Viewer.Card:new{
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

local function reviewInterval(DB, item, remembered)
    local trial = { review_count = item.review_count, streak_count = item.streak_count }
    DB:gotOrForgot(trial, remembered)
    return formatTimeUntil(trial.due_time)
end

userpatch.registerPatchPluginFunc("vocabbuilder", function(plugin)
    if plugin.prepareVocabularyWidget then return end

    local function patchVocabWidget(vbw, DB)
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
        vbw._review = Review.new()

        -- List view state
        vbw._view_mode = "list"
        vbw._list_page = 1
        vbw._list_items = nil
        vbw._list_selected = {}
        vbw._list_items_per_page = nil
        vbw._list_pages = 1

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
            elseif self._review.status == "error" then
                self:_showReviewStatus(_("Couldn’t load your cards"), nil, { _("Retry"), function() self:_startReview() end })
            elseif self._review.status == "done" or self._review.status == "empty" then
                self:_showReviewComplete()
            else
                self:_renderCurrentCard()
            end
        end

        function vbw:_startReview()
            local err = self._review:start(os.time(), getDueCardIds)
            self._view_mode = "card"
            if err then logger.warn("Vocab Review: unable to load queue", err) end
            self:_populateItems()
        end

        function vbw:_backToWords()
            self._view_mode = "list"
            self._list_items = nil
            self._review:clear()
            self.review_quote_widget = nil
            self.review_answer_widget = nil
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
            local item, err = self._review:current(getReviewCard)
            if item == nil then
                logger.warn("Vocab Review: unable to read the current card", err)
                self:_showReviewStatus(_("Couldn’t load your cards"), nil, {
                    _("Retry"), function() self:_renderCurrentCard() end, true,
                })
                return
            end
            if not item then
                self:_showReviewComplete()
                return
            end
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}
            self:_showOverlayFooter(false)
            self.title_bar:setLeftIcon(BD.mirroredUILayout() and "chevron.right" or "chevron.left")
            self.title_bar:setTitle(T(_("Review · %1 of %2"), self._review.index, #self._review.queue), true)

            local actions
            if not self._review.revealed then
                actions = {{ _("Show answer"), function()
                    local quote = self.review_quote_widget
                    local excerpt = quote and quote[1].text_widget
                    if not self._review:reveal(item) then return end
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
            local saved = self._review:grade(item, is_got, function(card, remembered)
                return writeVocabulary(_("Unable to save review progress."), writes.saveReview, DB, card, remembered)
            end)
            if saved == nil then return end
            self:_renderCurrentCard()
            if not saved and self._review.item and self._review.item.id == item.id then
                UIManager:show(Notification:new{ text = _("This card changed. Show the answer again.") })
            end
        end

        function vbw:_showReviewComplete()
            local counts, err = summary()
            if not counts then
                logger.warn("Vocab Review: unable to read schedule", err)
                self:_showReviewStatus(_("Couldn’t load the schedule"), nil, { _("Retry"), function() self:_showReviewComplete() end, true })
                return
            end
            local parts = {}
            if self._review.status == "done" then
                table.insert(parts, T(_("Reviewed: %1 · Remembered: %2"), self._review.stats.total, self._review.stats.correct))
            end
            if counts.due > 0 then
                table.insert(parts, T(_.ngettext("%1 card due", "%1 cards due", counts.due), counts.due))
            elseif counts.next_due then
                table.insert(parts, T(_("Next review in %1"), formatTimeUntil(counts.next_due)))
            end
            self:_showReviewStatus(self._review.status == "done" and _("Review complete") or _("No cards due"),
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
                local target_px = touchTarget()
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
            return WordsRow.new{
                width = content_w, height = self._list_row_height, check_width = touchTarget(),
                word = item.word, book_title = item.book_title, excerpt = item.excerpt,
                due = item.due_time and item.due_time <= os.time(),
                selected = self._list_selected[item.id] == true,
                open = function() openCardById(item.id, self, self.ui, self) end,
                toggle = function() self:_toggleListSelection(item) end,
            }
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
                    self._review:clear()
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
            elseif self._review.item and self._review.item.id == id then
                self._review:invalidate()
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
            self._review:clear()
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

    function plugin:prepareVocabularyWidget(widget, DB)
        if widget._anki_patched then return end
        local original = {}
        for key, value in pairs(widget) do original[key] = value end
        local ok, err = pcall(patchVocabWidget, widget, DB)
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

    logger.info("Vocab anki patch applied successfully")
end)

package.loaded.vocab_card = openCard
package.loaded.vocab_compare = openCard
logger.info("Vocab anki patch loaded")
