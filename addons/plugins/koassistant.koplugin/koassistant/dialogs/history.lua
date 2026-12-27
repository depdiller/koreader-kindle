local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local ChatActions = require("koassistant_ui.chat_actions")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

return function(options, history, temp_config, highlightedText, book_metadata, document_path, writer, book_context, getSavedPath, chat_history_manager)
    options.save_callback = function(owner, on_saved)
        local suggested_title = history:getSuggestedTitle()
        local owner_features = owner.configuration and owner.configuration.features

        local function save(viewer, chat_title)
            local viewer_features = viewer.configuration and viewer.configuration.features
            local success, saved = pcall(writer, getSavedPath(), viewer.configuration, suggested_title, chat_title)
            if success and saved then
                if viewer_features then viewer_features.expanded_from_skip = nil end
                viewer:markChatSaved(viewer_features and viewer_features.storage_key ~= "__SKIP__" and (
                    viewer_features.auto_save_all_chats or viewer_features.auto_save_chats ~= false
                ))
                if on_saved then
                    on_saved(viewer)
                elseif chat_title then
                    UIManager:show(InfoMessage:new{
                        text = _("Chat saved successfully"),
                        timeout = 2,
                    })
                end
            else
                UIManager:show(InfoMessage:new{
                    text = _("Failed to save chat"),
                    timeout = 2,
                })
            end
        end

        if history.chat_id or (owner_features and owner_features.expanded_from_skip) then
            save(owner)
        elseif document_path or (owner_features and (
                owner_features.is_general_context or owner_features.is_multi_book_context)) then
            ActionMenu.showTextPrompt(owner, {
                title = _("Save Chat"),
                text = suggested_title,
                cancel_text = _("Close"),
                confirm_text = _("Save"),
                confirm = save,
            })
        else
            UIManager:show(InfoMessage:new{
                text = _("Cannot save: no document context"),
                timeout = 2,
            })
        end
    end
    options.export_callback = function()
        -- Copy chat using user's export settings
        local Device = require("device")
        local Notification = require("ui/widget/notification")
        local features = temp_config and temp_config.features or {}
        local content = features.copy_content or "full"
        local style = features.export_style or "markdown"

        -- Helper to perform the copy
        local function doCopy(selected_content)
            local Export = require("koassistant_export")
            -- Extract books_info for multi-book context
            local books_info = features.is_multi_book_context and features.books_info or nil
            local data = Export.fromHistory(history, highlightedText, book_metadata, books_info)
            local text = Export.format(data, selected_content, style)

            if text then
                Device.input.setClipboardText(text)
                UIManager:show(Notification:new{
                    text = _("Copied"),
                    timeout = 2,
                })
            end
        end

        if content == "ask" then
            -- Show content picker dialog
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
                            doCopy(opt.value)
                        end,
                    },
                })
            end
            table.insert(buttons, {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(content_dialog)
                    end,
                },
            })

            content_dialog = ButtonDialog:new{
                title = _("Copy Content"),
                buttons = buttons,
            }
            UIManager:show(content_dialog)
        else
            doCopy(content)
        end
    end
    options.tag_callback = function(owner)
        local function showTags(viewer)
            ChatActions.showTags(viewer, getSavedPath(), history.chat_id, chat_history_manager)
        end
        if history.chat_id then showTags(owner) else owner.save_callback(owner, showTags) end
    end
    options.get_pin_state = function() return ChatActions.getPinState(book_context, history) end
    options.get_star_state = function()
        return ChatActions.getStarState(getSavedPath(), history.chat_id, chat_history_manager)
    end
    options.pin_callback = function(owner)
        ChatActions.togglePin(owner, book_context, history, book_metadata)
    end
    options.star_callback = function(owner)
        local function toggleStar()
            ChatActions.toggleStar(getSavedPath(), history.chat_id, chat_history_manager)
        end
        if history.chat_id then toggleStar() else owner.save_callback(owner, toggleStar) end
    end
end
