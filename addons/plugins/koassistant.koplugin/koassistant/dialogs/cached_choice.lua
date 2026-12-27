local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local showSources = require("koassistant.dialogs.source_picker")

return function(action, action_id, configuration, plugin, ui_instance, runAction)
    -- Pre-flight: cache actions with source_selection use View/Sections/New popup
    if action.use_response_caching and action.source_selection and plugin then
        local ActionCache = require("koassistant_action_cache")
        local file = (ui_instance and ui_instance.document and ui_instance.document.file)
            or (configuration and configuration.features and configuration.features.book_metadata
                and configuration.features.book_metadata.file)
        local cached = file and ActionCache.get(file, action_id)
        -- Fallback: document-level cache (migration)
        if not cached or not cached.result then
            if action.cache_as_summary then
                cached = ActionCache.getSummaryCache(file)
            elseif action.cache_as_analyze then
                cached = ActionCache.getAnalyzeCache(file)
            end
        end
        if cached and cached.result then
            local action_name = action.text or action_id
            local view_detail = ""
            if cached.progress_decimal or cached.timestamp then
                local parts = {}
                if cached.progress_decimal and cached.progress_decimal < 1.0 then
                    table.insert(parts, math.floor(cached.progress_decimal * 100 + 0.5) .. "%")
                end
                if cached.timestamp then
                    local now = os.time()
                    local diff = now - cached.timestamp
                    local rel_time
                    if diff < 86400 then rel_time = _("today")
                    elseif diff < 172800 then rel_time = _("yesterday")
                    else rel_time = math.floor(diff / 86400) .. "d" end
                    table.insert(parts, rel_time)
                end
                if #parts > 0 then
                    view_detail = " (" .. table.concat(parts, ", ") .. ")"
                end
            end
            local ButtonDialog = require("ui/widget/buttondialog")
            local dialog
            local popup_buttons = {}
            -- View existing artifact
            table.insert(popup_buttons, {{
                text = T(_("View %1"), action_name .. view_detail),
                callback = function()
                    UIManager:close(dialog)
                    plugin:viewCachedAction(action, action_id, cached, { file = file })
                end,
            }})
            -- Surface in-range section artifacts
            local section_prefix = ActionCache.getSectionPrefix(action_id)
            local doc = ui_instance and ui_instance.document
            if section_prefix and file and doc then
                local in_range = ActionCache.findMatchingSections(file, doc, section_prefix)
                for _idx2, sec in ipairs(in_range) do
                    local page_info = ActionCache.reconvertPageSummary(sec.data, doc)
                    local sec_parts = {}
                    if page_info and page_info ~= "" then
                        table.insert(sec_parts, page_info)
                    end
                    local sec_rel_time = sec.data.timestamp and os.difftime(os.time(), sec.data.timestamp) or nil
                    local sec_rel = ""
                    if sec_rel_time then
                        local diff = sec_rel_time
                        if diff < 3600 then sec_rel = _("now")
                        elseif diff < 86400 then sec_rel = _("today")
                        else sec_rel = math.floor(diff / 86400) .. "d" end
                    end
                    if sec_rel ~= "" then
                        table.insert(sec_parts, sec_rel)
                    end
                    local sec_detail = #sec_parts > 0 and " (" .. table.concat(sec_parts, ", ") .. ")" or ""
                    local captured_sec = sec
                    table.insert(popup_buttons, {{
                        text = T(_("View \"%1\""), sec.label) .. sec_detail,
                        callback = function()
                            UIManager:close(dialog)
                            plugin:viewCachedAction(action, action_id, captured_sec.data, {
                                file = file,
                                section_key = captured_sec.key,
                                section_label = captured_sec.label,
                            })
                        end,
                    }})
                end
            end
            -- Update/Redo for position-relevant actions (e.g. Recap)
            if action.use_reading_progress and ui_instance and ui_instance.document then
                local cached_progress = cached.progress_decimal or 0
                local update_text
                local ContextExtractor = require("koassistant_context_extractor")
                local extractor = ContextExtractor:new(ui_instance)
                local progress = extractor:getReadingProgress()
                if progress.decimal > cached_progress + 0.01 then
                    update_text = T(_("Update %1"), action_name .. " (" .. T(_("to %1"), progress.formatted) .. ")")
                else
                    update_text = T(_("Redo %1"), action_name)
                end
                table.insert(popup_buttons, {{
                    text = update_text,
                    callback = function()
                        UIManager:close(dialog)
                        -- Use cached source_mode for update/redo (same source)
                        configuration.features = configuration.features or {}
                        configuration.features._source_mode = cached.source_mode
                        runAction()
                    end,
                }})
            end
            -- Browse remaining section artifacts (all sections in group)
            if section_prefix and file then
                local sec_count = ActionCache.getSectionCount(file, section_prefix)
                if sec_count > 0 then
                    table.insert(popup_buttons, {{
                        text = string.format("%s (%d)", ActionCache.getSectionGroupName(action_id) or _("Sections"), sec_count),
                        callback = function()
                            UIManager:close(dialog)
                            plugin:_showSectionList(action, action_id)
                        end,
                    }})
                end
            end
            -- New generation (opens scope/source popup)
            table.insert(popup_buttons, {{
                text = T(_("New %1…"), action_name),
                callback = function()
                    UIManager:close(dialog)
                    showSources(action, action_id, configuration, plugin, runAction)
                end,
            }})
            table.insert(popup_buttons, {{
                text = _("Cancel"),
                callback = function()
                    UIManager:close(dialog)
                end,
            }})
            dialog = ButtonDialog:new{
                title = action_name,
                buttons = popup_buttons,
            }
            UIManager:show(dialog)
            return true
        end
        -- No cache: check for sections before falling through to source_selection
        local section_prefix = ActionCache.getSectionPrefix(action_id)
        local sec_count = section_prefix and file and ActionCache.getSectionCount(file, section_prefix) or 0
        if sec_count > 0 then
            local action_name = action.text or action_id
            local ButtonDialog = require("ui/widget/buttondialog")
            local nc_dialog
            local nc_buttons = {}
            table.insert(nc_buttons, {{
                text = string.format("%s (%d)", ActionCache.getSectionGroupName(action_id) or _("Sections"), sec_count),
                callback = function()
                    UIManager:close(nc_dialog)
                    plugin:_showSectionList(action, action_id)
                end,
            }})
            table.insert(nc_buttons, {{
                text = T(_("New %1…"), action_name),
                callback = function()
                    UIManager:close(nc_dialog)
                    showSources(action, action_id, configuration, plugin, runAction)
                end,
            }})
            table.insert(nc_buttons, {{
                text = _("Cancel"),
                callback = function()
                    UIManager:close(nc_dialog)
                end,
            }})
            nc_dialog = ButtonDialog:new{
                title = action_name,
                buttons = nc_buttons,
            }
            UIManager:show(nc_dialog)
            return true
        end
        -- No cache, no sections: fall through to source_selection handler below
    end
end
