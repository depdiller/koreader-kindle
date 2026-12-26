local logger = require("logger")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local TextViewer = require("ui/widget/textviewer")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local _ = require("gettext")
local T = require("ffi/util").template
local Windows = require("vocab_windows")
local Ownership = require("kindle_dialog_ownership")
local Layout = require("kindle_action_layout")
local touchTarget = Layout.target

-- One controller for single-card, paged and comparison dialogs.
return function(ports)
    local function editDefinition(owner, item, on_saved)
        local dialog
        dialog = InputDialog:new{
            title = _("Definition"), input = item.note or "", allow_newline = true,
            use_available_height = true, add_scroll_buttons = true,
            buttons = {{
                { id = "close", text = _("Cancel"), font_bold = false, height = touchTarget(),
                    callback = function() UIManager:close(dialog) end },
                { id = "save_definition", text = _("Save definition"), height = touchTarget(), is_enter_default = true,
                    callback = function()
                        local text = dialog:getInputText()
                        if text == "" then return end
                        package.loaded.vocab_selection(item.word, text, nil, nil, {
                            owner = dialog,
                            expected = item,
                            on_saved = function()
                                UIManager:close(dialog)
                                on_saved()
                            end,
                        })
                    end,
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

    local openCardById

    local function showCard(item, owner, reader, words, navigation, comparison)
        local id = item.id
        local function refreshWords()
            if words and UIManager:isWidgetShown(words) then words:vocabularyCardChanged(id) end
        end
        local viewer
        local function confirmDelete()
            Windows.confirm(viewer, ConfirmBox:new{
                text = _("Delete this Vocabulary card?"), ok_text = _("Delete"),
                keep_dialog_open = true,
                ok_callback = function()
                    if not ports.deleteCards({ id }) then return end
                    viewer:onClose()
                    refreshWords()
                    if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
                    if navigation then navigation.show(0) end
                end,
            })
        end

        local width = math.min(Screen:getWidth() - Screen:scaleBySize(44), Screen:scaleBySize(620))
        local anchor = owner
        if comparison and getmetatable(owner) == ButtonDialog then
            anchor = owner._kindle_dialog_owner
        end
        local vocab_frame = anchor and anchor._vocab_frame
        local parent_frame = vocab_frame or (anchor and (anchor.dict_frame or (comparison and anchor.frame)))
        local owner_frame = parent_frame and parent_frame.dimen
            or anchor and anchor.getContentSize and anchor:getContentSize()
        local frame_gap = Screen:scaleBySize(18)
        local gap = parent_frame and frame_gap or Size.padding.large
        local fixed_preview = not comparison and (words ~= nil or (owner and owner.dict_frame ~= nil))
        if not owner_frame or owner_frame.w <= 0 or owner_frame.h <= 0 then
            owner_frame = nil
        end
        if fixed_preview then
            -- Use the standard Dictionary margins for both saved-card entry points.
            local dictionary_width = Screen:getWidth() - Screen:scaleBySize(80)
            width = math.min(width, dictionary_width - 2 * (frame_gap + Size.border.window))
        elseif owner_frame then
            width = math.min(width, owner_frame.w - 2 * (gap + Size.border.window))
        end
        local margin = Screen:scaleBySize(24)
        local fixed_top = margin
        if owner_frame then
            fixed_top = vocab_frame and (owner_frame.y + gap)
                or math.max(0, math.min(owner_frame.y + margin, 2 * margin))
        end
        local max_frame_height = Screen:getHeight() - fixed_top - margin
        if fixed_preview then
            fixed_top = nil
            max_frame_height = math.min(Screen:getHeight() - 2 * margin, Screen:scaleBySize(420))
        elseif comparison then
            fixed_top = nil
            max_frame_height = Screen:getHeight() - 2 * margin
        end
        if vocab_frame and owner_frame and not fixed_preview then
            max_frame_height = math.min(max_frame_height, owner_frame.h - 2 * gap)
        end
        local probe = TitleBar:new{
            width = width, align = "left", with_bottom_line = true,
            left_icon = "appbar.menu", close_callback = function() end,
        }
        local title_height = probe:getHeight()
        probe:free()
        local actions = {
            {
                text = _("Edit definition"),
                font_bold = true, callback = function()
                    editDefinition(viewer, item, function()
                        refreshWords()
                        if navigation then
                            navigation.show(0)
                        else
                            if not owner then viewer:onClose() end
                            openCardById(id, owner, reader, words)
                        end
                    end)
                end,
            },
        }
        if comparison then
            actions = {
                { id = "add_new_card", text = _("Add new card"), font_bold = true,
                    callback = function() comparison.save(nil, viewer) end },
                { id = "replace_card", text = _("Replace this card"), font_bold = false,
                    callback = function() comparison.save(item, viewer) end },
            }
        end
        for _, action in ipairs(actions) do
            action.font_size = 18
            if action.font_bold == nil then action.font_bold = false end
        end
        local dock_width = width - 2 * TextViewer.button_padding
        local rows = Layout.toolbarRows(actions, dock_width)
        local schedule = item.due_time and (item.due_time <= os.time() and _("Due now")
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
        viewer = ports.Viewer.Card:new{
            item = item, text_type = "lookup", schedule = schedule,
            width = width, title_height = title_height, buttons_table = rows,
            quote = quote, book_label = table.concat(book, " · "),
            open_source = ports.passagePage(item, reader) and openPassage or nil,
            max_frame_height = max_frame_height, owner_frame = owner_frame,
            navigation = navigation, fixed_top = fixed_top, comparison = comparison,
            fixed_preview = fixed_preview, center_in_owner = comparison ~= nil or words ~= nil,
            comparison_margin = comparison and margin,
        }
        function viewer:onShowMenu()
            local actions = {}
            if not self.quote and self.open_source then
                table.insert(actions, { id = "view_in_book", text = _("View in book"), callback = self.open_source })
            end
            if comparison then
                table.insert(actions, { id = "open_new_definition", text = _("Open new definition"),
                    callback = function() comparison.preview(self) end })
            else
                table.insert(actions, { text = _("Delete"), callback = confirmDelete })
            end
            Windows.showTextMenu(self, actions)
        end
        Windows.show(owner, viewer, "_vocab_card")
        return viewer
    end

    openCardById = function(id, owner, reader, words)
        local notes = package.loaded.vocab_notes
        if not notes or (owner and (not UIManager:isWidgetShown(owner)
                or Ownership.isClosing(owner))) then return end
        local item, err = notes.getCardById(id)
        if item == false then
            if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
            if words and UIManager:isWidgetShown(words) then words:vocabularyCardChanged(id) end
            return
        elseif not item then
            return readFailed(err)
        end
        return showCard(item, owner, reader, words)
    end

    local function openCard(word, owner, reader, comparison)
        local notes = package.loaded.vocab_notes
        if not notes then return end

        local standalone
        local function showAt(previous_id, previous_index, step, new_definition_position)
            if owner and (not UIManager:isWidgetShown(owner) or Ownership.isClosing(owner)) then return end
            local cards, err = notes.getCards(word)
            if not cards then return readFailed(err) end
            if #cards == 0 then
                if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
                return
            end

            local index = ports.Presentation.position(cards, previous_id, previous_index, step)
            local item = cards[index]
            local id = item.id
            if not owner then Ownership.close(standalone) end
            local viewer
            viewer = showCard(item, owner, reader, nil, {
                index = index,
                count = #cards,
                new_definition_position = new_definition_position,
                show = function(direction)
                    local incoming = viewer.new_definition_scroll
                    return showAt(id, index, direction, incoming and incoming.comparison_position)
                end,
            }, comparison)
            if not owner then standalone = viewer end
            return true
        end

        return showAt(nil, 1, 0)
    end

    return { open = openCard, openById = openCardById }
end
