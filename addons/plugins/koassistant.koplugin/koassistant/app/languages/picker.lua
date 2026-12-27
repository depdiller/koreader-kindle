local _ = require("koassistant_gettext")
local Languages = require("koassistant_languages")
local REGULAR_LANGUAGES = Languages.REGULAR
local CLASSICAL_LANGUAGES = Languages.CLASSICAL
local showAddCustomLanguageDialog = require("koassistant.app.languages.add")

return function(AskGPT)
  local function selected(plugin, key, language)
    local features = plugin.settings:readSetting("features") or {}
    for _index, value in ipairs(features[key] or {}) do
      if value == language then return true end
    end
    return false
  end

  local function toggle(plugin, key, language)
    local features = plugin.settings:readSetting("features") or {}
    local found = false
    local languages = {}
    for _index, value in ipairs(features[key] or {}) do
      if value == language then
        found = true
      else
        table.insert(languages, value)
      end
    end
    if not found then table.insert(languages, language) end
    features[key] = languages
    if key == "interaction_languages" then
      features.user_languages = table.concat(languages, ", ")
    end
    plugin.settings:saveSetting("features", features)
    plugin.settings:flush()
    plugin:updateConfigFromSettings()
  end

  local function customLanguages(current)
    local known, custom = {}, {}
    for _index, lang in ipairs(REGULAR_LANGUAGES) do known[lang.id] = true end
    for _index, id in ipairs(CLASSICAL_LANGUAGES) do known[id] = true end
    for _index, id in ipairs(current) do
      if not known[id] then table.insert(custom, id) end
    end
    table.sort(custom, function(a, b) return a:lower() < b:lower() end)
    return custom
  end

  local function regularLanguages(excluded)
    local regular = {}
    for _index, lang in ipairs(REGULAR_LANGUAGES) do
      if lang.id ~= "English" and not excluded[lang.id] then
        table.insert(regular, lang)
      end
    end
    table.sort(regular, function(a, b) return a.id:lower() < b.id:lower() end)
    return regular
  end

  local function build(plugin, key, description)
    local items = {
      { text = description, enabled = false },
      {
        text = _("Add Custom Language..."),
        keep_menu_open = true,
        callback = function(menu)
          showAddCustomLanguageDialog(plugin, key, menu)
        end,
        separator = true,
      },
    }
    local function add(id, text)
      table.insert(items, {
        text = text,
        checked_func = function() return selected(plugin, key, id) end,
        keep_menu_open = true,
        callback = function() toggle(plugin, key, id) end,
      })
    end

    local excluded, features = {}, nil
    if key == "additional_languages" then
      features = plugin.settings:readSetting("features") or {}
      for _index, id in ipairs(features.interaction_languages or {}) do excluded[id] = true end
    end

    if not excluded.English then add("English", "English") end
    for _index, lang in ipairs(regularLanguages(excluded)) do
      add(lang.id, Languages.getDisplay(lang.id))
    end
    -- Keep custom entries selectable even if the same name was added to both lists.
    features = features or plugin.settings:readSetting("features") or {}
    for _index, id in ipairs(customLanguages(features[key] or {})) do add(id, id) end
    items[#items].separator = true
    for _index, id in ipairs(CLASSICAL_LANGUAGES) do
      if not excluded[id] then add(id, id) end
    end
    return items
  end

  function AskGPT:buildInteractionLanguagesSubmenu()
    return build(self, "interaction_languages", _("Languages you speak. Guides AI responses."))
  end

  function AskGPT:buildAdditionalLanguagesSubmenu()
    return build(self, "additional_languages", _("For translation/dictionary targets only."))
  end
end
