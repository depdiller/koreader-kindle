local logger = require("logger")
local Catalog = require("koassistant.editors.prompts.catalog")

local Library = {}

local function resolveTemplate(id, fallback)
    local ok, templates = pcall(require, "prompts/templates")
    if ok and templates and templates.get then
        return templates.get(id)
    end
    return fallback
end

function Library:loadPrompts()
    self.prompts = {}

    local service = self.plugin.action_service
    if not service then
        logger.warn("PromptsManager: No prompt service available")
        return
    end

    local groups = {
        highlight = service:getAllPrompts("highlight", true),
        book = service:getAllPrompts("book", true),
        multi_book = service:getAllPrompts("multi_book", true),
        general = service:getAllPrompts("general", true),
    }
    local builtin_overrides = self.plugin.settings:readSetting("builtin_action_overrides") or {}
    self.prompts = Catalog.collect(groups, builtin_overrides, resolveTemplate)
    logger.info("PromptsManager: Total prompts loaded: " .. #self.prompts)
end

function Library:setPromptEnabled(action_id, context, enabled)
    if self.plugin.action_service then
        self.plugin.action_service:setActionEnabled(context, action_id, enabled)
    end
end

return Library
