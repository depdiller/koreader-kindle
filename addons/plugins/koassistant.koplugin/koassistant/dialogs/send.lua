local ButtonDialog = require("ui/widget/buttondialog")
local Constants = require("koassistant_constants")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local transport = require("koassistant_gpt_query")

return function(history, temp_config, config, message_data, plugin, handleResponse)
    -- Wrap the API call so it can be deferred by the large extraction warning dialog
    local function sendQuery()
        local result = transport.query(history:getMessages(), temp_config, handleResponse, plugin and plugin.settings)

        -- If streaming is in progress, return nil (result comes via callback)
        if transport.isStreamingInProgress(result) then
            return nil
        end

        -- Non-streaming: handleResponse callback was already called by transport.query
        -- Return history and config for backward compatibility with callers that don't use callback
        return history, temp_config
    end

    -- Pre-send check chain: truncation warning → large extraction warning → sendQuery
    -- Each check is blocking — user must Continue or Cancel before proceeding.

    -- Compute extracted chars for large extraction check
    local extracted_chars = 0
    if message_data.book_text then extracted_chars = extracted_chars + #message_data.book_text end
    if message_data.full_document then extracted_chars = extracted_chars + #message_data.full_document end

    -- Step 2: Large extraction warning (existing check, now wrapped in function for chaining)
    local function checkLargeExtractionAndSend()
        if extracted_chars > Constants.LARGE_EXTRACTION_THRESHOLD
                and not (config.features and config.features.suppress_large_extraction_warning) then
            local chars_k = math.floor(extracted_chars / 1000)
            local tokens_low = math.floor(extracted_chars / 4000)
            local tokens_high = math.floor(extracted_chars / 2000)
            local warning_dialog
            warning_dialog = ButtonDialog:new{
                title = T(_("Large text extraction: ~%1K characters (~%2K-%3K tokens). Make sure your model's context window can accommodate this.\n\nYou can focus on a specific Section instead of the full document, or use KOReader's Hidden Flows to exclude irrelevant content."), chars_k, tokens_low, tokens_high),
                buttons = {
                    {{
                        text = _("Cancel"),
                        callback = function()
                            UIManager:close(warning_dialog)
                        end,
                    }},
                    {{
                        text = _("Continue"),
                        callback = function()
                            UIManager:close(warning_dialog)
                            sendQuery()
                        end,
                    }},
                    {{
                        text = _("Don't warn again"),
                        callback = function()
                            UIManager:close(warning_dialog)
                            -- Persist the preference
                            if plugin and plugin.settings then
                                local features_tbl = plugin.settings:readSetting("features") or {}
                                features_tbl.suppress_large_extraction_warning = true
                                plugin.settings:saveSetting("features", features_tbl)
                                plugin.settings:flush()
                            end
                            -- Also update current config so it takes effect immediately
                            if config.features then
                                config.features.suppress_large_extraction_warning = true
                            end
                            sendQuery()
                        end,
                    }},
                },
            }
            UIManager:show(warning_dialog)
            return nil  -- Early return; continuation via callback
        end

        return sendQuery()
    end

    -- Step 1: Truncation warning (fires before large extraction check)
    -- Book text and full document truncation are mutually exclusive in practice;
    -- incremental truncation is a separate case that could theoretically co-occur.
    local truncation_msg
    if not (config.features and config.features.suppress_truncation_warning) then
        if message_data.book_text_truncated or message_data.full_document_truncated then
            local cs = (message_data.book_text_truncated and message_data.book_text_coverage_start)
                    or (message_data.full_document_truncated and message_data.full_document_coverage_start) or 0
            local ce = (message_data.book_text_truncated and message_data.book_text_coverage_end)
                    or (message_data.full_document_truncated and message_data.full_document_coverage_end) or 0
            truncation_msg = T(_("Extracted text was truncated (covers %1%–%2% of the document)."), cs, ce)
        end
        if message_data.incremental_book_text_truncated then
            local cs = message_data.incremental_coverage_start or 0
            local ce = message_data.incremental_coverage_end or 0
            local inc_msg = T(_("New text since last update was truncated (covers %1%–%2% of the update range)."), cs, ce)
            truncation_msg = truncation_msg and (truncation_msg .. "\n" .. inc_msg) or inc_msg
        end
    end

    if truncation_msg then
        truncation_msg = truncation_msg .. "\n\n"
            .. _("You can increase the limit in Settings → Privacy & Data → Text Extraction, use Hidden Flows to exclude irrelevant content, or focus on a specific section.")
        local truncation_dialog
        truncation_dialog = ButtonDialog:new{
            title = truncation_msg,
            buttons = {
                {{
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(truncation_dialog)
                    end,
                }},
                {{
                    text = _("Continue Anyway"),
                    callback = function()
                        UIManager:close(truncation_dialog)
                        checkLargeExtractionAndSend()
                    end,
                }},
                {{
                    text = _("Don't warn again"),
                    callback = function()
                        UIManager:close(truncation_dialog)
                        -- Persist the preference
                        if plugin and plugin.settings then
                            local features_tbl = plugin.settings:readSetting("features") or {}
                            features_tbl.suppress_truncation_warning = true
                            plugin.settings:saveSetting("features", features_tbl)
                            plugin.settings:flush()
                        end
                        if config.features then
                            config.features.suppress_truncation_warning = true
                        end
                        checkLargeExtractionAndSend()
                    end,
                }},
            },
        }
        UIManager:show(truncation_dialog)
        return nil  -- Early return; continuation via callback
    end

    return checkLargeExtractionAndSend()
end
