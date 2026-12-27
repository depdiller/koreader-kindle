-- Build page ranges from the visible TOC. A chapter ends at the next
-- sibling or the end of its parent, never at the start of its first child.
local Chapters = {}

function Chapters.entries(effective_toc, total_pages)
  -- Build entries with end_page scoped to same-or-shallower next sibling
  local max_depth = 0
  local entries = {}
  for i, entry in ipairs(effective_toc) do
    if entry.page then
      local d = entry.depth or 1
      if d > max_depth then max_depth = d end
      local end_page = total_pages
      for j = i + 1, #effective_toc do
        local next_d = effective_toc[j].depth or 1
        if next_d <= d and effective_toc[j].page then
          end_page = effective_toc[j].page - 1
          break
        end
      end
      -- Find parent title for sub-chapters (used in section name suggestions)
      local parent_title
      if d > 1 then
        for j = #entries, 1, -1 do
          if entries[j].depth < d then
            parent_title = entries[j].title
            break
          end
        end
      end
      table.insert(entries, {
        title = entry.title or "",
        start_page = entry.page,
        end_page = end_page,
        depth = d,
        parent_title = parent_title,
      })
    end
  end
  return entries, max_depth
end

function Chapters.suggestName(entry)
  local default_name = entry.title or ""
  if entry.parent_title and entry.parent_title ~= "" then
    local parent = entry.parent_title
    if #parent > 15 then parent = parent:sub(1, 15) .. "…" end
    default_name = parent .. " > " .. default_name
  end
  return default_name
end

function Chapters.markParents(full_toc)
  local depth = 0
  for i = #full_toc, 1, -1 do
    local v = full_toc[i]
    if v.depth < depth then
      v._is_parent = true
    end
    depth = v.depth
  end
end

function Chapters.ancestors(full_toc, target_ft_idx)
  local ancestors = {}
  local need_depth = full_toc[target_ft_idx].depth - 1
  for i = target_ft_idx - 1, 1, -1 do
    if full_toc[i].depth == need_depth then
      table.insert(ancestors, 1, i)
      need_depth = need_depth - 1
      if need_depth < 1 then break end
    end
  end
  return ancestors
end

return Chapters
