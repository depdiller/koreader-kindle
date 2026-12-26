local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("gettext")

local Layout = require("kindle_action_layout")
local Ownership = require("kindle_dialog_ownership")
local Windows = { track = Ownership.track, show = Ownership.show, confirm = Ownership.confirm }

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
    local source_entry = options.entry or options.source_entry
    if source_entry then
        entry = {}
        for key, value in pairs(source_entry) do entry[key] = value end
        entry.word = entry.word or word
        entry.note = text
    else
        local captured
        captured, entry = pcall(notes.capture, word, text, reader, selection)
        if not captured then
            logger.warn("Vocabulary selection could not capture its source:", entry)
            notify(_("Unable to read the definition source."))
            return
        end
    end
    entry.definition_kind = options.definition_kind or entry.definition_kind
    entry.definition_word = options.definition_word or entry.definition_word
    -- All pages of one comparison share one write. A failed close can be retried after commit.
    local committed, finishing = false, false
    local function finish(dialog)
        finishing = true
        if dialog then
            local closed, err = pcall(UIManager.close, UIManager, dialog)
            if not closed then
                finishing = false
                error(err, 0)
            end
        end
        if options.on_saved and (not options.current or options.current()) then options.on_saved() end
        if options.success_message ~= false then
            notify(options.success_message or _("Definition saved to Vocabulary."))
        end
    end

    local function save(expected, dialog)
        if finishing then return end
        if committed then return finish(dialog) end
        if dialog and not Ownership.isActive(dialog) then return end
        if options.current and not options.current() then return end
        local pending = entry
        if expected then
            pending = {}
            for key, value in pairs(entry) do pending[key] = value end
            pending.id, pending.word = expected.id, expected.word
        end
        local saved, result = notes.saveDefinition(pending, expected)
        if saved then
            committed = true
            finish(dialog)
        elseif result == "changed_card" or result == "missing_card" then
            if dialog then UIManager:close(dialog) end
            notify(_("This Vocabulary card changed. Reopen it before editing."))
        elseif result == "missing_source" then
            notify(_("Select text in a book to save its source."))
        else
            logger.warn("Vocabulary selection could not be saved:", result)
            notify(options.save_error or _("Unable to save the definition."))
        end
    end

    local compare = package.loaded.vocab_compare
    if options.expected then
        return save(options.expected)
    end
    if not entry.source then
        notify(_("Select text in a book to save its source."))
        return
    end
    local existing, err = notes.getCards(entry.word)
    if not existing then
        logger.warn("Vocabulary selection could not read saved cards:", err)
        notify(options.save_error or _("Unable to read Vocabulary."))
    elseif #existing == 0 then
        save()
    elseif not compare then
        notify(_("Vocabulary is unavailable."))
    else
        local shown = compare(entry.word, options.owner, reader, {
            entry = entry,
            save = save,
            preview = function(dialog)
                local viewer = TextViewer:new{
                    title = _("New definition"), text = text, justified = false,
                    text_type = "lookup",
                }
                Windows.attachTextMenu(viewer)
                Windows.show(dialog, viewer)
            end,
        })
        if not shown then notify(T(_("Unable to open the saved cards for %1."), entry.word)) end
    end
end

package.loaded.vocab_windows = Windows
package.loaded.vocab_selection = saveVocabularySelection
