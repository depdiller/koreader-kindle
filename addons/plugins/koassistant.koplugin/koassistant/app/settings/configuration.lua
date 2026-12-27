local logger = require("logger")

return function(plugin_dir)
  -- Load the configuration directly
  local configuration = {
      -- Default configuration values
      provider = "anthropic",
      features = {
          hide_highlighted_text = false,
          hide_long_highlights = true,
          long_highlight_threshold = 280,
          translate_to = "English",
          debug = false,
      }
  }

  local config_path = plugin_dir .. "configuration.lua"

  local ok, loaded_config = pcall(dofile, config_path)
  if ok and loaded_config then
      configuration = loaded_config
      logger.info("Loaded configuration from configuration.lua")
  else
      logger.warn("Could not load configuration.lua, using defaults")
  end
  return configuration
end
