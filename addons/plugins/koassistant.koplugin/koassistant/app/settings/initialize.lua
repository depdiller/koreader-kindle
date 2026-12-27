local LuaSettings = require("luasettings")
local DataStorage = require("datastorage")
local logger = require("logger")

return function(AskGPT, configuration)
  local migrate = require("koassistant.app.settings.migrate")

  function AskGPT:initSettings()
    -- Create settings file path
    self.settings_file = DataStorage:getSettingsDir() .. "/koassistant_settings.lua"
    -- Initialize settings with default values from configuration.lua
    self.settings = LuaSettings:open(self.settings_file)

    -- Set default values if they don't exist
    if not self.settings:has("provider") then
      self.settings:saveSetting("provider", configuration.provider or "anthropic")
    end

    if not self.settings:has("model") then
      self.settings:saveSetting("model", configuration.model)
    end

    if not self.settings:has("features") then
      self.settings:saveSetting("features", {
        hide_highlighted_text = configuration.features.hide_highlighted_text or false,
        hide_long_highlights = configuration.features.hide_long_highlights or true,
        long_highlight_threshold = configuration.features.long_highlight_threshold or 280,
        translation_language = configuration.features.translation_language,
        debug = configuration.features.debug or false,
        show_debug_in_chat = false,  -- Whether to show debug in chat viewer (independent of console logging)
        auto_save_all_chats = true,  -- Default to auto-save for new installs
        auto_save_chats = true,      -- Default for continued chats
        render_markdown = true,      -- Default to render markdown
        enable_streaming = true,     -- Default to streaming for new installs
        stream_auto_scroll = true,   -- Default to auto-scroll during streaming
        stream_page_scroll = true,   -- Default to page-based scroll (e-ink friendly)
        large_stream_dialog = true,  -- Default to full-screen streaming dialog
        stream_display_interval = 250,  -- ms between display updates (performance tuning)
        -- Behavior settings (new system v0.6+)
        selected_behavior = "standard",  -- Behavior ID: "mini", "standard", "full", or custom ID
        behavior_migrated = true,    -- Mark as already on new system
      })
    end

    -- Migration for existing users: add new settings with defaults
    -- This runs even if features already exists (for users upgrading from older versions)
    local features = self.settings:readSetting("features")
    if features and migrate(features) then
      self.settings:saveSetting("features", features)
      logger.info("KOAssistant: Migrated settings")
    end

    self.settings:flush()

    -- Initialize Notebook module with plugin settings reference
    local Notebook = require("koassistant_notebook")
    Notebook.init(self.settings)

    -- Update the configuration with settings values
    self:updateConfigFromSettings()
  end
end
