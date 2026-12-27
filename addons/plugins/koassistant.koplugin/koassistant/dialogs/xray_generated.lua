local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local function open(cache, scope, ui, configuration, plugin, book_metadata, defaults, ActionCache)
    if not cache or not cache.result then return end
    local parsed = require("koassistant_xray_parser").parse(cache.result)
    if not parsed then return end

    local XrayBrowser = require("koassistant_xray_browser")
    local Notification = require("ui/widget/notification")
    local book_title = (book_metadata and book_metadata.title) or ""
    local config_features = (configuration or defaults or {}).features or {}
    local progress = scope and 1.0 or cache.progress_decimal
    local meta = {
        title = book_title,
        progress = scope and "Complete" or progress and (math.floor(progress * 100 + 0.5) .. "%"),
        model = cache.model,
        timestamp = cache.timestamp,
        book_file = ui.document.file,
        enable_emoji = config_features.enable_emoji_icons == true,
        configuration = configuration,
        plugin = plugin,
        source_label = ActionCache.describeBookSource(cache),
        sent_book_sources = cache.sent_book_sources,
        formatted_date = cache.timestamp and (os.date("%Y-%m-%d", cache.timestamp) .. " (" .. _("today") .. ")"),
        progress_decimal = progress,
        full_document = scope and true or cache.full_document,
        cache_metadata = {
            cache_type = "xray",
            book_title = book_title,
            progress_decimal = progress,
            model = cache.model,
            timestamp = cache.timestamp,
            used_book_text = cache.used_book_text,
        },
    }
    if scope then
        meta.used_reasoning = cache.used_reasoning
        meta.web_search_used = cache.web_search_used
        meta.scope = {
            label = scope.label,
            start_page = scope.start_page,
            end_page = scope.end_page,
            page_summary = scope.page_summary,
            cache_key = scope.cache_key,
        }
    else
        meta.previous_progress = cache.previous_progress_decimal and
            (math.floor(cache.previous_progress_decimal * 100 + 0.5) .. "%")
        meta.cache_metadata.used_annotations = cache.used_annotations
    end
    XrayBrowser:show(parsed, meta, ui, function()
        local message
        if scope then
            ActionCache.clear(ui.document.file, scope.cache_key)
            message = T(_("Section X-Ray '%1' deleted"), scope.label)
        else
            ActionCache.clearXrayCache(ui.document.file)
            message = T(_("%1 deleted"), "X-Ray")
        end
        UIManager:show(Notification:new{ text = message, timeout = 2 })
    end)
    return true
end

return function(action, ui, configuration, plugin, book_metadata, defaults)
    local file = ui and ui.document and ui.document.file
    if not file then return end
    local scope = configuration and configuration.features and configuration.features._section_xray
    if not (scope or action.cache_as_xray) then return end
    local ActionCache = require("koassistant_action_cache")
    if scope then
        local section = ActionCache.get(file, scope.cache_key)
        if open(section, scope, ui, configuration, plugin, book_metadata, defaults, ActionCache) then return true end
    end
    if action.cache_as_xray then
        return open(ActionCache.getXrayCache(file), nil, ui, configuration, plugin, book_metadata, defaults, ActionCache)
    end
end
