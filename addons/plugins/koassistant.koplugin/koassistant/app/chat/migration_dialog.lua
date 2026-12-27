local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local logger = require("logger")

return function(AskGPT)
  local runChatMigration = require("koassistant.app.chat.migration")

  -- Guard reentrant migrations within this plugin class. Always release on error for retry.
  local chat_migration_running = false

  -- Check if chat history migration is needed
  function AskGPT:checkChatMigrationStatus()
    if chat_migration_running then return end
    local version = G_reader_settings:readSetting("chat_storage_version", 1)
    local interrupted = G_reader_settings:readSetting("chat_migration_in_progress")

    if version < 2 then
      if interrupted then logger.info("Found an interrupted v1 chat migration") end
      -- Check if we have any actual old chats to migrate (not just empty directory)
      local ChatHistoryManager = require("koassistant_chat_history_manager")

      if ChatHistoryManager:hasV1Chats() then
        logger.info("Chat storage needs migration from v1 to v2")
        self:showMigrationDialog()
      else
        -- No old chats to migrate, just mark as v2
        logger.info("No old chats found, marking storage as v2")
        G_reader_settings:saveSetting("chat_storage_version", 2)
        G_reader_settings:delSetting("chat_migration_in_progress")
        G_reader_settings:flush()
      end
    elseif interrupted then
      G_reader_settings:delSetting("chat_migration_in_progress")
      G_reader_settings:flush()
    end
  end

  -- Show migration dialog to user
  function AskGPT:showMigrationDialog()
    local ConfirmBox = require("ui/widget/confirmbox")
    local confirm = ConfirmBox:new{
      text = _([[KOAssistant: Chat Storage Upgrade

The KOAssistant plugin needs to upgrade its chat history storage to fix an issue where chats were lost when files were moved.

This will migrate all existing chats to the new system. The process may take a few minutes for large libraries.

Old chat files will be backed up to koassistant_chats.backup/]]),
      ok_text = _("Migrate Now"),
      cancel_text = _("Later"),
      ok_callback = function()
        self:migrateChatsToDocSettings()
      end,
      cancel_callback = function()
        logger.info("User postponed chat migration")
      end,
    }
    UIManager:show(confirm)
  end

  function AskGPT:migrateChatsToDocSettings()
    if chat_migration_running or G_reader_settings:readSetting("chat_storage_version", 1) >= 2 then return end
    local progress = InfoMessage:new{
      text = _("KOAssistant: Migrating chat history..."),
    }
    chat_migration_running = true
    local ok, err = pcall(runChatMigration, progress)
    chat_migration_running = false
    if not ok then
      UIManager:close(progress)
      logger.warn("Chat migration interrupted:", err)
      UIManager:show(InfoMessage:new{
        text = _("Unable to save chat history."),
        timeout = 5,
      })
    end
  end
end
