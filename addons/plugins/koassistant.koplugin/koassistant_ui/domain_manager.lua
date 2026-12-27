local UIConstants = require("koassistant_ui.constants")
local Records = require("koassistant.editors.profiles.records")
local DomainMenu = require("koassistant.editors.domain.domain_menu")
local DomainDetails = require("koassistant.editors.domain.domain_details")
local DomainEditor = require("koassistant.editors.domain.domain_editor")

local DomainManager = {
    showDomainMenu = DomainMenu.showDomainMenu,
    _showMenuOptions = DomainMenu._showMenuOptions,
    refreshMenu = DomainMenu.refreshMenu,
    showDomainDetails = DomainDetails.showDomainDetails,
    showDomainEditor = DomainEditor.showDomainEditor,
    showDomainContextEditor = DomainEditor.showDomainContextEditor,
    showTemplateSelector = DomainEditor.showTemplateSelector,
}

function DomainManager:new(plugin)
    local o = {
        plugin = plugin,
        width = UIConstants.DIALOG_WIDTH(),
        height = UIConstants.DIALOG_HEIGHT(),
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

-- Get custom domains array from settings
function DomainManager:getCustomDomains()
    local features = self.plugin.settings:readSetting("features") or {}
    return features.custom_domains or {}
end

-- Save custom domains array to settings
function DomainManager:saveCustomDomains(custom_domains)
    local features = self.plugin.settings:readSetting("features") or {}
    features.custom_domains = custom_domains
    self.plugin.settings:saveSetting("features", features)
    self.plugin.settings:flush()
end

-- Generate a unique ID for a new custom domain
function DomainManager:generateDomainId()
    return Records.nextId(self:getCustomDomains())
end

-- Add a new custom domain
function DomainManager:addCustomDomain(name, context)
    local custom = self:getCustomDomains()
    local id = self:generateDomainId()
    table.insert(custom, {
        id = id,
        name = name,
        context = context,
    })
    self:saveCustomDomains(custom)
    return id
end

-- Update an existing custom domain
function DomainManager:updateCustomDomain(id, name, context)
    local custom = self:getCustomDomains()
    if not Records.update(custom, id, name, "context", context) then
        return false
    end
    self:saveCustomDomains(custom)
    return true
end

-- Delete a custom domain
function DomainManager:deleteCustomDomain(id)
    local custom = self:getCustomDomains()
    if not Records.remove(custom, id) then
        return false
    end
    self:saveCustomDomains(custom)
    -- If deleted domain was selected, clear selection
    local features = self.plugin.settings:readSetting("features") or {}
    if features.selected_domain == id then
        features.selected_domain = nil
        self.plugin.settings:saveSetting("features", features)
        self.plugin.settings:flush()
    end
    return true
end

function DomainManager:show()
    self:showDomainMenu()
end

return DomainManager
