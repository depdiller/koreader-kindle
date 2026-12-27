local Pages = {}

-- Return an absolute page index, so callers may still resolve XPointers.
local function lastVisible(document, total)
  for page = total, 1, -1 do
    if document:getPageFlow(page) == 0 then return page end
  end
  return total
end

function Pages.visibleToc(document, toc, total)
  if not document.hasHiddenFlows or not document:hasHiddenFlows() then return toc, total end
  local entries = {}
  for _, entry in ipairs(toc) do
    if entry.page and document:getPageFlow(entry.page) == 0 then
      table.insert(entries, entry)
    end
  end
  return entries, lastVisible(document, total)
end

function Pages.anchors(document, entry)
  local total = document.info.number_of_pages or 0
  if document.hasHiddenFlows and document:hasHiddenFlows() then
    total = lastVisible(document, total)
  end
  if not document.getPageXPointer then return end
  local start = document:getPageXPointer(entry.start_page)
  local finish
  if entry.end_page < total then
    finish = document:getPageXPointer(entry.end_page + 1)
  end
  return start, finish
end

return Pages
