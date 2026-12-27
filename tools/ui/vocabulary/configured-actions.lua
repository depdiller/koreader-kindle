local dbg = require("dbg")
local _ = require("gettext")
local Device = require("device")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")

local fixture, checkDictionaryEditing, checkLocalizedToolbar = ...
local baseline = fixture.baseline
local tap = fixture.controls.tap
local tapCenter = fixture.controls.tapCenter
local assertOnScreen = fixture.lookup.assertOnScreen
local selectDefinition = fixture.lookup.selectDefinition
local tapBox = fixture.lookup.tapBox
local waitForLookup = fixture.lookup.waitForLookup
local checkActionsMenu = fixture.toolbar.checkActionsMenu
local checkDictionaryToolbar = fixture.toolbar.checkDictionaryToolbar

return function(reader, output, finish, selection)
    local koassistant = assert(reader.koassistant)
    koassistant.settings:saveSetting("dictionary_popup_actions", {
        "dictionary", "wiki", "quick_define", "dictionary_deep",
    })
    reader.dictionary:onLookupWord("Choice", true)
    waitForLookup(reader, nil, function(popup)
        assert(#popup.results == 2, "Expected two definitions from the fixture dictionaries")
        local toolbar = popup.button_table
        local prev = assert(toolbar:getButtonById("prev_dict"))
        local next = assert(toolbar:getButtonById("next_dict"))
        assert(#toolbar.buttons == 1 and not prev.enabled and next.enabled)
        assert(prev.icon == "chevron.left" and next.icon == "chevron.right",
            "Dictionary does not use native navigation icons")
        UIManager:forceRePaint()
        tap(next.dimen.x + 1, next.dimen.y + math.floor(next.dimen.h / 2))
        assert(popup.dict_index == 2 and prev.enabled and not next.enabled)
        tap(prev.dimen.x + prev.dimen.w - 2, prev.dimen.y + math.floor(prev.dimen.h / 2))
        assert(popup.dict_index == 1)
        local more = assert(toolbar:getButtonById("koa_dictionary_more"))
        UIManager:forceRePaint()
        for _, button in ipairs({ prev, toolbar:getButtonById("vocabulary"), more, next }) do
            assertOnScreen(button.dimen)
        end
        Device.screen:shot(output .. "/dictionary-navigation.png")
        if not baseline then checkDictionaryEditing(popup, output) end
        tapCenter(popup.dict_title.left_button.dimen)
        local results = UIManager:getTopmostVisibleWidget()
        assert(results ~= popup and #results.buttons == 2)
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary-results.png")
        local row = results.buttontable.buttons_layout[2]
        assert(#row == 2 and row[1].text == popup.results[2].word and row[2].text == popup.results[2].dict)
        tapCenter(row[2].dimen)
        assert(popup.dict_index == 2 and not UIManager:isWidgetShown(results))
        popup:changeDictionary(1)
        UIManager:forceRePaint()

        assert(select(2, checkDictionaryToolbar(popup, output, "multiple")) == more)
        local left, right = prev.dimen.x, next.dimen.x + next.dimen.w
        assert(right - left == toolbar.width, "Navigation arrows no longer anchor the toolbar edges")
        local selection_menu = selectDefinition(popup)
        local inner = popup.stw_widget.text_widget
        assert(inner.highlight_rects, "Fixture has no dictionary selection to clear")
        popup:changeDictionary(2)
        assert(not UIManager:isWidgetShown(selection_menu) and not popup._definition_popup
            and not inner.highlight_rects and not inner.hold_start_pos,
            "The next definition retained the old result's selection")
        popup:changeDictionary(1)
        UIManager:forceRePaint()
        local updates = {}
        local original_log = dbg.v
        dbg.v = function(self, message, update, ...)
            if message == "triggering refresh" then
                updates[#updates + 1] = update
            end
            return original_log(self, message, update, ...)
        end
        local actions = { "dictionary", "wiki", "quick_define", "dictionary_deep" }
        local ok, err = pcall(function()
            local menu = checkActionsMenu(popup, more.dimen, actions)
            local area = menu.movable.dimen
            local metrics = assert(io.open(output .. "/dictionary-ai-layout.tsv", "w"))
            metrics:write("box\tx\ty\tw\th\n")
            for _, item in ipairs{
                { "dictionary", popup.dict_frame.dimen }, { "trigger", more.dimen }, { "menu", area },
            } do
                local r = item[2]
                metrics:write(string.format("%s\t%d\t%d\t%d\t%d\n", item[1], r.x, r.y, r.w, r.h))
            end
            metrics:close()
            Device.screen:shot(output .. "/dictionary-ai-actions.png")
            local updates_on_show = #updates
            tap(0, 0)
            UIManager:forceRePaint()
            assert(not UIManager:isWidgetShown(menu) and not popup.menu_opened[menu]
                and UIManager:isWidgetShown(popup), "Outside tap did not dismiss only the AI menu")
            local refresh = assert(io.open(output .. "/dictionary-ai-refresh.tsv", "w"))
            refresh:write("phase\tmode\tx\ty\tw\th\n")
            for i, update in ipairs(updates) do
                local r = update.region
                refresh:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n",
                    i <= updates_on_show and "open" or "dismiss", update.mode, r.x, r.y, r.w, r.h))
            end
            refresh:close()
            assert(updates_on_show > 0 and #updates > updates_on_show, "Missing menu refresh")
            menu = checkActionsMenu(popup, more.dimen, actions)
            UIManager:close(menu)
            assert(not popup.menu_opened[menu] and UIManager:isWidgetShown(popup),
                "Programmatic dismissal retained the AI menu in its dictionary")
            menu = checkActionsMenu(popup, more.dimen, actions)
            popup:changeDictionary(2)
            assert(not UIManager:isWidgetShown(menu) and not popup.menu_opened[menu]
                and UIManager:isWidgetShown(popup), "AI menu survived a dictionary result change")
            popup:changeDictionary(1)
            UIManager:forceRePaint()
        end)
        dbg.v = original_log
        assert(ok, err)

        -- Give the menu room below, then force it to use the space above.
        local old_offset = popup.movable:getMovedOffset()
        local box = popup.dict_frame.dimen
        popup.movable:setMovedOffset(Geom:new{ x = old_offset.x, y = old_offset.y - box.y })
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
        local menu_below = checkActionsMenu(popup, more.dimen, actions, "below")
        Device.screen:shot(output .. "/dictionary-ai-actions-below.png")
        UIManager:close(menu_below)

        local offset = popup.movable:getMovedOffset()
        popup.movable:setMovedOffset(Geom:new{
            x = offset.x, y = offset.y + Device.screen:getHeight() - box.y - box.h,
        })
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
        local menu = checkActionsMenu(popup, more.dimen, actions, "above")
        Device.screen:shot(output .. "/dictionary-ai-actions-above.png")
        local network = require("ui/network/manager")
        local run_online = network.runWhenOnline
        local attempts = 0
        network.runWhenOnline = function() attempts = attempts + 1 end
        ok, err = pcall(function()
            local action = menu:getButtonById("koa_dictionary_quick_define").dimen
            tap(action.x + math.floor(action.w / 2), action.y + math.floor(action.h / 2))
            assert(not UIManager:isWidgetShown(menu) and not popup.menu_opened[menu]
                and UIManager:isWidgetShown(popup))
        end)
        network.runWhenOnline = run_online
        assert(ok, err)
        assert(attempts == 1, "The AI action must invoke its original callback once")

        menu = checkActionsMenu(popup, more.dimen, actions, "above")
        UIManager:close(popup)
        assert(not UIManager:isWidgetShown(menu) and not popup.menu_opened[menu],
            "AI menu outlived its dictionary")

        for _, action in ipairs({ "dictionary", "wiki", "dictionary_deep" }) do
            koassistant.action_service:removeFromDictionaryPopup(action)
        end
        reader.dictionary:onLookupWord("Reader", true)
        waitForLookup(reader, popup, function(single)
            assert(#single.results == 1)
            assert(not single.button_table:getButtonById("koa_dictionary_dictionary"))
            UIManager:forceRePaint()
            assert(not single.button_table:getButtonById("koa_dictionary_more"))
            local direct = assert(single.button_table:getButtonById("koa_dictionary_quick_define"))
            assert(direct.text == _("Quick Define") and not direct.did_truncation_tweaks
                and not direct.label_widget:isTruncated() and direct.dimen.h >= require("kindle_action_layout").target())
            local vocab = assert(single.button_table:getButtonById("vocabulary"))
            assert(math.abs(vocab.dimen.w - direct.dimen.w) <= 1
                and direct.dimen.w - direct.label_widget:getSize().w >= 2 * Size.padding.large,
                "The configured direct action should share the toolbar with Vocabulary")
            local run = network.runWhenOnline
            local calls = 0
            network.runWhenOnline = function() calls = calls + 1 end
            tapBox(direct.dimen)
            network.runWhenOnline = run
            assert(calls == 1 and UIManager:getTopmostVisibleWidget() == single,
                "Single dictionary action did not run directly")
            Device.screen:shot(output .. "/dictionary-ai-actions-only.png")
            single:onClose()
            koassistant.settings:saveSetting("dictionary_popup_actions", { "dictionary" })
            reader.dictionary:onLookupWord("Choice", true)
            waitForLookup(reader, single, function(multiple)
                assert(#multiple.results == 2 and not multiple.button_table:getButtonById("koa_dictionary_more"))
                UIManager:forceRePaint()
                Device.screen:shot(output .. "/dictionary-navigation-direct-ai.png")
                local direct_ai = select(2, checkDictionaryToolbar(multiple, output, "multiple-direct"))
                local run_online = network.runWhenOnline
                local calls = 0
                network.runWhenOnline = function() calls = calls + 1 end
                local box = direct_ai.dimen
                tap(box.x + 1, box.y + math.floor(box.h / 2))
                network.runWhenOnline = run_online
                assert(calls == 1 and UIManager:getTopmostVisibleWidget() == multiple,
                    "Dict AI did not run directly from a navigable Dictionary")
                multiple:onClose()
                koassistant.settings:saveSetting("dictionary_popup_actions", {
                    "dictionary", "wiki", "quick_define", "dictionary_deep",
                })
                checkLocalizedToolbar(reader, output, finish, selection)
            end, finish)
        end, finish)
    end, finish)
end
