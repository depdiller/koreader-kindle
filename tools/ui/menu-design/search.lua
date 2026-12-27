local UIManager = require("ui/uimanager")

local fixture = ...
local pickButton = fixture.pickButton
local rare_baseline = fixture.rare_baseline
local shot = fixture.shot
local tap = fixture.tap

local function captureSearchTerms(reader)
    local Cache = require("koassistant_action_cache")
    local Browser = require("koassistant_xray_browser")
    local path = reader.document.file
    local seed = ("Northern Harbour Observatory records "):rep(14)
    local west, east = seed .. "West", seed .. "East"
    local item = { name = "Harbour Observatory", aliases = { west, east, "Observatory" } }
    local browser = setmetatable({ metadata = { book_file = path }, ui = reader }, { __index = Browser })
    local saved = Cache.getUserAliases(path)
    local fixture = { [item.name] = { add = { west, east, "Observatory" } } }
    assert(Cache.setUserAliases(path, fixture))
    local function openTerms()
        browser:showItemDetail(item, "characters", item.name)
        UIManager:forceRePaint()
        pickButton({ buttontable = browser._detail_viewer.button_table }, "Edit Search Terms")
        return assert(browser._edit_dialog or browser._detail_viewer._assistant_submenu)
    end
    local function openConfirmation(dialog)
        UIManager:forceRePaint()
        tap(dialog.buttontable.buttons_layout[1][1])
        local confirmation = assert(dialog._assistant_submenu)
        assert(confirmation.text == west, "The complete term must be available before removal")
        return confirmation
    end
    local dialog = openTerms()
    shot("xray-search-terms")
    if not rare_baseline then
        local confirmation = openConfirmation(dialog)
        confirmation.scroll_text_w:scrollToBottom()
        shot("xray-search-term-confirm")
        pickButton({ buttontable = confirmation.button_table }, "Cancel")
        assert(item.aliases[1] == west, "Cancelling changed the terms")
        confirmation = openConfirmation(dialog)
        local viewer = browser._detail_viewer
        viewer:dismissContextMenus()
        assert(UIManager:isWidgetShown(viewer) and not UIManager:isWidgetShown(dialog)
            and not UIManager:isWidgetShown(confirmation), "Viewport change left an X-Ray action open")
        UIManager:close(viewer)

        local ownership = package.loaded.kindle_dialog_ownership
        package.loaded.kindle_dialog_ownership = nil
        local ok, err = xpcall(function()
            dialog = openTerms()
            confirmation = openConfirmation(dialog)
            UIManager:forceRePaint()
            pickButton({ buttontable = confirmation.button_table }, "Remove")
            assert(not UIManager:isWidgetShown(dialog) and not UIManager:isWidgetShown(confirmation),
                "Term confirmation remained open in standalone KOAssistant")
            assert(item.aliases[1] == east and item.aliases[2] == "Observatory")
            assert(Cache.getUserAliases(path)[item.name].add[1] == east)
            dialog = assert(browser._detail_viewer._assistant_submenu)
            UIManager:forceRePaint()
            tap(dialog.buttontable.buttons_layout[2][1])
            assert(#item.aliases == 1 and item.aliases[1] == east, "Short terms should remain directly actionable")
            dialog = assert(browser._detail_viewer._assistant_submenu)
            UIManager:close(browser._detail_viewer)
            assert(not UIManager:isWidgetShown(dialog), "Closing X-Ray left Search Terms open")
        end, debug.traceback)
        package.loaded.kindle_dialog_ownership = ownership
        assert(ok, err)
    else
        UIManager:close(dialog)
        UIManager:close(browser._detail_viewer)
    end
    assert(Cache.setUserAliases(path, saved))
end

return captureSearchTerms
