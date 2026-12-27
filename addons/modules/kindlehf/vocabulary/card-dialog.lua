local logger = require("logger")
local UIManager = require("ui/uimanager")
local TextViewer = require("ui/widget/textviewer")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local ConfirmBox = require("ui/widget/confirmbox")
local _ = require("gettext")
local T = require("ffi/util").template
local Windows = require("vocab_windows")
local Ownership = require("kindle_dialog_ownership")
local Layout = require("kindle_action_layout")
local touchTarget = Layout.target

local modules = require("datastorage"):getDataDir() .. "/patches/kindlehf/vocabulary/"
local measureFrame = dofile(modules .. "card-frame.lua")
local newSession = dofile(modules .. "card-session.lua")

local function editDefinition(owner, item, save)
    local dialog
    dialog = InputDialog:new{
        title = _("Definition"), input = item.note or "", allow_newline = true,
        use_available_height = true, add_scroll_buttons = true,
        buttons = {{
            { id = "close", text = _("Cancel"), font_bold = false, height = touchTarget(),
                callback = function() UIManager:close(dialog) end },
            { id = "save_definition", text = _("Save definition"), height = touchTarget(), is_enter_default = true,
                callback = function() save(dialog) end,
            },
        }},
    }
    Windows.show(owner, dialog)
    dialog:onShowKeyboard()
end

local function readFailed(err)
    logger.warn("Vocab: unable to read card", err)
    UIManager:show(Notification:new{ text = _("Unable to read Vocabulary.") })
end

local function confirmDelete(viewer, commands)
    Windows.confirm(viewer, ConfirmBox:new{
        text = _("Delete this Vocabulary card?"), ok_text = _("Delete"),
        keep_dialog_open = true,
        ok_callback = function() commands.delete(viewer) end,
    })
end

local function toolbar(item, comparison, commands, getViewer, width)
    local actions
    if comparison then
        actions = {
            { id = "add_new_card", text = _("Add new card"), font_bold = true,
                callback = function() comparison.save(nil, getViewer()) end },
            { id = "replace_card", text = _("Replace this card"), font_bold = false,
                callback = function() comparison.save(item, getViewer()) end },
        }
    else
        actions = {{
            text = _("Edit definition"), font_bold = true,
            callback = function()
                local viewer = getViewer()
                if not Ownership.isActive(viewer) then return end
                editDefinition(viewer, item, commands.editor(viewer))
            end,
        }}
    end
    for _, action in ipairs(actions) do action.font_size = 18 end
    return Layout.toolbarRows(actions, width - 2 * TextViewer.button_padding)
end

local function bindMenu(viewer, comparison, commands)
    function viewer:onShowMenu()
        local actions = {}
        if not self.quote and self.open_source then
            table.insert(actions, { id = "view_in_book", text = _("View in book"), callback = self.open_source })
        end
        if comparison then
            table.insert(actions, { id = "open_new_definition", text = _("Open new definition"),
                callback = function() comparison.preview(self) end })
        else
            table.insert(actions, { text = _("Delete"), callback = function() confirmDelete(self, commands) end })
        end
        Windows.showTextMenu(self, actions)
    end
end

return function(ports)
    local function showCard(item, owner, reader, words, commands, navigation, comparison)
        local frame = measureFrame(owner, words, comparison)
        local viewer
        frame.buttons_table = toolbar(item, comparison, commands, function() return viewer end, frame.width)
        local schedule = item.due_time and (item.due_time <= ports.now() and _("Due now")
            or T(_("Due in %1"), ports.formatTimeUntil(item.due_time))) or _("No review scheduled")
        local quote, book_title, source = ports.citation(item)
        local book = { book_title or "" }
        if source and source[6] and source[6] ~= "" then table.insert(book, source[6]) end
        if source and type(source[3]) == "number" then table.insert(book, T(_("Page %1"), source[3])) end
        local function hideUnavailableAction()
            viewer.open_source = nil
            local action = viewer.source_action
            if not action or not action.enabled then return end
            action:disable()
            action:hide()
            UIManager:setDirty(viewer, "ui", action.dimen)
        end
        local function openPassage()
            if not ports.viewInBook(item, reader, viewer, hideUnavailableAction) then
                hideUnavailableAction()
                ports.passageUnavailable()
            end
        end
        frame.item, frame.text_type, frame.schedule = item, "lookup", schedule
        frame.quote, frame.book_label = quote, table.concat(book, " · ")
        frame.open_source = ports.passagePage(item, reader) and openPassage or nil
        frame.navigation, frame.comparison = navigation, comparison
        viewer = ports.Viewer.Card:new(frame)
        bindMenu(viewer, comparison, commands)
        Windows.show(owner, viewer, "_vocab_card")
        return viewer
    end

    return newSession{
        show = showCard, readFailed = readFailed, deleteCards = ports.deleteCards,
        notes = ports.notes, edit = ports.edit, position = ports.Presentation.position,
        active = Ownership.isActive,
        input = function(dialog) return dialog:getInputText() end,
        canOpen = function(owner)
            return not owner or (UIManager:isWidgetShown(owner) and not Ownership.isClosing(owner))
        end,
        refreshOwner = function(owner)
            if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
        end,
        refreshWords = function(words, id)
            if words and UIManager:isWidgetShown(words) then words:vocabularyCardChanged(id) end
        end,
        close = function(viewer) viewer:onClose() end,
        dismiss = Ownership.close,
        closeEditor = function(dialog) UIManager:close(dialog) end,
        scrollPosition = function(viewer)
            local incoming = viewer.new_definition_scroll
            return incoming and incoming.comparison_position
        end,
    }
end
