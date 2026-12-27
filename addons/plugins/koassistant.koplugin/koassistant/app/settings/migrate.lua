local _ = require("koassistant_gettext")
local logger = require("logger")

local function cleanup(features)
  local needs_save = false
  -- Add show_debug_in_chat if missing (separate from console debug)
  if features.show_debug_in_chat == nil then
    features.show_debug_in_chat = false
    needs_save = true
  end

  -- Migrate translate_to to translation_language
  if features.translate_to ~= nil then
    if features.translation_language == nil then
      features.translation_language = features.translate_to
    end
    features.translate_to = nil
    needs_save = true
  end

  -- Clean up removed settings
  if features.use_new_request_format ~= nil then
    features.use_new_request_format = nil
    needs_save = true
  end

  -- Clean up transient flags that should never be persisted
  -- These are set at runtime for dictionary lookups but should not be saved
  if features.compact_view ~= nil then
    features.compact_view = nil
    needs_save = true
    logger.info("KOAssistant: Cleaned up stray compact_view flag")
  end
  if features.dictionary_view ~= nil then
    features.dictionary_view = nil
    needs_save = true
    logger.info("KOAssistant: Cleaned up stray dictionary_view flag")
  end
  if features.minimal_buttons ~= nil then
    features.minimal_buttons = nil
    needs_save = true
    logger.info("KOAssistant: Cleaned up stray minimal_buttons flag")
  end
  return needs_save
end

local function behavior(features)
  local needs_save = false
  -- ONE-TIME migration to new behavior system (v0.6+)
  -- Only runs once, then sets behavior_migrated = true
  if not features.behavior_migrated then
    -- Migrate legacy custom_ai_behavior to custom_behaviors array
    if features.ai_behavior_variant == "custom"
       and features.custom_ai_behavior
       and features.custom_ai_behavior ~= "" then
      features.custom_behaviors = {
        {
          id = "migrated_1",
          name = _("Custom (migrated)"),
          text = features.custom_ai_behavior,
        }
      }
      features.selected_behavior = "migrated_1"
      logger.info("KOAssistant: Migrated custom_ai_behavior to custom_behaviors array")
    elseif features.ai_behavior_variant == "minimal" then
      features.selected_behavior = "minimal"
    else
      features.selected_behavior = "full"
    end
    -- Clean up legacy fields
    features.ai_behavior_variant = nil
    features.behavior_migrated = true
    needs_save = true
    logger.info("KOAssistant: Completed behavior system migration")
  end

  -- ONE-TIME migration: translate_copy_translation_only toggle → translate_copy_content dropdown
  if features.translate_copy_translation_only ~= nil then
    if features.translate_copy_translation_only then
      features.translate_copy_content = "response"
    else
      features.translate_copy_content = "full"
    end
    features.translate_copy_translation_only = nil
    needs_save = true
    logger.info("KOAssistant: Migrated translate_copy_translation_only to translate_copy_content")
  end

  -- Ensure selected_behavior has a value
  if not features.selected_behavior then
    features.selected_behavior = "standard"
    needs_save = true
  end
  return needs_save
end

local function preferences(features)
  local needs_save = false
  -- ONE-TIME migration: old export directory options → new simplified options
  -- book_folder → exports_folder + checkbox
  -- book_folder_custom → custom + checkbox
  if features.export_save_directory == "book_folder" then
    features.export_save_directory = "exports_folder"
    features.export_book_to_book_folder = true
    needs_save = true
    logger.info("KOAssistant: Migrated export_save_directory: book_folder → exports_folder + checkbox")
  elseif features.export_save_directory == "book_folder_custom" then
    features.export_save_directory = "custom"
    features.export_book_to_book_folder = true
    needs_save = true
    logger.info("KOAssistant: Migrated export_save_directory: book_folder_custom → custom + checkbox")
  end

  -- Restore English on the first launch of this build.
  if not features.kindle_english_ui_migrated then
    features.ui_language = "en"
    features.ui_language_auto = nil
    features.kindle_english_ui_migrated = true
    needs_save = true
  end

  -- ONE-TIME migration: user_languages string → interaction_languages array
  -- Converts old comma-separated string to new array format
  if not features.languages_migrated then
    if features.user_languages and features.user_languages ~= "" then
      -- Parse comma-separated string into array
      local languages = {}
      for lang in features.user_languages:gmatch("([^,]+)") do
        local trimmed = lang:match("^%s*(.-)%s*$")
        if trimmed ~= "" then
          table.insert(languages, trimmed)
        end
      end
      features.interaction_languages = languages
      features.additional_languages = {}  -- Start empty
      logger.info("KOAssistant: Migrated user_languages to interaction_languages array")
    else
      features.interaction_languages = {}
      features.additional_languages = {}
    end
    -- Keep user_languages for backward compatibility during transition
    features.languages_migrated = true
    needs_save = true
  end
  return needs_save
end

return function(features)
  -- Run every migration even when an earlier one already marked the settings dirty.
  local cleaned = cleanup(features)
  local changed = behavior(features)
  local upgraded = preferences(features)
  return cleaned or changed or upgraded
end
