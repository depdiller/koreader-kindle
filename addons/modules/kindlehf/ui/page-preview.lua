local Preview = {}

-- KOReader returns physical page numbers and uses 0 for no neighboring page.
function Preview.pageNumber(page, page_count)
    if type(page) == "number" and page >= 1 and page <= page_count and page % 1 == 0 then
        return page
    end
end

function Preview.neighbor(current, candidate, page_count)
    if candidate ~= current then
        return Preview.pageNumber(candidate, page_count)
    end
end

-- Pages outside a saved source still render, without that source's highlight.
function Preview.rangeOnPage(page, first, last, source_range)
    if page >= first and page <= last then
        return source_range
    end
end

return Preview
