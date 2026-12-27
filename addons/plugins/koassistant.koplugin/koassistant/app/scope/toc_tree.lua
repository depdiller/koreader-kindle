local Chapters = require("koassistant.app.scope.chapters")

local function markCurrent(full_toc, collapsed_toc, target_ft_idx)
  -- Bold highlighting: target the current reading position
  if target_ft_idx then
    local target = full_toc[target_ft_idx]
    for i, v in ipairs(collapsed_toc) do
      if v.start_page == target.start_page and v.depth == target.depth then
        collapsed_toc.current = i
        break
      end
    end
  end
end

local function collapse(full_toc, collapsed_toc, expanded_nodes, expand_button, index)
  if not expanded_nodes[index] then return end
  expanded_nodes[index] = nil
  local cur_node = full_toc[index]
  local cur_depth = cur_node.depth
  local i = 1
  local is_child_node = false
  while i <= #collapsed_toc do
    local v = collapsed_toc[i]
    if is_child_node then
      if v.depth and v.depth <= cur_depth then
        is_child_node = false
        i = i + 1
      else
        if v.state then
          v.state:free()
          if v._is_parent then
            v.state = expand_button:new{}
          end
          if v.index and expanded_nodes[v.index] then
            expanded_nodes[v.index] = nil
          end
        end
        table.remove(collapsed_toc, i)
      end
    else
      if v.start_page == cur_node.start_page and v.depth == cur_depth
          and v.text == cur_node.text then
        is_child_node = true
      end
      i = i + 1
    end
  end
  cur_node.state:free()
  cur_node.state = expand_button:new{}
  return true
end

local function expand(full_toc, collapsed_toc, expanded_nodes, collapse_button, index)
  if expanded_nodes[index] then return end
  expanded_nodes[index] = true
  local cur_node = full_toc[index]
  local cur_depth = cur_node.depth
  local collapsed_index
  for i, v in ipairs(collapsed_toc) do
    if v.start_page == cur_node.start_page and v.depth == cur_depth
        and v.text == cur_node.text then
      collapsed_index = i
      break
    end
  end
  if not collapsed_index then return end
  for i = index + 1, #full_toc do
    local v = full_toc[i]
    if v.depth == cur_depth + 1 then
      collapsed_index = collapsed_index + 1
      table.insert(collapsed_toc, collapsed_index, v)
    elseif v.depth <= cur_depth then
      break
    end
  end
  if cur_node.state then cur_node.state:free() end
  cur_node.state = collapse_button:new{}
  return true
end

-- Menu rows and expansion state belong to this opening of the picker.
return function(toc_menu, full_toc, can_collapse, expand_button, collapse_button)
  if can_collapse then Chapters.markParents(full_toc) end
  -- State: expanded_nodes tracks which full_toc indices are expanded
  local expanded_nodes = {}

  -- Build initial collapsed view (only top-level entries if multi-depth)
  local collapse_depth = 2
  local collapsed_toc = {}
  if can_collapse then
    for _idx, v in ipairs(full_toc) do
      if v.depth < collapse_depth then
        table.insert(collapsed_toc, v)
      end
    end
  else
    for _idx, v in ipairs(full_toc) do
      table.insert(collapsed_toc, v)
    end
  end

  -- Assign expand/collapse state to parent nodes
  if can_collapse then
    for _idx, v in ipairs(full_toc) do
      if v._is_parent then
        v.state = expand_button:new{}
      end
    end
  end

  -- Find deepest is_current entry (reading position) for auto-expand
  local target_ft_idx
  if can_collapse then
    for i, v in ipairs(full_toc) do
      if v.is_current then
        target_ft_idx = i  -- keep overwriting → deepest wins
      end
    end
  end

  if target_ft_idx and full_toc[target_ft_idx].depth >= collapse_depth then
    for _, index in ipairs(Chapters.ancestors(full_toc, target_ft_idx)) do
      expand(full_toc, collapsed_toc, expanded_nodes, collapse_button, index)
    end
  end
  markCurrent(full_toc, collapsed_toc, target_ft_idx)

  expand_button.callback = function(index)
    if expand(full_toc, collapsed_toc, expanded_nodes, collapse_button, index) then
      toc_menu:switchItemTable(nil, collapsed_toc, -1)
    end
  end
  collapse_button.callback = function(index)
    if collapse(full_toc, collapsed_toc, expanded_nodes, expand_button, index) then
      toc_menu:switchItemTable(nil, collapsed_toc, -1)
    end
  end
  return collapsed_toc
end
