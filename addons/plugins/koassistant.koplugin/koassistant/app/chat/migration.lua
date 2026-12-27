local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local lfs = require("libs/libkoreader-lfs")
local T = require("ffi/util").template
local logger = require("logger")

local migrate = require("koassistant.app.chat.legacy_files")

local function showResults(stats)
  -- Show results
  local result_text
  if stats.failed > 0 then
    -- Migration failed, will retry
    result_text = T(_([[KOAssistant: Migration Incomplete

✓ Migrated: %1 chats
⊗ Skipped: %2 chats (documents no longer exist)
✗ Failed: %3 chats

Migration will be retried on next startup.
Check the console for detailed error messages.]]),
      stats.migrated,
      stats.skipped,
      stats.failed
    )
    result_text = result_text .. "\n\n" .. _("Failed documents:") .. "\n"
    for _idx, error_info in ipairs(stats.errors) do
      result_text = result_text .. string.format("• %s (%d chats)\n  Error: %s\n",
        error_info.document, error_info.count, error_info.error)
    end
  else
    -- Migration succeeded
    result_text = T(_([[KOAssistant: Migration Complete

✓ Migrated: %1 chats
⊗ Skipped: %2 chats (documents no longer exist)

Old chat files backed up to:
koassistant_chats.backup/]]),
      stats.migrated,
      stats.skipped
    )
  end

  UIManager:show(InfoMessage:new{
    text = result_text,
    timeout = 10,
  })

  logger.info("Chat migration complete - migrated: " .. stats.migrated ..
              ", skipped: " .. stats.skipped .. ", failed: " .. stats.failed)
end

-- Migrate chats from hash directories to DocSettings
local function runChatMigration(progress)
  local ChatHistoryManager = require("koassistant_chat_history_manager")

  -- Track progress
  local stats = {
    total_chats = 0,
    migrated = 0,
    failed = 0,
    skipped = 0,
    errors = {},
  }

  UIManager:show(progress)

  -- Scan old directory structure
  local old_dir = ChatHistoryManager.CHAT_DIR
  if not lfs.attributes(old_dir, "mode") then
    -- No old chats to migrate
    G_reader_settings:saveSetting("chat_storage_version", 2)
    G_reader_settings:delSetting("chat_migration_in_progress")
    G_reader_settings:flush()
    UIManager:close(progress)
    UIManager:show(InfoMessage:new{
      text = _("No old chats found to migrate"),
      timeout = 3,
    })
    return
  end

  migrate(ChatHistoryManager, old_dir, stats)
  UIManager:close(progress)
  showResults(stats)
end

return runChatMigration
