-- full_toc owns the rows, collapsed_toc is an ordered view of the same entries.
-- Only changeState and refresh know about native buttons or the owning menu.
local Tree = {}

function Tree.initial(full_toc, can_collapse)
    if can_collapse then
        local depth = 0
        for i = #full_toc, 1, -1 do
            local v = full_toc[i]
            if v.depth < depth then
                v._is_parent = true
            end
            depth = v.depth
        end
    end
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
    return collapsed_toc
end

local function targetIndex(full_toc, can_collapse, current_chapter)
    -- Determine which entry to auto-expand and bold:
    -- If a specific chapter was previously selected, target that; otherwise reading position
    local target_ft_idx
    if can_collapse then
        if type(current_chapter) == "table" and current_chapter.start_page then
            -- Previously selected chapter — find it in full_toc
            for i, v in ipairs(full_toc) do
                if v.start_page == current_chapter.start_page
                        and v.depth == (current_chapter.depth or v.depth) then
                    target_ft_idx = i
                    break
                end
            end
        end
        if not target_ft_idx then
            -- Default: deepest is_current entry (reading position)
            for i, v in ipairs(full_toc) do
                if v.is_current then
                    target_ft_idx = i  -- keep overwriting → deepest wins
                end
            end
        end
    end
    return target_ft_idx
end

local function focus(full_toc, collapsed_toc, target_ft_idx)
    -- Bold highlighting: target the selected chapter, or deepest is_current (reading position)
    if target_ft_idx then
        local target = full_toc[target_ft_idx]
        for i, v in ipairs(collapsed_toc) do
            if not v._is_all_chapters and not v._is_all_reveal
                    and v.start_page == target.start_page and v.depth == target.depth then
                collapsed_toc.current = i
                break
            end
        end
    end
    if not collapsed_toc.current then
        -- Fallback: deepest is_current in collapsed view
        for i = #collapsed_toc, 1, -1 do
            local v = collapsed_toc[i]
            if not v._is_all_chapters and not v._is_all_reveal and v.is_current then
                collapsed_toc.current = i
                break
            end
        end
    end
end

function Tree.bind(full_toc, collapsed_toc, can_collapse, current_chapter, changeState, refresh)
    local expanded_nodes = {}
    -- Expand: insert immediate children into collapsed_toc
    local function expandTocNode(index, initial)
        if expanded_nodes[index] then return end
        expanded_nodes[index] = true
        local cur_node = full_toc[index]
        local cur_depth = cur_node.depth
        -- Find position in collapsed_toc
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
        changeState(cur_node, true)
        if not initial then refresh() end
    end

    -- Collapse: remove all descendants from collapsed_toc
    local function collapseTocNode(index)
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
                    -- Descendant: collapse and remove
                    if v.state then
                        changeState(v, false)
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
        changeState(cur_node, false)
        refresh()
    end

    local target_ft_idx = targetIndex(full_toc, can_collapse, current_chapter)
    -- Auto-expand ancestor chain so the target entry is visible
    if target_ft_idx and can_collapse and full_toc[target_ft_idx].depth >= 2 then
        -- Collect ancestors that need expanding (walk backward for each parent depth)
        local ancestors = {}
        local need_depth = full_toc[target_ft_idx].depth - 1
        for i = target_ft_idx - 1, 1, -1 do
            if full_toc[i].depth == need_depth then
                table.insert(ancestors, 1, i)  -- prepend to maintain order
                need_depth = need_depth - 1
                if need_depth < 1 then break end  -- depth 1 already visible
            end
        end
        -- Expand each ancestor: insert its immediate children into collapsed_toc
        for _idx, anc_idx in ipairs(ancestors) do
            expandTocNode(anc_idx, true)
        end
    end
    focus(full_toc, collapsed_toc, target_ft_idx)
    return function(index) expandTocNode(index) end, collapseTocNode
end

return Tree
