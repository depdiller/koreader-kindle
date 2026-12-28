-- A session re-reads on each move. Only identity and the incoming definition's
-- scroll position survive a page change. Editing and deletion always use the ID
-- of the card that opened the dialog.
return function(ports)
    local openById

    local function actions(item, owner, reader, words, navigation)
        local id = item.id
        local function edited(viewer)
            ports.refreshWords(words, id)
            if navigation then
                navigation.show(0)
            else
                if not owner then ports.close(viewer) end
                openById(id, owner, reader, words)
            end
        end

        local function editor(viewer)
            local running, committed = false, false
            local function submit(dialog)
                local text = ports.input(dialog)
                if text == "" then return end
                ports.edit(item, text, dialog, function()
                    committed = true
                    ports.closeEditor(dialog)
                    edited(viewer)
                end)
            end

            return function(dialog)
                if running or committed or not ports.active(dialog) then return end
                running = true
                local ok, err = pcall(submit, dialog)
                running = false
                if not ok then error(err, 0) end
            end
        end

        local function delete(viewer)
            if not ports.deleteCards({ id }) then return end
            ports.close(viewer)
            ports.refreshWords(words, id)
            ports.refreshOwner(owner)
            if navigation then navigation.show(0) end
        end

        return { editor = editor, delete = delete }
    end

    openById = function(id, owner, reader, words)
        local notes = ports.notes()
        if not notes or not ports.canOpen(owner) then return end
        local item, err = notes.getCardById(id)
        if item == false then
            ports.refreshOwner(owner)
            ports.refreshWords(words, id)
            return
        elseif not item then
            return ports.readFailed(err)
        end
        return ports.show(item, owner, reader, words, actions(item, owner, reader, words))
    end

    local function open(word, owner, reader, comparison)
        local notes = ports.notes()
        if not notes then return end
        local standalone
        local function showAt(previous_id, previous_index, step, position)
            if not ports.canOpen(owner) then return end
            local cards, err = notes.getCards(word)
            if not cards then return ports.readFailed(err) end
            if #cards == 0 then
                ports.refreshOwner(owner)
                return
            end
            local index = ports.position(cards, previous_id, previous_index, step)
            local item = cards[index]
            local id = item.id
            if not owner then ports.dismiss(standalone) end
            local viewer
            local navigation = {
                index = index, count = #cards, new_definition_position = position,
                show = function(direction)
                    -- An old comparison can outlive the source article.
                    -- Step zero is the internal reload after an edit or deletion.
                    if direction ~= 0 and not ports.active(viewer) then return end
                    return showAt(id, index, direction, ports.scrollPosition(viewer))
                end,
            }
            viewer = ports.show(item, owner, reader, nil, actions(item, owner, reader, nil, navigation),
                navigation, comparison)
            if not owner then standalone = viewer end
            return true
        end

        return showAt(nil, 1, 0)
    end

    return { open = open, openById = openById }
end
