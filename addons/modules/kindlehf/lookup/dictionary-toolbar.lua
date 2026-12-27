-- Partition the native buttons without mutating their rows or callbacks.
local Toolbar = {}
local hidden = { highlight = true, wikipedia = true, search = true, close = true }

function Toolbar.group(buttons, result_count)
    local groups = { rows = {}, actions = {} }
    for _, row in ipairs(buttons) do
        local remaining = {}
        for _, button in ipairs(row) do
            local id = button.id
            if id == "prev_dict" or id == "next_dict" or id == "vocabulary" then
                groups[id] = button
            elseif button.compact_label then
                groups.actions[#groups.actions + 1] = button
            elseif not hidden[id] then
                remaining[#remaining + 1] = button
            end
        end
        if #remaining > 0 then groups.rows[#groups.rows + 1] = remaining end
    end
    groups.navigate = result_count > 1 and groups.prev_dict ~= nil and groups.next_dict ~= nil
    return groups
end

-- Reserve both arrows first. Vocabulary and then AI can move to separate rows.
-- A nil cell width leaves the remaining space to KOReader's ButtonTable.
function Toolbar.fit(width, target, separator, navigate, vocab, assistant, direct_pair)
    local plan = {}
    local arrows = navigate and 2 * (target + separator) or 0
    local action_width = assistant and assistant + separator or 0
    if vocab and arrows + vocab + action_width > width then
        plan.separate_vocab = true
        vocab = nil
    end
    if not assistant then return plan end
    if arrows + assistant > width then
        plan.separate_assistant = true
    elseif navigate then
        local available = width - arrows
        if vocab then
            available = available - separator
            local extra = math.floor((available - vocab - assistant) / 2)
            plan.vocab_width = vocab + extra
            available = available - plan.vocab_width
        end
        plan.assistant_width = available
    elseif direct_pair and vocab then
        -- Center both labels unless a localized label needs the extra space.
        local available = width - separator
        plan.vocab_width = math.max(vocab, math.min(math.floor(available / 2), available - assistant))
        plan.assistant_width = available - plan.vocab_width
    end
    return plan
end

return Toolbar
