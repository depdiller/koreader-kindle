local ChatGPTViewer = require("koassistant_chatgptviewer")
local InfoMessage = require("ui/widget/infomessage")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

return function(action, highlighted_text, ui, configuration, plugin, book_metadata, document_path, answer, executeActionForResult)
    local ActionCache = require("koassistant_action_cache")
    local wiki_category = "highlight"
    -- Normalize: trim whitespace, truncate long selections for cache key
    local normalized = highlighted_text:match("^%s*(.-)%s*$") or highlighted_text
    if #normalized > 200 then
        normalized = normalized:sub(1, 200)
    end
    local wiki_key = ActionCache.WIKI_PREFIX .. wiki_category .. ":" .. normalized

    -- Helper: show wiki in simple_view with regenerate/delete
    local function showWikiArtifact(wiki_text, metadata)
        local Notification = require("ui/widget/notification")
        local wiki_viewer = ChatGPTViewer:new{
            title = T(_("AI Wiki: %1"), normalized),
            text = wiki_text,
            original_highlighted_text = highlighted_text,
            sent_book_sources = metadata and metadata.sent_book_sources,
            simple_view = true,
            cache_type_name = _("AI Wiki"),
            configuration = configuration,
            on_regenerate = function()
                executeActionForResult(action, highlighted_text, ui, configuration, plugin, book_metadata,
                    function(result, meta)
                        if result then
                            ActionCache.setWikiEntry(document_path, wiki_category, normalized, result, meta)
                            showWikiArtifact(result, meta)
                        else
                            UIManager:show(InfoMessage:new{
                                text = _("Failed to regenerate wiki entry"),
                                timeout = 3,
                            })
                        end
                    end, true)
            end,
            regenerate_label = _("Regenerate"),
            on_delete = function()
                ActionCache.clearWikiEntry(document_path, wiki_category, normalized)
                UIManager:show(Notification:new{
                    text = _("AI Wiki deleted"),
                    timeout = 2,
                })
            end,
            _plugin = plugin,
            _artifact_file = document_path,
            _artifact_key = wiki_key,
            _artifact_book_title = book_metadata and book_metadata.title,
            _artifact_book_author = book_metadata and book_metadata.author,
            on_launch_chat = plugin and plugin._buildLaunchChatCallback
                and plugin:_buildLaunchChatCallback(document_path, book_metadata and book_metadata.title, book_metadata and book_metadata.author, wiki_text, _("AI Wiki")) or nil,
        }
        UIManager:show(wiki_viewer)
    end

    local cached_wiki = ActionCache.getWikiEntry(document_path, wiki_category, normalized)
    if cached_wiki and cached_wiki.result then
        local active, stale = answer.finish()
        if not stale then
            answer.replace(active)
            showWikiArtifact(cached_wiki.result, cached_wiki)
        end
        return
    end

    -- No cached wiki: run headless, store as artifact, show in simple_view.
    answer.start()
    executeActionForResult(action, highlighted_text, ui, configuration, plugin, book_metadata,
        function(result, metadata, partial, stopped)
            local active, stale = answer.finish()
            if stale then return end
            if not result then return answer.failure(active, metadata, partial, stopped) end
            ActionCache.setWikiEntry(document_path, wiki_category, normalized, result, metadata)
            answer.replace(active)
            showWikiArtifact(result, metadata)
        end, true)
end
