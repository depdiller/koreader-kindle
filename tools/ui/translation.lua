local Device = require("device")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")

local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/translation/"
local bindDock = dofile(directory .. "dock.lua")
local checkOriginal = dofile(directory .. "original.lua")
local checkSelection = dofile(directory .. "copy-selection.lua")
local checkBook = dofile(directory .. "book-actions.lua")

local function findButton(table, label)
    for _, row in ipairs(table.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == label then return button end
        end
    end
end

return function(reader, point, output, finish)
    local Quote = require("kindle_quote_style")
    local baseline = os.getenv("KINDLE_DESIGN_BASELINE") == "1"
    local screen = Device.screen
    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local highlight = reader.highlight
    local native_query = Trapper.dismissableRunInSubprocess
    local native_copy = Device.input.setClipboardText
    local rare_baseline = os.getenv("KINDLE_RARE_MENU_BASELINE") == "1"
    local original = string.rep("An original passage with words from the source language. ", 40) .. "End of original."
    local translation = string.rep("Fixture response means example. ", 35) .. "End of translation."
    local details = "Romanization\nRomanized fixture"
    local copied, standalone, interrupted, show_details, natural_short

    local function stage(name)
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. name .. ".png")
    end

    local function open(source)
        local menu
        if not standalone then
            highlight:onHold(nil, {pos = point})
            assert(highlight.selected_text and highlight.selected_text.text == source)
            highlight:onHoldRelease()
            menu = assert(highlight.highlight_dialog)
        end
        Trapper.dismissableRunInSubprocess = function()
            local result = { { {translation, source, nil, "Romanized fixture"} }, nil, "en" }
            if show_details then
                result[1][1][1] = "A short translated passage."
                result[6] = { { "noun", nil, { { "An alternate version" } } } }
                result[13] = { { "noun", { { "A definition" } } } }
            end
            if natural_short then
                result[1][1][4] = "Mōsugu ame ga yamu."
                result[3] = "ja"
            end
            return not interrupted, result
        end
        Translator:_showTranslation(source, true, "en", "en", not standalone)
        assert(not menu or not UIManager:isWidgetShown(menu), "Book menu remained open")
        UIManager:forceRePaint()
        return UIManager:getTopmostVisibleWidget()
    end

    local function checkCopy(action, value)
        copied = nil
        action.callback()
        assert(copied == value, "Wrong clipboard content for " .. (action.text or action.icon))
        local notification = UIManager:getTopmostVisibleWidget()
        assert(notification.text == "Copied to clipboard.")
        UIManager:close(notification)
    end

    local checkDock, openMenu, selectWord = bindDock(Quote, baseline, minimum, screen)
    local session = {
        reader = reader,
        output = output,
        baseline = baseline,
        minimum = minimum,
        rare_baseline = rare_baseline,
        original = original,
        translation = translation,
        details = details,
        highlight = highlight,
        open = open,
        stage = stage,
        checkDock = checkDock,
        findButton = findButton,
        openMenu = openMenu,
        checkCopy = checkCopy,
        selectWord = selectWord,
    }

    local ok, err = xpcall(function()
        Device.input.setClipboardText = function(text) copied = text end
        interrupted = true
        UIManager:close(open("Reader"))
        assert(not highlight.highlight_dialog and not highlight.selected_text and not highlight.hold_pos,
            "Interrupted translation retained the book selection")
        interrupted, standalone = false, true
        if not baseline then
            local refresh = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
            refresh.checkWindow(function() open(original) end, UIManager:getTopmostVisibleWidget(),
                output .. "/translation-overlay-refresh")
        end

        local viewer = checkOriginal(session)
        checkSelection(session, viewer)
        standalone = false
        checkBook(session)

        standalone = true
        show_details = true
        viewer = open("A short original passage.")
        local content = viewer.scroll_text_w.text_widget
        local first_heading = assert(content.text:find("Alternate translations:", 1, true))
        assert(content._ptf_char_is_bold[first_heading] and content._ptf_char_is_bold[1],
            "Supporting sections have no visible heading hierarchy")
        assert(content.text == viewer.text and not viewer.text:find(require("ui/widget/textboxwidget").PTF_HEADER, 1, true),
            "Visual formatting changed the plain translation")
        stage("translation-details")
        viewer:onClose()

        local long_translation = translation
        translation, show_details, natural_short = "The rain will stop soon.", false, true
        viewer = open("もうすぐ雨がやむ。")
        assert(viewer.frame.dimen.h < screen:getHeight() * 0.75,
            "A one-line translation fills almost the entire screen")
        local short_body = viewer.scroll_text_w.text_widget
        assert(short_body:getVisLineCount() == short_body:getAllLineCount(),
            "A compact translation must fit without extra blank lines or scrolling")
        assert(short_body.text:find("Mōsugu ame ga yamu.", 1, true))
        checkDock(viewer)
        stage("translation-short")
        assert(findButton(openMenu(viewer).buttontable, "Text settings…")).callback()
        local text_settings = UIManager:getTopmostVisibleWidget()
        assert(text_settings ~= viewer and findButton(text_settings.buttontable, "Justify"))
        stage("translation-text-settings")
        if baseline then
            text_settings:onClose()
            viewer:onClose()
        else
            local icon = viewer.titlebar.left_button.image.dimen
            assert(viewer.child == text_settings and text_settings:getContentSize().y == icon.y + icon.h,
                "Text settings should attach to the bottom of their icon")
            findButton(text_settings.buttontable, "Monospace font").callback()
            assert(viewer.monospace_font and not UIManager:isWidgetShown(text_settings))
            assert(findButton(openMenu(viewer).buttontable, "Text settings…")).callback()
            text_settings = assert(viewer.child)
            findButton(text_settings.buttontable, "Monospace font").callback()
            assert(not viewer.monospace_font)
            assert(findButton(openMenu(viewer).buttontable, "Text settings…")).callback()
            text_settings = assert(viewer.child)
            UIManager:close(viewer)
            assert(not UIManager:isWidgetShown(text_settings), "Text settings remain after closing Translate")
        end
        translation, natural_short = long_translation, false
        viewer = open(original)
        if not baseline then
            local source_height = viewer.original_preview.dimen.h
            viewer.text_font_size = 34
            viewer:reinit()
            UIManager:forceRePaint()
            checkDock(viewer)
            assert(viewer.original_preview.dimen.h == source_height
                and viewer.scroll_text_w.text_widget:getVisLineCount() >= 3,
                "Increasing the translation size made the source crowd out the answer")
            stage("translation-large-font")
        end
        viewer:showOriginal()
        local original_view = UIManager:getTopmostVisibleWidget()
        UIManager:close(viewer)
        assert(not UIManager:isWidgetShown(original_view), "Closing Translator left the original viewer on screen")
        viewer = open(original)
        local copy_menu = openMenu(viewer)
        UIManager:close(viewer)
        assert(not UIManager:isWidgetShown(copy_menu), "Closing Translator left its copy menu on screen")
        print("KINDLE_TRANSLATION_DOCK_OK")
    end, debug.traceback)
    Trapper.dismissableRunInSubprocess = native_query
    Device.input.setClipboardText = native_copy
    finish(ok, err)
end
