local FileManager = require("apps/filemanager/filemanager")
local logger = require("logger")

return function(AskGPT)
  function AskGPT:checkButtonVisibility()
    -- Check instance buttons
    if FileManager.instance and FileManager.instance.file_dialog_added_buttons then
      logger.info("KOAssistant: FileManager.instance.file_dialog_added_buttons has " ..
                  #FileManager.instance.file_dialog_added_buttons .. " entries")

      -- List all button generators for debugging (limit to first 10 to avoid spam)
      local count = math.min(10, #FileManager.instance.file_dialog_added_buttons)
      for i = 1, count do
        local entry = FileManager.instance.file_dialog_added_buttons[i]
        local name = ""
        if type(entry) == "table" and entry.name then
          name = entry.name
        elseif type(entry) == "function" then
          name = "function"
        else
          name = "unknown"
        end
        logger.info("KOAssistant: Instance button generator " .. i .. ": " .. name)
      end
    end

    -- Check static buttons
    if FileManager.file_dialog_added_buttons then
      logger.info("KOAssistant: FileManager.file_dialog_added_buttons (static) has " ..
                  #FileManager.file_dialog_added_buttons .. " entries")

      -- List all button generators for debugging
      for i, entry in ipairs(FileManager.file_dialog_added_buttons) do
        local name = ""
        if type(entry) == "table" and entry.name then
          name = entry.name
        elseif type(entry) == "function" then
          -- Try to identify our functions
          local info = debug.getinfo(entry)
          if info and info.source and info.source:find("koassistant.koplugin") then
            name = "koassistant_function"
          else
            name = "function"
          end
        else
          name = tostring(type(entry))
        end
        logger.info("KOAssistant: Static button generator " .. i .. ": " .. name)
      end
    end

    -- Note: Cannot check FileManagerHistory/Collection here due to circular dependency
    -- They will be checked when they're actually created
    logger.info("KOAssistant: Button registration complete. History/Collection will see buttons when created.")
  end
end
