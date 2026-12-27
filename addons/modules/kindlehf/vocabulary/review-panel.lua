local UIManager = require("ui/uimanager")
local BD = require("ui/bidi")
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local CenterContainer = require("ui/widget/container/centercontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local TextBoxWidget = require("ui/widget/textboxwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Notification = require("ui/widget/notification")
local _ = require("gettext")
local T = require("ffi/util").template
local Layout = require("kindle_action_layout")
local Quote = require("kindle_quote_style")
local card_word_face = Font:getFace("tfont", 26)
local card_note_face = Font:getFace("cfont", 20)
local touchTarget = Layout.target

-- The session owns eligibility and grading. This panel owns the prompt and answer widgets.
return function(vbw, ports, reviewInterval)
    local function reviewSourceAction(self, item)
        if not ports.passagePage(item, self.ui) then return end
        local button
        local function hideUnavailableAction()
            if not button.enabled then return end
            button:disable()
            button:hide()
            UIManager:setDirty(self, "ui", button.dimen)
        end
        button = ports.Viewer.quoteArrow(_("View in book"), function()
            if self._review.item == item and not ports.viewInBook(item, self.ui, self, hideUnavailableAction) then
                hideUnavailableAction()
                ports.passageUnavailable()
            end
        end)
        return button
    end

    local function appendQuote(self, stack, item, quote, quote_line, available)
        local width, revealed = self.item_width, self._review.revealed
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
            local link = ports.Viewer.linkedQuote(quote_panel, source_button)
            table.insert(stack, link)
            self.review_quote_widget = quote_panel
            available = available - link:getSize().h
        end
        return source_button, available
    end

    local function appendAnswer(self, stack, item, word, available)
        local width, padding = self.item_width, Size.padding.default
        local show_word = word.line_with_ellipsis ~= nil
        local source = ports.Viewer.definitionSource(item)
        local answer = ports.Viewer.definitionText(item, show_word, show_word, source)
        self.review_answer_widget = ScrollTextWidget:new{
            text = answer, face = card_note_face, width = width, height = available - padding,
            auto_para_direction = true, dialog = self,
        }
        table.insert(stack, VerticalSpan:new{ width = padding })
        ports.Viewer.attachDefinitionSource(self.review_answer_widget, source)
        table.insert(stack, self.review_answer_widget)
    end

    local function renderReviewContent(self, item, quote_line)
        local quote = ports.citation(item)
        local revealed = self._review.revealed
        local padding = Size.padding.default
        local width = self.item_width
        local body_h = self._float_h - self._title_height - touchTarget() - ports.rule_height - 2 * padding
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
        source_button, available = appendQuote(self, stack, item, quote, quote_line, available)
        self.review_answer_widget = nil
        if revealed then appendAnswer(self, stack, item, word, available) end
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

    function vbw:_showReviewStatus(title, text, extra)
        self.title_bar:setLeftIcon(BD.mirroredUILayout() and "chevron.right" or "chevron.left")
        local commands = {{ _("Back to Words"), function() self:_backToWords() end }}
        if extra then table.insert(commands, extra) end
        self:_showState(title, text, commands)
    end

    function vbw:_reviewLoadFailed(stage)
        if stage == "queue" then
            self:_showReviewStatus(_("Couldn’t load your cards"), nil, {
                _("Retry"), function() self:_startReview() end,
            })
        elseif stage == "schedule" then
            self:_showReviewStatus(_("Couldn’t load the schedule"), nil, {
                _("Retry"), function() self:_showReviewComplete() end, true,
            })
        else
            self:_showReviewStatus(_("Couldn’t load your cards"), nil, {
                _("Retry"), function() self:_renderCurrentCard() end, true,
            })
        end
    end

    function vbw:_reviewChanged()
        UIManager:show(Notification:new{ text = _("This card changed. Show the answer again.") })
    end

    function vbw:_showReviewCard(item, quote_line)
        self:_clearContent()
        self:_showOverlayFooter(false)
        self.title_bar:setLeftIcon(BD.mirroredUILayout() and "chevron.right" or "chevron.left")
        self.title_bar:setTitle(T(_("Review · %1 of %2"), self._review.index, #self._review.queue), true)

        local actions
        if not self._review.revealed then
            actions = {{ _("Show answer"), function()
                local quote = self.review_quote_widget
                local excerpt = quote and quote[1].text_widget
                self:_revealAnswer(item, excerpt and excerpt.virtual_line_num)
            end, true }}
        else
            local again = reviewInterval(item, false)
            local remembered = reviewInterval(item, true)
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

    function vbw:_renderSchedule(counts)
        local parts = {}
        if self._review.status == "done" then
            table.insert(parts, T(_("Reviewed: %1 · Remembered: %2"), self._review.stats.total, self._review.stats.correct))
        end
        if counts.due > 0 then
            table.insert(parts, T(_.ngettext("%1 card due", "%1 cards due", counts.due), counts.due))
        elseif counts.next_due then
            table.insert(parts, T(_("Next review in %1"), ports.formatTimeUntil(counts.next_due)))
        end
        self:_showReviewStatus(self._review.status == "done" and _("Review complete") or _("No cards due"),
            table.concat(parts, "\n\n"))
    end
end
