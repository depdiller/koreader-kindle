local Constants = require("koassistant_constants")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local domainControls = require("koassistant.dialogs.domain_selector")

return function(session, sendQuestion)
    local configuration, plugin = session.configuration, session.plugin
    local highlighted_text = session.highlight
    local showDomainSelector, getDomainDisplayName = domainControls(session, configuration, plugin)
    local enable_emoji = session.emoji
    local function getWebToggleText()
        local web_on = configuration and configuration.features
            and configuration.features.enable_web_search
        local label = web_on and _("Web ON") or _("Web OFF")
        return Constants.getEmojiText("🔍", label, enable_emoji)
    end
    return {
        -- 1. Web search toggle (persistent — writes to actual setting)
        {
            text = getWebToggleText(),
            callback = function()
                configuration.features = configuration.features or {}
                configuration.features.enable_web_search = not configuration.features.enable_web_search
                -- Persist to settings
                if plugin and plugin.settings then
                    local features = plugin.settings:readSetting("features") or {}
                    features.enable_web_search = configuration.features.enable_web_search
                    plugin.settings:saveSetting("features", features)
                    plugin.settings:flush()
                end
                session.refresh()
            end,
            hold_callback = function()
                UIManager:show(InfoMessage:new{
                    text = _("Toggle web search for AI requests"),
                    timeout = 2,
                })
            end,
        },
        -- 2. Domain selector
        {
            text = _("Domain: ") .. getDomainDisplayName(),
            callback = function()
                showDomainSelector()
            end,
        },
        -- 3. Send (freeform chat with context)
        {
            text = enable_emoji and (_("Send") .. " ➤") or _("Send"),
            id = "send",
            callback = sendQuestion,
            hold_callback = function()
                local hint
                if highlighted_text then
                    hint = _("Send your typed message (or the selected text) as a freeform chat to the AI, without using any action template.")
                else
                    hint = _("Send your typed message as a freeform chat to the AI, without using any action template.")
                end
                UIManager:show(InfoMessage:new{
                    text = hint,
                    timeout = 4,
                })
            end,
        },
    }
end
