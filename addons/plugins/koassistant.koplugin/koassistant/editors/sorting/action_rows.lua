local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ActionService = require("action_service")

local ActionRows = {}

function ActionRows.build(actions, features, bold_id, options, toggle)
    local count = 0
    local items = {{
        text = options.hint,
        dim = true,
        callback = function() end,
    }}

    for _, item in ipairs(actions) do
        local action = item.action
        local enabled = item[options.flag]
        local position = item[options.position]
        if enabled then count = count + 1 end
        local prefix = enabled and string.format("✓ [%d] ", position) or "  "
        local suffix = ""
        if action.source == "ui" then
            suffix = " ★"
        elseif action.source == "config" then
            suffix = " ◆"
        end
        table.insert(items, {
            text = prefix .. ActionService.getActionDisplayText(action, features) .. suffix,
            action = action,
            [options.flag] = enabled,
            [options.position] = position,
            bold = enabled and action.id == bold_id,
            callback = function()
                toggle(action.id)
            end,
        })
    end
    return items, count
end

function ActionRows.position(actions, id, flag, position)
    local total, index = 0, nil
    for _, item in ipairs(actions) do
        if item[flag] then
            total = total + 1
            if item.action.id == id then index = item[position] end
        end
    end
    return index, total
end

-- Re-read the service after each move. The selected position and the number
-- of eligible actions may have changed since the last menu refresh.
function ActionRows.hold(manager, item, options)
    if not item or not item.action then return end
    if not item[options.flag] or options.fixed then
        UIManager:show(InfoMessage:new{
            text = string.format(options.description, item.action.text or item.action.id,
                item.action.source or "builtin"),
            timeout = 3,
        })
        return
    end

    local function reshow(id)
        options.refresh(id)
        local pos, count = ActionRows.position(options.list(), id, options.flag, options.position)
        if pos then
            manager:showOrderItemOptions(id, pos, count, options.move, reshow, function()
                options.refresh()
            end)
        end
    end
    reshow(item.action.id)
end

return ActionRows
