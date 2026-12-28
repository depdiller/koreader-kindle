-- Keep article navigation in DictQuickLookup / TranslationView. Rebuild only
-- the scroll viewport when its dimensions change, never the outer dialog.
local Scroll = {}

local function scroll(view)
    return view.scroll_text_w or view.text_widget
end

function Scroll.position(view)
    local widget = scroll(view)
    if not widget then return end
    local html = widget.htmlbox_widget
    if html then
        local count = math.max(1, html.page_count)
        return { ratio = (html.page_number - 1 + 0.001) / count, page = html.page_number, pages = count }
    end
    local low = widget.text_widget:getVisibleHeightRatios()
    return { ratio = low }
end

function Scroll.seek(view, anchor)
    local widget = scroll(view)
    if not anchor or not widget then return end
    local html = widget.htmlbox_widget
    if html then
        if anchor.pages == html.page_count then
            widget:scrollToRatio((anchor.page - 0.5) / anchor.pages)
        else
            widget:scrollToRatio(anchor.ratio)
        end
    elseif anchor.ratio > 0 then
        local text = widget.text_widget
        local ratio = anchor.ratio + (text:getVisLineCount() / 2 + 0.001) / math.max(1, text:getAllLineCount())
        widget:scrollToRatio(math.min(1, ratio), false)
    end
end

-- Omit only KOReader's own repeated query when the headword is identical.
-- Never strip text from an entry or replace a custom addQueryWordToResult.
local function article(view)
    if not view._pin_session or not view.dict_frame or not view._pin_word_room
            or view.dict_index ~= 1 or view.word ~= view.displayword then return end
    local entry = view.results[1]
    if entry.no_result or not entry.definition or not view.definition then return end
    -- KOReader sets lookup_word_text after update starts. Measure the new
    -- headword in the compact caption's face, independent of the old entry.
    local text = require("ui/widget/textwidget"):new{
        text = view.displayword, face = require("ui/font"):getFace("cfont", 20),
        bold = true, padding = 0, max_width = math.max(1, view._pin_word_room),
    }
    local clipped = text:isTruncated()
    text:free()
    if clipped then return end
    local separator = view.is_html and "<br/>_______<br/>" or "\n_______\n"
    local T, _ = require("ffi/util").template, require("gettext")
    local query = T(_("(query : %1)"), view.word)
    if view.definition == entry.definition .. separator .. query then return entry.definition end
end

local function display(view, native, body, ...)
    if not body then return native(view, ...) end
    local original = view.definition
    view.definition = body
    local ok, result = pcall(native, view, ...)
    view.definition = original
    if not ok then error(result, 0) end
    return result
end

-- A result change can update an existing HTML or plain widget in place.
function Scroll.bind(view)
    local update = view.update
    function view:update(...)
        local body = article(self)
        local result = display(self, update, body, ...)
        self._pin_short_query = body ~= nil
        return result
    end
end

function Scroll.fit(view, height, anchor, width)
    local widget = scroll(view)
    if not widget then return end
    local body = article(view)
    local short = body ~= nil
    if widget.height == height and (not width or widget.width == width)
            and short == (view._pin_short_query or false) then return end
    view._pin_short_query = short
    local keep = anchor or Scroll.position(view)
    local text = widget.htmlbox_widget or widget.text_widget
    text:unscheduleClearHighlightAndRedraw()
    widget:free(true)
    if view.scroll_text_w then
        -- Reuse the TranslationView scroll callback (selection + dock).
        view.textw.dimen = nil
        local callback = widget.scroll_callback
        widget.scroll_callback = nil
        widget.height, widget.width = height, width or widget.width
        widget.highlight_text_selection = true
        local ok, err = pcall(function()
            widget:init()
            Scroll.seek(view, keep)
        end)
        widget.scroll_callback = callback
        if not ok then error(err, 0) end
        return
    else
        view.definition_height = height
        view.definition_widget.dimen = nil
        view.stw_widget, view.shw_widget = nil, nil
        display(view, view._instantiateScrollWidget, body)
        view.definition_widget[1] = view.text_widget
    end
    Scroll.seek(view, keep)
end

-- Keep an exact round trip across a temporary expansion even when MuPDF
-- lays the same paragraph out on a different HTML page.
function Scroll.anchor(view)
    local current = Scroll.position(view)
    local previous = view._pin_reflow
    if previous and current and previous.result == view.dict_index
            and previous.after.ratio == current.ratio then
        return previous.before
    end
    return current
end

function Scroll.resize(view, height, width)
    local before = Scroll.anchor(view)
    Scroll.fit(view, height, before, width)
    if before then
        view._pin_reflow = { result = view.dict_index, before = before, after = Scroll.position(view) }
    end
end

return Scroll
