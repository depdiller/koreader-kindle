local UI = require("ui/uimanager")

-- TouchMenu pages and ButtonDialog controls are driven through the same
-- gesture queue as the book. Never apply a draft behind the editor's back.
return function(test)
    local tap = test.controls.tap
    local function choose(menu, label)
        for index, item in ipairs(menu.item_table) do
            if item.text == label then
                menu:onGotoPage(math.ceil(index / menu.perpage))
                UI:forceRePaint()
                for _, row in ipairs(menu.item_group) do
                    if row.item == item then
                        tap(row, label)
                        return
                    end
                end
            end
        end
        error("Missing Settings item: " .. label)
    end

    local function button(id)
        local editor = test.top()
        assert(editor and editor.getButtonById, "Missing layout editor at " .. id)
        return assert(editor:getButtonById(id), "Missing editor button: " .. id)
    end

    return function()
        local settings = test.reader.menu
        settings:onShowMenu(3) -- setting tab in reader_menu_order.lua
        UI:forceRePaint()
        local menu = settings.menu_container[1]
        choose(menu, "Taps and gestures")
        choose(menu, "Button layouts")
        choose(menu, "Dictionary")
        assert(not button("apply").enabled, "Clean draft is already actionable")
        tap(button("pinned"), "Pinned panel")
        tap(button("showPin"), "Show pin button")
        assert(button("both").enabled and button("clearTap").enabled)
        test.shot("settings")
        tap(button("done"), "Done")

        tap(button("edit_vocab"), "Add to Vocabulary")
        tap(button("appearance"), "Show as icon")
        tap(button("done"), "Done")
        tap(button("preview"), "Preview")
        assert(button("sample_vocab").icon == "hl.vocab", "Preview lost Vocabulary icon")
        assert(button("switch").icon == "hl.translate", "Preview lost Translate switch")
        test.shot("preview")
        tap(button("original"), "Original")
        assert(button("sample_vocab").text == "Add to Vocabulary")
        assert(not test.top():getButtonById("switch") and not button("apply").enabled)
        tap(button("draft"), "Draft")
        assert(not test.layouts.get().showPin and not test.layouts.custom("dict"),
            "Preview wrote uncommitted changes")
        test.record("settings", "draft")

        tap(button("apply"), "Apply")
        test.controls.reader()
        local config = test.layouts.get()
        assert(config.showPin and config.clearTap and config.channels == "both")
        assert(test.layouts.custom("dict") and config.layouts.dict.icons[1] == "vocab")
        test.record("settings", "applied")
    end
end
