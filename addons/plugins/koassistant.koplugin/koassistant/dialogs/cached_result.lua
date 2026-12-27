local _ = require("koassistant_gettext")

return function(action, plugin, ui, direct)
    if not plugin then return end
    local file = ui and ui.document and ui.document.file
    if action.use_response_caching and action.id then
        local ActionCache = require("koassistant_action_cache")
        local path = file or (direct and direct.file)
        local cached = path and ActionCache.get(path, action.id)
        if cached and cached.result then
            if direct then
                plugin:viewCachedAction(action, action.id, cached, direct)
            else
                plugin:viewCachedAction(action, action.id, cached)
            end
            return true
        end
    end
    -- For document analysis/summary: open in cache viewer
    -- (cache_as_xray already handled above with XrayBrowser)
    if (action.cache_as_analyze or action.cache_as_summary) then
        local ActionCache = require("koassistant_action_cache")
        if file then
            local cached, cache_name, cache_key
            if action.cache_as_analyze then
                cached = ActionCache.getAnalyzeCache(file)
                cache_name = _("Analysis")
                cache_key = "_analyze_cache"
            else
                cached = ActionCache.getSummaryCache(file)
                cache_name = _("Summary")
                cache_key = "_summary_cache"
            end
            if cached and cached.result then
                plugin:showCacheViewer({ name = cache_name, key = cache_key, data = cached })
                return true
            end
        end
    end
end
