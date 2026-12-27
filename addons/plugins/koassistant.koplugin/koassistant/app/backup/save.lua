local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template

return function(AskGPT)
  -- Perform backup (internal helper)
  function AskGPT:_performBackup(backup_manager, options)
    local InfoMessage = require("ui/widget/infomessage")

    -- Show progress message
    local progress_msg = InfoMessage:new{
      text = _("Creating backup...\n\nThis may take a moment."),
    }
    UIManager:show(progress_msg)
    UIManager:forceRePaint()

    -- Perform backup
    local result = backup_manager:createBackup(options)

    UIManager:close(progress_msg)

    if result.success then
      -- Show success message
      local success_text = T(_("Backup created successfully!\n\nLocation: %1\n\nSize: %2"),
        result.backup_name,
        backup_manager:_formatSize(result.size))

      -- Add what was included
      local included = {}
      if options.include_settings then
        table.insert(included, _("Settings"))
      end
      if options.include_api_keys then
        table.insert(included, _("API Keys"))
      end
      if options.include_configs then
        table.insert(included, _("Config Files"))
      end
      if options.include_content then
        -- Show count of domains and behaviors
        local content_parts = {}
        if result.counts.domains and result.counts.domains > 0 then
          table.insert(content_parts, T(_("%1 domains"), result.counts.domains))
        else
          table.insert(content_parts, _("0 domains"))
        end
        if result.counts.behaviors and result.counts.behaviors > 0 then
          table.insert(content_parts, T(_("%1 behaviors"), result.counts.behaviors))
        else
          table.insert(content_parts, _("0 behaviors"))
        end
        table.insert(included, table.concat(content_parts, ", "))
      end
      if options.include_chats then
        if result.counts.chats and result.counts.chats > 0 then
          table.insert(included, T(_("%1 chats"), result.counts.chats))
        else
          table.insert(included, _("0 chats"))
        end
      end

      if #included > 0 then
        success_text = success_text .. "\n\n" .. _("Included:") .. "\n• " .. table.concat(included, "\n• ")
      end

      UIManager:show(InfoMessage:new{
        text = success_text,
        timeout = 10,
      })
    else
      -- Show error message
      UIManager:show(InfoMessage:new{
        text = T(_("Backup failed:\n\n%1"), result.error or _("Unknown error")),
        timeout = 5,
      })
    end
  end
end
