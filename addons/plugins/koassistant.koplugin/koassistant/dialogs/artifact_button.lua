local Constants = require("koassistant_constants")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

--- Format artifact metadata for popup display (e.g., "X-Ray (100%, today)")
--- @param cache table Artifact cache entry with name, data.progress_decimal, data.timestamp
--- @return string Formatted display text
local function formatArtifactDisplayText(cache)
    local parts = {}
    if cache.data then
        if cache.data.progress_decimal and cache.data.progress_decimal < 1.0 then
            local pct = math.floor(cache.data.progress_decimal * 100 + 0.5)
            table.insert(parts, pct .. "%")
        end
        if cache.data.timestamp then
            local now = os.time()
            local today_t = os.date("*t", now)
            today_t.hour, today_t.min, today_t.sec = 0, 0, 0
            local cached_t = os.date("*t", cache.data.timestamp)
            cached_t.hour, cached_t.min, cached_t.sec = 0, 0, 0
            local days = math.floor((os.time(today_t) - os.time(cached_t)) / 86400)
            if days == 0 then
                table.insert(parts, _("today"))
            elseif days < 30 then
                table.insert(parts, string.format(_("%dd ago"), days))
            else
                local months = math.floor(days / 30)
                table.insert(parts, string.format(_("%dm ago"), months))
            end
        end
    end
    if #parts > 0 then
        return cache.name .. " (" .. table.concat(parts, ", ") .. ")"
    end
    return cache.name
end

return function(session, is_general_context, hide_artifacts)
    local document_path, plugin = session.path, session.plugin
    local book_metadata, ui_instance = session.book, session.ui
    local enable_emoji = session.emoji
    -- Build View Artifacts button (shows cached artifacts + pinned)
    -- Always "View Artifacts" text, always shows popup selector with metadata
    local artifact_button = nil
    if not is_general_context and plugin and not hide_artifacts then
        local artifact_file = document_path
        if artifact_file then
            local ActionCache = require("koassistant_action_cache")
            local open_doc = ui_instance and ui_instance.document or nil
            local caches = ActionCache.getAvailableArtifactsWithPinned(artifact_file, nil, open_doc)

            local function openArtifact(cache, on_select)
                if cache.is_section_xray_group then
                    local ArtifactBrowser = require("koassistant_artifact_browser")
                    local AskGPT = plugin
                    ArtifactBrowser:_showSectionXrayGroupPopup(
                        cache.data, artifact_file,
                        book_metadata and book_metadata.title, AskGPT,
                        cache._excluded_section_key, on_select)
                elseif cache.is_section_group then
                    local ArtifactBrowser = require("koassistant_artifact_browser")
                    ArtifactBrowser:_showSectionGroupPopup(
                        cache.data, artifact_file,
                        book_metadata and book_metadata.title, plugin,
                        cache.section_type, cache._excluded_section_key, on_select)
                elseif cache.is_wiki_group then
                    local ArtifactBrowser = require("koassistant_artifact_browser")
                    ArtifactBrowser:_showWikiGroupPopup(cache.data, artifact_file, plugin,
                        book_metadata and book_metadata.title, on_select)
                elseif cache.is_pinned_group then
                    local ArtifactBrowser = require("koassistant_artifact_browser")
                    ArtifactBrowser:_showPinnedGroupPopup(cache.data, artifact_file,
                        book_metadata and book_metadata.title, on_select)
                elseif cache.is_per_action then
                    plugin:viewCachedAction({ text = cache.name }, cache.key, cache.data,
                        { file = artifact_file, book_title = book_metadata and book_metadata.title })
                else
                    plugin:showCacheViewer(cache)
                end
            end

            local function formatDisplayText(cache)
                if cache.is_pinned_group or cache.is_section_group or cache.is_wiki_group then
                    return cache.name
                end
                return formatArtifactDisplayText(cache)
            end

            if #caches > 0 then
                artifact_button = {
                    text = Constants.getEmojiText("\u{1F4E6}", _("View Artifacts"), enable_emoji),
                    callback = function()
                        -- Don't close input dialog yet — only close when an artifact is selected
                        session.dialog:onCloseKeyboard()
                        local ButtonDialog = require("ui/widget/buttondialog")
                        local btn_rows = {}
                        for _idx, cache in ipairs(caches) do
                            table.insert(btn_rows, {{
                                text = formatDisplayText(cache),
                                callback = function()
                                    if cache.is_section_group or cache.is_wiki_group or cache.is_pinned_group then
                                        local selector = plugin._cache_selector
                                        openArtifact(cache, function()
                                            UIManager:close(selector)
                                            UIManager:close(session.dialog)
                                        end)
                                    else
                                        UIManager:close(plugin._cache_selector)
                                        UIManager:close(session.dialog)
                                        openArtifact(cache)
                                    end
                                end,
                            }})
                        end
                        table.insert(btn_rows, {{
                            text = _("Cancel"),
                            callback = function()
                                UIManager:close(plugin._cache_selector)
                            end,
                        }})
                        plugin._cache_selector = ButtonDialog:new{
                            title = _("View Artifacts"),
                            buttons = btn_rows,
                        }
                        UIManager:show(plugin._cache_selector)
                    end
                }
            end
        end
    end
    return artifact_button
end
