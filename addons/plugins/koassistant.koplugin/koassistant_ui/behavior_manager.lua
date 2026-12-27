local UIConstants = require("koassistant_ui.constants")
local Records = require("koassistant.editors.profiles.records")
local BehaviorMenu = require("koassistant.editors.behavior.behavior_menu")
local BehaviorDetails = require("koassistant.editors.behavior.behavior_details")
local BehaviorEditor = require("koassistant.editors.behavior.behavior_editor")

local BehaviorManager = {
    showBehaviorMenu = BehaviorMenu.showBehaviorMenu,
    _showMenuOptions = BehaviorMenu._showMenuOptions,
    refreshMenu = BehaviorMenu.refreshMenu,
    showBehaviorDetails = BehaviorDetails.showBehaviorDetails,
    showBehaviorEditor = BehaviorEditor.showBehaviorEditor,
    showBehaviorTextEditor = BehaviorEditor.showBehaviorTextEditor,
    showBuiltinTemplateSelector = BehaviorEditor.showBuiltinTemplateSelector,
    showTemplateSelector = BehaviorEditor.showTemplateSelector,
}

function BehaviorManager:new(plugin)
    local o = {
        plugin = plugin,
        width = UIConstants.DIALOG_WIDTH(),
        height = UIConstants.DIALOG_HEIGHT(),
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

-- Get the currently selected behavior ID
function BehaviorManager:getSelectedBehavior()
    local features = self.plugin.settings:readSetting("features") or {}
    return features.selected_behavior or "standard"
end

-- Set the selected behavior ID
function BehaviorManager:setSelectedBehavior(behavior_id)
    local features = self.plugin.settings:readSetting("features") or {}
    features.selected_behavior = behavior_id
    self.plugin.settings:saveSetting("features", features)
    self.plugin.settings:flush()
end

-- Get custom behaviors array from settings
function BehaviorManager:getCustomBehaviors()
    local features = self.plugin.settings:readSetting("features") or {}
    return features.custom_behaviors or {}
end

-- Save custom behaviors array to settings
function BehaviorManager:saveCustomBehaviors(custom_behaviors)
    local features = self.plugin.settings:readSetting("features") or {}
    features.custom_behaviors = custom_behaviors
    self.plugin.settings:saveSetting("features", features)
    self.plugin.settings:flush()
end

-- Generate a unique ID for a new custom behavior
function BehaviorManager:generateBehaviorId()
    return Records.nextId(self:getCustomBehaviors())
end

-- Add a new custom behavior
function BehaviorManager:addCustomBehavior(name, text)
    local custom = self:getCustomBehaviors()
    local id = self:generateBehaviorId()
    table.insert(custom, {
        id = id,
        name = name,
        text = text,
    })
    self:saveCustomBehaviors(custom)
    return id
end

-- Update an existing custom behavior
function BehaviorManager:updateCustomBehavior(id, name, text)
    local custom = self:getCustomBehaviors()
    if not Records.update(custom, id, name, "text", text) then
        return false
    end
    self:saveCustomBehaviors(custom)
    return true
end

-- Delete a custom behavior
function BehaviorManager:deleteCustomBehavior(id)
    local custom = self:getCustomBehaviors()
    if not Records.remove(custom, id) then
        return false
    end
    self:saveCustomBehaviors(custom)
    -- If deleted behavior was selected, switch to default
    if self:getSelectedBehavior() == id then
        self:setSelectedBehavior("standard")
    end
    return true
end

function BehaviorManager:show()
    self:showBehaviorMenu()
end

return BehaviorManager
