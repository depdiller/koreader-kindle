return function(controls)
    local repaint, tapButton, select_word = controls.repaint, controls.tapButton, controls.select_word
    local checkNextTo, checkClear, checkTargets = controls.checkNextTo, controls.checkClear, controls.checkTargets
    local checkSubmenu = controls.checkSubmenu
    local highlight = controls.reader.highlight

    local called
    local action_count = 24
    local function key(i) return string.format("90_%03d_koassistant_ui_fixture", 100 + i) end
    for i = 1, action_count do
        local id = key(i)
        highlight._highlight_buttons[id] = function()
            return { id = id, text = "Test action " .. i, callback = function()
                called = id
                highlight:onClose()
            end }
        end
    end

    local panel = select_word()
    repaint("many-actions-panel")
    local selection = highlight.selected_text
    repaint("many-actions-ai", function() tapButton(panel:getButtonById("highlight_ai").dimen) end)
    local trigger = panel:getButtonById("highlight_ai").dimen
    local function page()
        local dialog = checkSubmenu(panel, selection, "Paginated AI")
        checkNextTo(dialog:getContentSize(), trigger, "AI page")
        checkTargets(dialog)
        local arrows = dialog.buttontable.buttons_layout[#dialog.buttons]
        assert(arrows[1].icon == "chevron.left" and arrows[2].icon == "chevron.right", "Long list did not paginate")
        return dialog, arrows[1], arrows[2]
    end
    local first, previous, following = page()
    local first_label = first.buttons[1][1].text
    assert(not previous.enabled and following.enabled, "First page has incorrect navigation")
    repaint("many-actions-next", function() tapButton(following.dimen) end)
    local second
    second, previous = page()
    assert(second.buttons[1][1].text ~= first_label and previous.enabled)
    repaint("many-actions-previous", function() tapButton(previous.dimen) end)
    first = page()
    assert(first.buttons[1][1].text == first_label, "Previous did not recover the first page")

    local seen = {}
    for _ = 1, action_count + 10 do
        local current, _, next_page = page()
        for i = 1, #current.buttons - 1 do
            local id = current.buttons[i][1].id
            if id then seen[id] = true end
        end
        if not next_page.enabled then
            local last = assert(current:getButtonById(key(action_count)), "Last action is missing")
            repaint("many-actions-final", function() tapButton(last.dimen) end)
            assert(called == key(action_count), "Selecting a paginated action ran the wrong callback")
            checkClear()
            break
        end
        repaint("many-actions-next", function() tapButton(next_page.dimen) end)
    end
    for i = 1, action_count do
        local id = key(i)
        assert(seen[id], "Skipped paginated action " .. id)
        highlight._highlight_buttons[id] = nil
    end
end
