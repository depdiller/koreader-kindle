local Commands = {}

function Commands.menu(context, ports, _)
    local actions = {}
    if ports.open_card then
        actions[#actions + 1] = { id = "view_card", text = _("View card"), callback = ports.open_card }
    end
    if ports.note then
        actions[#actions + 1] = {
            id = "book_note", text = _("Add note…"),
            callback = function() ports.note(context.translation) end,
        }
    end
    if ports.copy then
        actions[#actions + 1] = {
            layout_id = "original", text = _("Copy original"),
            callback = function() ports.copy(context.original) end,
        }
        actions[#actions + 1] = {
            layout_id = "both", text = _("Copy original and translation"),
            callback = function() ports.copy(context.original .. "\n\n" .. context.translation) end,
        }
        if context.details ~= "" then
            actions[#actions + 1] = {
                layout_id = "details", text = _("Copy all with details"),
                callback = function() ports.copy(context.original .. "\n\n" .. ports.full_text()) end,
            }
        end
    end
    actions[#actions + 1] = { text = _("Text settings…"), callback = ports.settings }
    return actions
end

function Commands.selection(context, selected, ports)
    local function lookup()
        ports.clear()
        local reader = ports.reader(context)
        if not reader then return end
        local source = ports.source(context, reader)
        local origin
        if context.word and source then
            origin = ports.capture(context.word, reader, source, ports.owner)
        end
        ports.lookup(reader, selected, origin)
    end

    local function save()
        local reader = ports.reader(context)
        ports.save(context.word, selected, reader, ports.source(context, reader), {
            owner = ports.owner,
            definition_kind = "translate",
            current = ports.current,
            on_saved = function()
                ports.saved()
                ports.clear()
            end,
        })
    end

    return {
        current = ports.current,
        word = context.word,
        lookup_selection = ports.lookup and lookup,
        book_note = ports.note and function() ports.note(selected) end,
        copy_selection = ports.copy and function()
            ports.clear()
            ports.copy(selected)
        end,
        save_definition = ports.save and save,
        cancel_selection = ports.clear,
    }
end

-- A non-touch reader needs a button to open a truncated original.
-- Keep it before the selection commands even when the clipboard is unavailable.
function Commands.dock(selected, ports, translate)
    local actions = {}
    if ports.open_original then
        actions[1] = {
            id = "read_full_original", text = translate("Read full original…"),
            callback = ports.open_original,
        }
    end
    if selected then
        local icons, labels = ports.selection()
        for _, icon in ipairs(icons) do actions[#actions + 1] = icon end
        for _, label in ipairs(labels) do actions[#actions + 1] = label end
    elseif ports.copy then
        actions[#actions + 1] = {
            id = "copy_translation", text = translate("Copy translation"), callback = ports.copy,
        }
    end
    if #actions == 0 then
        actions[1] = { text = translate("Close"), callback = ports.close }
    end
    return actions
end

return Commands
