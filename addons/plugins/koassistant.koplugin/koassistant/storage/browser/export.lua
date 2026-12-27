local ChatActions = require("koassistant_ui.chat_actions")
local Device = require("device")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local safeClose = require("koassistant.storage.browser.close")
local exportWindow = require("koassistant.storage.browser.export_window")

local Export = {}

function Export:showExportOptions(document_path, chat_id, chat_history_manager, config)
    safeClose(self.current_options_dialog)
    self.current_options_dialog = nil

    local self_ref = self

    local owner = self.current_menu
    local newStep, showStep = exportWindow(self, owner)

    local features = config and config.features or {}

    -- Get history-specific content setting, fall back to asking
    local content_setting = features.history_copy_content or "ask"
    if content_setting == "global" then
        content_setting = features.copy_content or "full"
    end

    -- Get style setting
    local style = features.export_style or "markdown"

    -- Get chat data for filename (book title, chat title, timestamp)
    local chat = chat_history_manager:getChatById(document_path, chat_id)
    local book_title = chat and chat.book_title or nil
    local chat_title = chat and chat.title or nil  -- User-editable title
    local chat_timestamp = chat and chat.timestamp or nil  -- Chat creation time

    -- Determine chat type for subfolder routing
    local chat_type = "book"
    if document_path == "__GENERAL_CHATS__" then
        chat_type = "general"
    elseif document_path == "__MULTI_BOOK_CHATS__" then
        chat_type = "multi_book"
    end

    -- Helper to perform the copy
    local function doCopy(selected_content)
        local text = chat_history_manager:exportChat(document_path, chat_id, selected_content, style)
        if text then
            Device.input.setClipboardText(text)
            UIManager:show(InfoMessage:new{
                text = _("Chat copied to clipboard"),
                timeout = 2,
            })
        end
    end

    local export_spec = { style = style, book_title = book_title, chat_title = chat_title, timestamp = chat_timestamp }
    local function doSave(selected_content, target_dir, skip_book_title)
        local text = chat_history_manager:exportChat(document_path, chat_id, selected_content, style)
        if not text then
            UIManager:show(InfoMessage:new{ text = _("Failed to generate export content"), timeout = 2 })
            return
        end
        ChatActions.saveExport(text, target_dir, export_spec, skip_book_title)
    end

    -- Show action selection dialog (Copy vs Save)
    local function showActionDialog(selected_content)
        local action_dialog
        local Export = require("koassistant_export")

        -- Get directory setting
        local dir_option = features.export_save_directory or "book_folder"

        local buttons = {
            {
                {
                    text = _("Copy to Clipboard"),
                    callback = function()
                        UIManager:close(action_dialog)
                        self_ref.current_options_dialog = nil
                        doCopy(selected_content)
                    end,
                },
            },
            {
                {
                    text = _("Save to File"),
                    callback = function()
                        UIManager:close(action_dialog)
                        self_ref.current_options_dialog = nil

                        if dir_option == "ask" then
                            ChatActions.chooseExportFolder(owner, function(path)
                                doSave(selected_content, path, false)
                            end)
                        else
                            -- Use configured directory
                            local target_dir, dir_err, skip_book_title = Export.getDirectory(features, document_path, chat_type)
                            if not target_dir then
                                UIManager:show(InfoMessage:new{
                                    text = T(_("Invalid export directory: %1"), dir_err or "Unknown error"),
                                    timeout = 3,
                                })
                                return
                            end
                            doSave(selected_content, target_dir, skip_book_title)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(action_dialog)
                        self_ref.current_options_dialog = nil
                    end,
                },
            },
        }

        action_dialog = newStep(_("Export Chat"), buttons)
        showStep(action_dialog, function() showActionDialog(selected_content) end)
    end

    local function showContentDialog()
        -- Show content picker dialog first
        local content_dialog
        local options = {
            { value = "full", label = _("Full (metadata + chat)") },
            { value = "qa", label = _("Question + Response") },
            { value = "response", label = _("Response only") },
            { value = "everything", label = _("Everything (debug)") },
        }

        local buttons = {}
        for _idx, opt in ipairs(options) do
            table.insert(buttons, {
                {
                    text = opt.label,
                    callback = function()
                        UIManager:close(content_dialog)
                        self_ref.current_options_dialog = nil
                        -- Show action dialog with selected content
                        showActionDialog(opt.value)
                    end,
                },
            })
        end
        table.insert(buttons, {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(content_dialog)
                    self_ref.current_options_dialog = nil
                end,
            },
        })

        content_dialog = newStep(_("Export Content"), buttons)
        showStep(content_dialog, showContentDialog)
    end

    if content_setting == "ask" then
        showContentDialog()
    else
        showActionDialog(content_setting)
    end
end

return Export
