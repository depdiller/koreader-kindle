local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")

return function(AskGPT)
  --- Action Manager gesture handler
  function AskGPT:onKOAssistantActionManager()
    self:showPromptsManager()
    return true
  end

  --- Behavior Manager gesture handler
  function AskGPT:onKOAssistantManageBehaviors()
    self:showBehaviorManager()
    return true
  end

  --- Domain Manager gesture handler
  function AskGPT:onKOAssistantManageDomains()
    self:showDomainManager()
    return true
  end

  --- Change Domain gesture handler (quick selector popup)
  function AskGPT:onKOAssistantChangeDomain()
    local menu_items = self:buildDomainMenu()
    self:showQuickSettingsPopup(_("Knowledge Domain"), menu_items)
    return true
  end

  --- Build domain menu (for gesture action)
  --- Shows available domains for quick selection
  function AskGPT:buildDomainMenu()
    local DomainLoader = require("domain_loader")
    local self_ref = self

    local features = self.settings:readSetting("features") or {}
    local custom_domains = features.custom_domains or {}
    local all_domains = DomainLoader.getSortedDomains(custom_domains)  -- Returns sorted array

    local items = {}

    -- Add "None" option first
    table.insert(items, {
      text = _("None"),
      checked_func = function()
        local f = self_ref.settings:readSetting("features") or {}
        return not f.selected_domain
      end,
      radio = true,
      callback = function()
        local f = self_ref.settings:readSetting("features") or {}
        f.selected_domain = nil
        self_ref.settings:saveSetting("features", f)
        self_ref.settings:flush()
        self_ref:updateConfigFromSettings()
      end,
    })

    -- Add all available domains
    for _idx, domain in ipairs(all_domains) do
      local domain_copy = domain
      table.insert(items, {
        text = domain_copy.display_name or domain_copy.name or domain_copy.id,
        checked_func = function()
          local f = self_ref.settings:readSetting("features") or {}
          return f.selected_domain == domain_copy.id
        end,
        radio = true,
        callback = function()
          local f = self_ref.settings:readSetting("features") or {}
          f.selected_domain = domain_copy.id
          self_ref.settings:saveSetting("features", f)
          self_ref.settings:flush()
          self_ref:updateConfigFromSettings()
        end,
      })
    end

    return items
  end

  -- Dictionary Popup Manager gesture handler
  function AskGPT:onKOAssistantDictionaryPopupManager()
    self:showDictionaryPopupManager()
    return true
  end

  -- Toggle Dictionary Bypass gesture handler
  function AskGPT:onKOAssistantToggleDictionaryBypass()
    local features = self.settings:readSetting("features") or {}
    local current_state = features.dictionary_bypass_enabled or false
    features.dictionary_bypass_enabled = not current_state
    self.settings:saveSetting("features", features)
    self.settings:flush()

    -- Re-sync the bypass
    self:syncDictionaryBypass()

    UIManager:show(Notification:new{
      text = features.dictionary_bypass_enabled and _("AI word lookup: ON") or _("AI word lookup: OFF"),
      timeout = 1.5,
    })
    return true
  end

  function AskGPT:onKOAssistantToggleHighlightBypass()
    local features = self.settings:readSetting("features") or {}
    local current_state = features.highlight_bypass_enabled or false
    features.highlight_bypass_enabled = not current_state
    self.settings:saveSetting("features", features)
    self.settings:flush()

    UIManager:show(Notification:new{
      text = features.highlight_bypass_enabled and _("Highlight bypass: ON") or _("Highlight bypass: OFF"),
      timeout = 1.5,
    })
    return true
  end
end
