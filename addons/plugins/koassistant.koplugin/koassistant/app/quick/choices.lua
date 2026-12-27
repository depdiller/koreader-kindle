local ActionGrid = require("koassistant_ui.action_grid")
local Size = require("ui/size")
local Languages = require("koassistant_languages")
local Panel = require("koassistant.app.quick.panel")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local function languageLabels(primary_lang_id, features, getLanguageDisplay)
  local lang_display = primary_lang_id and getLanguageDisplay(primary_lang_id) or _("Default")

  -- Get translation language display
  local trans_lang = features.translation_language
  local trans_effective  -- The actual language name (for dictionary cascade)
  local trans_display    -- What to show in the button
  if trans_lang == nil or trans_lang == "" or trans_lang == "__PRIMARY__" then
    trans_effective = lang_display
    trans_display = lang_display .. " ↵"  -- Follow primary (arrow indicates "same as")
  else
    trans_effective = getLanguageDisplay(trans_lang)
    trans_display = trans_effective
  end

  -- Get dictionary language display
  local dict_lang = features.dictionary_language
  local dict_display
  if dict_lang == "__FOLLOW_PRIMARY__" then
    dict_display = lang_display .. " ↵"  -- Follow primary (same indicator as translation)
  elseif dict_lang == nil or dict_lang == "" then
    dict_display = _("Follow Input")
  elseif dict_lang == "__FOLLOW_TRANSLATION__" then
    dict_display = trans_effective .. " ↵T"  -- Follow translation (T distinguishes from primary)
  else
    dict_display = getLanguageDisplay(dict_lang)
  end
  return lang_display, trans_display, dict_display
end

local function addLanguageChoices(button_defs, plugin, features, showSettingChoices, E)
  local lang_display, trans_display, dict_display =
    languageLabels(plugin:getEffectivePrimaryLanguage(), features, Languages.getDisplay)
  button_defs["language"] = {
    text = E("\u{1F30D}", T(_("Fallback: %1"), lang_display)),
    callback = function()
      showSettingChoices("language", _("Fallback answer language"), plugin:buildPrimaryLanguageMenu())
    end,
  }

  button_defs["translation_language"] = {
    text = E("\u{1F30D}", T(_("Translation: %1"), trans_display)),
    callback = function()
      showSettingChoices("translation_language", _("Translation Language"), plugin:buildTranslationLanguageMenu())
    end,
  }

  button_defs["dictionary_language"] = {
    text = E("\u{1F30D}", T(_("AI lookup: %1"), dict_display)),
    callback = function()
      showSettingChoices("dictionary_language", _("AI lookup language"), plugin:buildDictionaryLanguageMenu())
    end,
  }
end

local function behaviorLabel(SystemPrompts, features)
  local behavior_id = features.selected_behavior or "standard"
  local custom_behaviors = features.custom_behaviors or {}
  local behavior_info = SystemPrompts.getBehaviorById(behavior_id, custom_behaviors)
  return behavior_info and behavior_info.display_name or behavior_id
end

local function domainLabel(DomainLoader, features)
  local domain_id = features.selected_domain
  local domain_display = _("None")
  if domain_id then
    local custom_domains = features.custom_domains or {}
    local domain = DomainLoader.getDomainById(domain_id, custom_domains)
    if domain then
      domain_display = domain.display_name or domain.name or domain_id
    end
  end
  return domain_display
end

return function(button_defs, plugin, features, session, E)
  local DomainLoader = require("domain_loader")
  local SystemPrompts = require("prompts/system_prompts")
  local showSettingChoices = session.choices
  local enable_emoji = features.enable_emoji_panel_icons == true
  local provider = features.provider or "anthropic"
  local provider_display = plugin:getProviderDisplayName(provider)
  local model = plugin:getCurrentModel() or "default"
  local behavior_display = behaviorLabel(SystemPrompts, features)
  local domain_display = domainLabel(DomainLoader, features)

  button_defs["provider"] = {
    text = enable_emoji and ("\u{1F517} " .. provider_display) or T(_("Provider: %1"), provider_display),
    callback = function()
      showSettingChoices("provider", _("Provider"), plugin:buildProviderMenu(true))
    end,
  }

  local model_label = enable_emoji and ("\u{1F916} " .. model) or T(_("Model: %1"), model)
  button_defs["model"] = {
    text = ActionGrid.labelWidth(model_label) + 2 * Size.padding.large < Panel.maxWidth()
      and model_label or _("Model…"),
    callback = function()
      session.leave()
      plugin:showQuickModelPicker(session.reopen)
    end,
  }

  button_defs["behavior"] = {
    text = enable_emoji and ("🎭 " .. behavior_display) or T(_("Behavior: %1"), behavior_display),
    callback = function()
      showSettingChoices("behavior", _("AI Behavior"), plugin:buildBehaviorMenu())
    end,
  }

  button_defs["domain"] = {
    text = E("\u{1F4DA}", T(_("Domain: %1"), domain_display)),
    callback = function()
      showSettingChoices("domain", _("Knowledge Domain"), plugin:buildDomainMenu())
    end,
  }
  addLanguageChoices(button_defs, plugin, features, showSettingChoices, E)
end
