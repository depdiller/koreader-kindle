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

function Scroll.fit(view, height, anchor)
    local widget = scroll(view)
    if not widget or widget.height == height then return end
    local keep = anchor or Scroll.position(view)
    local text = widget.htmlbox_widget or widget.text_widget
    text:unscheduleClearHighlightAndRedraw()
    widget:free(true)
    if view.scroll_text_w then
        -- Reuse the TranslationView scroll callback (selection + dock).
        view.textw.dimen = nil
        local callback = widget.scroll_callback
        widget.scroll_callback = nil
        widget.height = height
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
        view:_instantiateScrollWidget()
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

function Scroll.resize(view, height)
    local before = Scroll.anchor(view)
    Scroll.fit(view, height, before)
    if before then
        view._pin_reflow = { result = view.dict_index, before = before, after = Scroll.position(view) }
    end
end

return Scroll
