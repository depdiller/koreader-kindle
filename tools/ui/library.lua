local Device = require("device")
local DocumentRegistry = require("document/documentregistry")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local FileManager = require("apps/filemanager/filemanager")
local FileChooser = require("ui/widget/filechooser")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local util = require("util")

return function(reader, _, output, finish)
    local filename = assert(os.getenv("KINDLE_LOCKED_PDF"))
    local directory, basename = util.splitFilePathName(filename)
    local screen = Device.screen
    local function shot(name)
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. name .. ".png")
    end
    local target = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local function checkPasswordActions(dialog)
        local keyboard = dialog._input_widget:getKeyboardDimen()
        local keyboard_top = screen:getHeight() - keyboard.h
        for _, row in ipairs(dialog.button_table.buttons_layout) do
            for _, button in ipairs(row) do
                local area = button.dimen
                assert(area.y >= 0 and area.y + area.h <= keyboard_top,
                    "Password action crosses the keyboard: " .. button.text .. " " .. tostring(area))
                assert(area.w >= target and area.h >= target and not button.did_truncation_tweaks,
                    "Password action lacks a full touch target: " .. button.text .. " " .. tostring(area))
            end
        end
    end
    local function tap(button)
        local area = button.dimen
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap",
            pos = Geom:new{ x = area.x + math.floor(area.w / 2), y = area.y + area.h - 2 } }))
    end
    local function checkSimpleUI()
        local fm = assert(FileManager.instance)
        assert(fm._simpleui_plugin and fm._navbar_container and fm._navbar_topbar,
            "The library does not use Simple UI")
        return fm
    end
    local keyboard_shortcuts = FileChooser.is_enable_shortcut
    -- SDL advertises a physical keyboard; the touch profiles do not have one.
    FileChooser.is_enable_shortcut = false
    local ok, err = xpcall(function()
        reader:onClose()
        FileManager:showFiles(directory, filename)
        local fm = checkSimpleUI()
        assert(not fm.file_chooser.is_enable_shortcut)
        fm.menu:setUpdateItemTable()
        local sorter = require("ui/menusorter")
        local tabs = fm.menu.tab_item_table
        local settings = assert(sorter:findById(tabs, "filemanager_settings"))
        local item = assert(sorter:findById(settings.sub_item_table or settings, "kindle_library_layout"),
            "Library layout is absent from File browser settings")
        assert(item.text == "Library layout")
        local modes = item.sub_item_table
        assert(modes[1].text_func() == "Simple UI · Active now" and modes[1].checked_func())
        assert(modes[4].text == "List" and modes[5].text == "Grid")
        modes[5].callback()
        assert(modes[5].checked_func() and not modes[4].checked_func())
        modes[4].callback()
        assert(modes[4].checked_func() and not modes[5].checked_func())
        assert(checkSimpleUI() == fm)
        shot("simple-ui-active")
        local chooser_before_reinit = fm.file_chooser
        fm:reinit(directory, filename)
        assert(fm.file_chooser ~= chooser_before_reinit, "Reinit fixture did not build a new chooser")
        local library_uses_live_chooser = util.arrayReferences(fm[1], fm.file_chooser)
        local bottombar = require("sui_bottombar")
        local replaceBar = bottombar.replaceBar
        local replacements = 0
        bottombar.replaceBar = function(...)
            replacements = replacements + 1
            return replaceBar(...)
        end
        local closed, close_error = pcall(fm.onCloseAllMenus, fm)
        bottombar.replaceBar = replaceBar
        assert(closed, close_error)
        assert(replacements == 1, "Simple UI replaced its bar " .. replacements
            .. " times for one menu close after reinit")

        modes[2].callback()
        assert(modes[2].text_func() == "Project: Title · After restart")
        assert(modes[1].text_func() == "Simple UI · Active now" and modes[1].checked_func())
        assert(G_reader_settings:readSetting("plugins_disabled").simpleui)
        local restart_prompt = UIManager:getTopmostVisibleWidget()
        if restart_prompt ~= fm then
            assert(restart_prompt.ok_callback and restart_prompt.cancel_text == "Later")
            shot("simple-ui-pending")
            UIManager:close(restart_prompt)
        end
        modes[1].callback()
        assert(modes[2].text_func() == "Project: Title")
        assert(not G_reader_settings:readSetting("plugins_disabled").simpleui)
        assert(checkSimpleUI() == fm)

        local document = assert(DocumentRegistry:openDocument(filename))
        assert(document.is_locked and not document:getCoverPageImage())
        document:close()
        local provider = DocumentRegistry:getProvider(filename)
        local function open()
            local co = coroutine.create(function() ReaderUI:doShowReader(filename, provider) end)
            assert(coroutine.resume(co))
            assert(coroutine.status(co) == "suspended")
            local dialog = assert(ReaderUI.password_dialog)
            assert(dialog.title == "Unlock PDF" and dialog.description:match("…%.pdf$"))
            assert(#dialog.description < #basename and dialog:isKeyboardVisible())
            return dialog, co
        end
        local dialog, co = open()
        shot("pdf-password")
        checkPasswordActions(dialog)
        tap(assert(dialog.button_table:getButtonById("pdf_filename")))
        local name_view = UIManager:getTopmostVisibleWidget()
        assert(name_view.text == basename and not dialog:isKeyboardVisible())
        shot("pdf-full-name")
        UIManager:close(name_view)
        assert(dialog:isKeyboardVisible(), "File details hid the password keyboard")
        dialog:setInputText("wrong")
        UIManager:forceRePaint()
        tap(assert(dialog.button_table:getButtonById("unlock_pdf")))
        assert(ReaderUI.password_dialog == dialog and dialog:getInputText() == "" and dialog:isKeyboardVisible())
        assert(dialog.title:find("Incorrect password", 1, true))
        shot("pdf-error")
        checkPasswordActions(dialog)
        tap(assert(dialog.button_table:getButtonById("close")))
        assert(coroutine.status(co) == "dead" and not ReaderUI._coroutine)
        assert(not DocumentRegistry:getReferenceCount(filename))
        checkSimpleUI()
        shot("simple-ui-return")

        local previous, previous_coroutine = open()
        UIManager:forceRePaint()
        tap(assert(previous.button_table:getButtonById("pdf_filename")))
        local previous_name = UIManager:getTopmostVisibleWidget()
        dialog, co = open()
        assert(coroutine.status(previous_coroutine) == "dead" and not UIManager:isWidgetShown(previous)
            and not UIManager:isWidgetShown(previous_name) and DocumentRegistry:getReferenceCount(filename) == 1
            and ReaderUI._coroutine == co,
            "Opening the same locked PDF again left the previous request and its reference live"
                .. (library_uses_live_chooser and "" or "; Simple UI displays the old chooser after reinit"))
        previous.buttons[1][1].callback()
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
        UIManager:forceRePaint()
        tap(assert(dialog.button_table:getButtonById("unlock_pdf")))
        assert(ReaderUI.instance.document.file == filename and not ReaderUI._coroutine)
        shot("pdf-unlocked")
        assert(library_uses_live_chooser, "Simple UI displays the old chooser after reinit")
    end, debug.traceback)
    FileChooser.is_enable_shortcut = keyboard_shortcuts
    finish(ok, err)
end
