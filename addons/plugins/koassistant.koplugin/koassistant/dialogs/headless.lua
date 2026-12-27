local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local logger = require("logger")

return function(handlePredefinedPrompt)
    --- Execute an action and return just the result text + metadata via callback.
    --- Thin wrapper around handlePredefinedPrompt for programmatic use (no viewer shown).
    --- @param action table Action definition from prompts/actions.lua
    --- @param highlighted_text string The text to act on
    --- @param ui table KOReader UI instance
    --- @param configuration table Plugin configuration
    --- @param plugin table Plugin instance
    --- @param book_metadata table Book title/author metadata
    --- @param on_result function Callback: on_result(result_text, metadata) or on_result(nil, error_string)
    --- @param capture_book_sources boolean|nil Whether the headless request acts on actual book text
    local function executeActionForResult(action, highlighted_text, ui, configuration, plugin, book_metadata, on_result, capture_book_sources)
        handlePredefinedPrompt(action, highlighted_text, ui, configuration, nil, plugin, nil, function(history, temp_config_or_error, partial, stopped)
            if history then
                local messages = history:getMessages()
                local last = messages[#messages]
                if last and last.content then
                    local model_info = last.model_info
                    on_result(last.content, {
                        model = model_info and model_info.model or "",
                        used_reasoning = last.reasoning ~= nil,
                        web_search_used = last.web_search_used or false,
                        sent_book_sources = capture_book_sources and history:getBookSources() or nil,
                    })
                else
                    on_result(nil, "No response received")
                end
            else
                on_result(nil, temp_config_or_error or "Unknown error", partial, stopped)
            end
        end, book_metadata)
    end

    --- Generate document summary cache, then call on_done(true) on success.
    --- Used by unified action popup when user selects "Generate summary" source.
    --- Chains handlePredefinedPrompt for summarize_full_document with a completion callback.
    --- For section scope: clones the action, scopes text extraction, saves to section cache.
    --- @param ui table: The UI instance
    --- @param configuration table: The configuration table
    --- @param plugin table: The plugin instance
    --- @param book_metadata table: Book metadata {title, author}
    --- @param on_done function(success): Called when summary generation completes
    --- @param section_scope table|nil: Section scope for section summary generation
    local function generateSummaryCache(ui, configuration, plugin, book_metadata, on_done, section_scope)
        local ok, Actions = pcall(require, "prompts.actions")
        local summary_action = ok and Actions and Actions.book and Actions.book.summarize_full_document

        if not summary_action then
            logger.warn("KOAssistant: summarize_full_document action not found for cache generation")
            UIManager:show(InfoMessage:new{
                text = _("Could not find summary action. Please try again."),
            })
            if on_done then on_done(false) end
            return
        end

        -- For section scope: clone and modify the action
        if section_scope then
            local section_action = {}
            for k, v in pairs(summary_action) do section_action[k] = v end
            section_action.cache_as_summary = false  -- Don't save to main summary cache
            section_action.update_prompt = nil
            section_action.use_reading_progress = false
            section_action.use_response_caching = false
            section_action._section_scope = section_scope  -- Scopes text extraction to section pages
            -- Inject section scope context into prompt
            if section_action.prompt then
                local scope_line = string.format(
                    'This is a section of "{title}"{author_clause}.\nSection: "%s" (%s)\nFocus your summary on this section only.\n\n',
                    section_scope.label, section_scope.page_summary)
                section_action.prompt = scope_line .. section_action.prompt
            end
            summary_action = section_action
        end

        -- Show progress notification
        local Notification = require("ui/widget/notification")
        UIManager:show(Notification:new{
            text = section_scope and _("Generating section summary...") or _("Generating document summary..."),
            timeout = 2,
        })

        -- Execute summarize action (saves to _summary_cache or section cache via _section_scope)
        handlePredefinedPrompt(
            summary_action, nil, ui, configuration,
            nil, plugin, nil,
            function(history, _config_result)
                if history then
                    -- Cache is now populated, continue with original action
                    UIManager:scheduleIn(0.3, function()
                        if on_done then on_done(true) end
                    end)
                else
                    UIManager:show(InfoMessage:new{
                        text = section_scope and _("Section summary generation failed. Please try again.")
                            or _("Summary generation failed. Please try again."),
                    })
                    if on_done then on_done(false) end
                end
            end,
            book_metadata
        )
    end
    return executeActionForResult, generateSummaryCache
end
