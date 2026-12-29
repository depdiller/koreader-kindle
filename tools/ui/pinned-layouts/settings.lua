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

    local function open()
        local settings = test.reader.menu
        settings:onShowMenu(3) -- setting tab in reader_menu_order.lua
        UI:forceRePaint()
        local menu = settings.menu_container[1]
        choose(menu, "Taps and gestures")
        choose(menu, "Button layouts")
        return menu
    end

    return function()
        local menu = open()
        test.shot("windows")
        choose(menu, "Pinned panel")
        assert(not button("apply").enabled and not button("dict").enabled)
        test.shot("disabled")
        tap(button("showPin"), "Enable pin")
        local y = button("dict").dimen.y
        tap(button("dict"), "Dictionary only")
        assert(not button("icon").enabled and button("dict").dimen.y == y, "Mode moved under the finger")
        test.shot("only")
        tap(button("showPin"), "Disable pin")
        tap(button("apply"), "Save panel")
        test.controls.reader()
        assert(not test.layouts.get().showPin and test.layouts.get().channels == "dict")
        assert(not test.layouts.custom("dict"), "Standalone settings rewrote Dictionary")
        choose(open(), "Dictionary")
        assert(not button("apply").enabled, "Clean draft is already actionable")
        test.shot("layout")
        tap(button("add"), "Add button")
        test.shot("add")
        tap(button("add_find"), "Search")
        tap(button("earlier"), "Move earlier")
        assert(not button("earlier").enabled and button("later").enabled)
        test.shot("moved")
        tap(button("move_m"), "Move to More")
        tap(button("done"), "Done")
        tap(button("more"), "More")
        tap(button("edit_find"), "Search in More")
        tap(button("remove"), "Remove button")
        assert(not button("apply").enabled and not test.top():getButtonById("more"))
        tap(button("pinned"), "Pinned panel")
        tap(button("showPin"), "Show pin button")
        assert(button("both").enabled and not test.top():getButtonById("clearTap"))
        tap(button("both"), "Dictionary + Translate")
        test.shot("settings")
        tap(button("done"), "Back to layout")

        tap(button("edit_vocab"), "Add to Vocabulary")
        test.shot("detail")
        assert(button("appearance").text == "Icon" and button("current_style").text == "Text")
        tap(button("appearance"), "Show as icon")
        assert(button("appearance").text == "Text" and button("current_style").text == "Icon")
        tap(button("done"), "Done")
        tap(button("preview"), "Preview")
        assert(button("sample_vocab").icon == "hl.vocab", "Preview lost Vocabulary icon")
        assert(button("switch").icon == "hl.translate", "Preview lost Translate switch")
        test.shot("preview")
        local tabs = button("draft").dimen:copy()
        tap(button("original"), "Original")
        local after = button("draft").dimen
        assert(after.x == tabs.x and after.y == tabs.y and after.w == tabs.w and after.h == tabs.h,
            "Preview tabs shifted during comparison")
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
