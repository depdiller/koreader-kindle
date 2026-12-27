local Text = require("koassistant.reading.context.text")

local Pages = {}

function Pages.pdf(document, first, last)
    local has_hidden = document.hasHiddenFlows and document:hasHiddenFlows()
    local pages = {}
    for page = first, last do
        if not has_hidden or document:getPageFlow(page) == 0 then
            pages[#pages + 1] = Text.page(document:getPageText(page))
        end
    end
    return table.concat(pages, "\n")
end

-- The two incremental modes intentionally include both endpoints. A full
-- document uses a page count instead, including its last page.
function Pages.recent(ui, max_pages)
    local current = ui.view and ui.view.state and ui.view.state.page or 1
    return Pages.pdf(ui.document, math.max(1, current - max_pages), current)
end

function Pages.interval(document, total_pages, from_progress, to_progress, max_pages)
    local from_page = math.max(1, math.floor(from_progress * total_pages))
    local to_page = math.min(total_pages, math.ceil(to_progress * total_pages))

    -- Limit the range to max_pages
    if to_page - from_page > max_pages then
        from_page = to_page - max_pages
    end
    return Pages.pdf(document, from_page, to_page)
end

function Pages.full(document, total_pages, max_pages)
    return Pages.pdf(document, math.max(1, total_pages - max_pages + 1), total_pages)
end

return Pages
