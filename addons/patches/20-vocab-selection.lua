local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")

local Layout = require("kindle_action_layout")
local Ownership = require("kindle_dialog_ownership")
local Windows = { track = Ownership.track, show = Ownership.show }

function Windows.showTextMenu(viewer, extra_actions, slot)
    if UIManager:getTopmostVisibleWidget() ~= viewer then return end
    TextViewer.onShowMenu(viewer)
    local menu = UIManager:getTopmostVisibleWidget()
    if getmetatable(menu) ~= ButtonDialog then return end
    -- The native first action replaces the menu with a font-size editor.
    local font_size = menu.buttons[1][1]
    local open_font_size = font_size.callback
    font_size.id = "font_size"
    font_size.callback = function()
        open_font_size()
        local editor = UIManager:getTopmostVisibleWidget()
        if getmetatable(editor) == require("ui/widget/spinwidget") then
            Windows.track(viewer, editor)
        end
    end
    local height = Layout.buttonHeight()
    for _, row in ipairs(menu.buttons) do
        local action = row[1]
        if slot and action.checked_func then
            local changeSetting = action.callback
            action.callback = function()
                UIManager:close(menu)
                changeSetting()
            end
        end
        action.font_size = 18
        action.font_bold = false
        action.height = height
    end
    for _, action in ipairs(extra_actions or {}) do
        table.insert(menu.buttons, {{
            id = action.id, text = action.text, align = "left",
            font_size = 18, font_bold = false, height = height,
            callback = function()
                UIManager:close(menu)
                action.callback()
            end,
        }})
    end
    menu.layout = nil -- Rebuild focus from the updated button table.
    menu:reinit()
    if viewer.titlebar.left_button then
        Layout.attachTitleMenu(menu, viewer.titlebar, viewer)
    end
    Windows.track(viewer, menu, slot)
end

function Windows.attachTextMenu(viewer, extra_action)
    function viewer:onShowMenu()
        Windows.showTextMenu(self, extra_action and { extra_action })
    end
end

local function button(text, callback)
    return {
        text = text,
        callback = callback,
        font_size = 18,
        font_bold = false,
        height = Layout.buttonHeight(),
    }
end

local function notify(text)
    UIManager:show(Notification:new{ text = text })
end

-- Selection and reader, when supplied, belong to the result's originating book.
local function saveVocabularySelection(word, text, reader, selection, options)
    local notes = package.loaded.vocab_notes
    if not word or not word:find("%S") or not text or not text:find("%S") then
        notify(_("Select a word and its definition first."))
        return
    end
    if not notes then
        notify(_("Vocabulary is unavailable."))
        return
    end
    options = type(options) == "table" and options or {}
    local entry
    if options.source_entry then
        entry = { word = word, note = text }
        for key, value in pairs(options.source_entry) do
            if key ~= "word" and key ~= "note" then entry[key] = value end
        end
    else
        local captured
        captured, entry = pcall(notes.capture, word, text, reader, selection)
        if not captured then
            logger.warn("Vocabulary selection could not capture its source:", entry)
            notify(_("Unable to read the definition source."))
            return
        end
    end

    local function sourceLabel(card)
        return card.book_title and card.book_title ~= "" and card.book_title or _("No book source")
    end

    local function preview(owner, title, card)
        local viewer = TextViewer:new{
            title = title,
            text = table.concat({ card.word, sourceLabel(card), card.note or "" }, "\n\n"),
            justified = false,
        }
        Windows.attachTextMenu(viewer)
        Windows.show(owner, viewer)
    end

    local compare
    local function save(expected, dialog)
        local saved, result = notes.saveDefinition(entry, expected)
        if saved then
            if dialog then UIManager:close(dialog) end
            if options.on_saved then options.on_saved() end
            notify(result == "unchanged" and _("Definition already in Vocabulary.")
                or _("Definition saved to Vocabulary."))
        elseif saved == false then
            if dialog then UIManager:close(dialog) end
            compare(result)
        elseif result == "missing_source" then
            notify(_("Select text in a book to save its source."))
        else
            logger.warn("Vocabulary selection could not be saved:", result)
            notify(_("Unable to save the definition."))
        end
    end

    function compare(current)
        local dialog
        local replace = entry.source and entry.source ~= current.source
            and _("Replace definition + source") or _("Replace definition")
        local screen = Device.screen
        dialog = ButtonDialog:new{
            title = _("Compare definitions"),
            use_info_style = false,
            width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.94),
            buttons = {
                {
                    button(_("Read current"), function() preview(dialog, _("Current definition"), current) end),
                    button(_("Read new"), function() preview(dialog, _("New definition"), entry) end),
                },
                {
                    button(_("Keep current"), function() UIManager:close(dialog) end),
                    button(replace, function() save(current, dialog) end),
                },
            },
        }

        local width = dialog:getAddedWidgetAvailableWidth()
        local content = VerticalGroup:new{ align = "left", not_focusable = true }
        local function addText(text, size, lines, bold, color)
            local face = Font:getFace("x_smallinfofont", size)
            table.insert(content, TextBoxWidget:new{
                text = text:gsub("[\r\n]+", " "), width = width, face = face,
                bold = bold, fgcolor = color, auto_para_direction = true,
                height = lines * math.floor(1.3 * face.size + 0.5),
                height_adjust = true, height_overflow_show_ellipsis = true,
            })
        end
        local function addDefinition(label, card, source)
            addText(label, 17, 1, true)
            addText(card.note and card.note ~= "" and card.note or _("No definition"), 22, 2)
            addText(source, 16, 1, false, Blitbuffer.COLOR_GRAY_3)
        end
        addDefinition(_("Current definition"), current, sourceLabel(current))
        table.insert(content, VerticalSpan:new{ width = Size.padding.default })
        table.insert(content, LineWidget:new{
            dimen = Geom:new{ w = width, h = Size.line.medium },
            background = Blitbuffer.COLOR_GRAY,
        })
        table.insert(content, VerticalSpan:new{ width = Size.padding.default })
        local new_source = not entry.source and current.source
            and _("The current book source will be kept.") or sourceLabel(entry)
        addDefinition(_("New definition"), entry, new_source)
        dialog:addWidget(content)
        Windows.show(options.owner, dialog)
    end

    save(options.expected)
end

package.loaded.vocab_windows = Windows
package.loaded.vocab_selection = saveVocabularySelection
