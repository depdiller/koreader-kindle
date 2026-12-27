local DocumentRegistry = require("document/documentregistry")
local FileManager = require("apps/filemanager/filemanager")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

local fixture = ...
local basename = fixture.basename
local checkHistory = fixture.checkHistory
local checkSimpleUI = fixture.checkSimpleUI
local filename = fixture.filename
local layoutMenu = fixture.layoutMenu
local screen = fixture.screen
local shot = fixture.shot

return function(fm, read_file, library_uses_live_chooser)
    local document = assert(DocumentRegistry:openDocument(filename))
    assert(document.is_locked and not document:getCoverPageImage())
    document:close()
    local provider = DocumentRegistry:getProvider(filename)
    local function open()
        local co = coroutine.create(function() ReaderUI:doShowReader(filename, provider) end)
        assert(coroutine.resume(co))
        assert(coroutine.status(co) == "suspended")
        local dialog = assert(ReaderUI.password_dialog)
        assert(dialog.title == "Unlock PDF" and dialog.description:match("%.pdf$"))
        assert(#dialog.description < #basename and dialog:isKeyboardVisible())
        return dialog, co
    end
    local dialog, co = open()
    shot("pdf-password")
    local target = require("kindle_action_layout").target()
    local keyboard = dialog._input_widget:getKeyboardDimen()
    local input = dialog._input_widget.dimen
    assert(input.h > 0 and input.y >= 0 and input.y + input.h <= screen:getHeight() - keyboard.h,
        "The PDF password input must remain visible above the keyboard")
    for _, row in ipairs(dialog.button_table.buttons_layout) do
        for _, button in ipairs(row) do
            assert(button.dimen.h >= target and button.dimen.y + button.dimen.h <= screen:getHeight() - keyboard.h,
                "The PDF password button must fit above the keyboard at the touch target size")
        end
    end
    dialog.button_table:getButtonById("full_name").callback()
    local name_view = UIManager:getTopmostVisibleWidget()
    assert(name_view.text == basename and not dialog:isKeyboardVisible())
    shot("pdf-full-name")
    UIManager:close(name_view)
    assert(dialog:isKeyboardVisible(), "File details hid the password keyboard")
    dialog:setInputText("wrong")
    dialog.button_table:getButtonById("unlock").callback()
    assert(ReaderUI.password_dialog == dialog and dialog:getInputText() == "" and dialog:isKeyboardVisible())
    assert(dialog.title:find("Incorrect password", 1, true))
    shot("pdf-error")
    dialog.button_table:getButtonById("close").callback()
    assert(coroutine.status(co) == "dead" and not ReaderUI._coroutine)
    assert(not DocumentRegistry:getReferenceCount(filename))
    checkSimpleUI()
    shot("simple-ui-return")

    local previous, previous_coroutine = open()
    previous.button_table:getButtonById("full_name").callback()
    local previous_name = UIManager:getTopmostVisibleWidget()
    dialog, co = open()
    assert(coroutine.status(previous_coroutine) == "dead" and not UIManager:isWidgetShown(previous)
        and not UIManager:isWidgetShown(previous_name) and DocumentRegistry:getReferenceCount(filename) == 1
        and ReaderUI._coroutine == co,
        "Opening the same locked PDF again left the previous request and its reference live"
            .. (library_uses_live_chooser and "" or "; Simple UI displays the old chooser after reinit"))
    previous.button_table:getButtonById("close").callback()
    assert(UIManager:isWidgetShown(dialog) and coroutine.status(co) == "suspended",
        "A stale Cancel closed the current password dialog")
    UIManager:close(dialog)
    assert(coroutine.status(co) == "dead" and not ReaderUI._coroutine
        and not DocumentRegistry:getReferenceCount(filename),
        "Closing the password dialog directly left its request or reference live")

    ReaderUI:doShowReader(filename)
    dialog = assert(ReaderUI.password_dialog)
    assert(not ReaderUI.instance and UIManager:isWidgetShown(dialog),
        "A direct desktop or Android open must wait for the password")
    dialog:setInputText("valid")
    dialog.button_table:getButtonById("unlock").callback()
    assert(ReaderUI.instance.document.file == filename and not ReaderUI._coroutine)
    shot("pdf-unlocked")
    ReaderUI.instance:onHome()
    fm = checkSimpleUI()
    assert(checkHistory(fm, read_file) == checkSimpleUI())
    assert(layoutMenu(FileManager.instance)[3].checked_func(), "History navigation lost the list preference")
    shot("library-return-from-history")
    assert(library_uses_live_chooser, "Simple UI displays the old chooser after reinit")
end
