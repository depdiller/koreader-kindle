local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Actions = require("prompts/actions")
local Overrides = require("koassistant.editors.prompts.overrides")
local Nearby = require("koassistant.editors.prompts.nearby")

local BuiltinSettings = {}

-- Built-in action settings editor
-- Shows a combined dialog with behavior + advanced settings
function BuiltinSettings:showBuiltinSettingsEditor(prompt)
    -- Get base action values (from Actions.lua, without overrides)
    local base_action = Actions.getById(prompt.id)
    local nearby_key = require("koassistant_chatgptviewer").nearbyDefaultKey(prompt)
    local nearby = Nearby.read(self.plugin.settings, nearby_key)
    if nearby_key and nearby == nil then
        local features = self.plugin.settings:readSetting("features") or {}
        nearby = (features.dictionary_context_mode or "none") ~= "none"
    end
    local state = Overrides.initial(prompt, base_action, nearby_key, nearby)
    self:showBuiltinSettingsDialog(state)
end

-- Save builtin action override
function BuiltinSettings:saveBuiltinOverride(prompt, state)
    local all_overrides = self.plugin.settings:readSetting("builtin_action_overrides") or {}
    local key = prompt.context .. ":" .. prompt.id
    local override, has_any = Overrides.changes(state)
    if has_any then
        all_overrides[key] = override
    else
        all_overrides[key] = nil  -- Remove if no overrides
    end

    self.plugin.settings:saveSetting("builtin_action_overrides", all_overrides)
    self.plugin.settings:flush()

    -- Invalidate action_service cache so it reloads with new overrides
    if self.plugin.action_service then
        self.plugin.action_service.actions_cache = nil
    end

    local has_override = has_any or Nearby.read(self.plugin.settings, state.nearby_key) ~= nil
    UIManager:show(InfoMessage:new{
        text = has_override and _("Settings saved") or _("Settings reset to default"),
    })
end

-- Reset builtin action override
function BuiltinSettings:resetBuiltinOverride(prompt)
    local all_overrides = self.plugin.settings:readSetting("builtin_action_overrides") or {}
    local key = prompt.context .. ":" .. prompt.id

    all_overrides[key] = nil

    self.plugin.settings:saveSetting("builtin_action_overrides", all_overrides)
    local nearby_key = require("koassistant_chatgptviewer").nearbyDefaultKey(prompt)
    if nearby_key then Nearby.write(self.plugin.settings, nearby_key, nil) end
    self.plugin.settings:flush()

    -- Invalidate action_service cache
    if self.plugin.action_service then
        self.plugin.action_service.actions_cache = nil
    end

    UIManager:show(InfoMessage:new{
        text = _("Settings reset to default"),
    })
end

return BuiltinSettings
