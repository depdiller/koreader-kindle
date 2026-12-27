local _ = require("koassistant_gettext")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local function scan(ChatHistoryManager, old_dir, stats)
  -- Group chats by document_path
  local chats_by_document = {}

  for doc_hash in lfs.dir(old_dir) do
    if doc_hash ~= "." and doc_hash ~= ".." then
      local doc_dir = old_dir .. "/" .. doc_hash
      if lfs.attributes(doc_dir, "mode") == "directory" then
        -- Read all chats in this directory
        for filename in lfs.dir(doc_dir) do
          if filename:match("%.lua$") and not filename:match("%.old$") then
            local chat_path = doc_dir .. "/" .. filename
            local chat = ChatHistoryManager:loadChat(chat_path)

            if chat and chat.document_path then
              stats.total_chats = stats.total_chats + 1

              -- Group by document path
              local doc_path = chat.document_path
              if not chats_by_document[doc_path] then
                chats_by_document[doc_path] = {}
              end
              table.insert(chats_by_document[doc_path], chat)
            end
          end
        end
      end
    end
  end

  logger.info("Found " .. stats.total_chats .. " chats to migrate")
  return chats_by_document
end

local function import(ChatHistoryManager, chats_by_document, stats)
  -- Migrate each document's chats
  for doc_path, chats in pairs(chats_by_document) do
    local success, err = pcall(function()
      if doc_path == "__GENERAL_CHATS__" or doc_path == "__MULTI_BOOK_CHATS__"
          or lfs.attributes(doc_path, "mode") then
        local saved, write_err = ChatHistoryManager:importLegacyChats(doc_path, chats)
        if not saved then error(write_err or _("Unable to save chat history.")) end
        stats.migrated = stats.migrated + #chats
      else
        stats.skipped = stats.skipped + #chats
        logger.info("Skipped " .. #chats .. " chats for missing document: " .. doc_path)
      end
    end)

    if not success then
      stats.failed = stats.failed + #chats
      table.insert(stats.errors, {
        document = doc_path,
        error = tostring(err),
        count = #chats,
      })
      logger.warn("Failed to migrate chats for " .. doc_path .. ": " .. tostring(err))
    end
  end
end

local function complete(old_dir, stats)
  -- Only backup old directory and mark complete if migration succeeded
  if stats.failed == 0 then
    -- Backup old directory
    local backup_dir = old_dir .. ".backup"
    -- Remove any existing backup first
    if lfs.attributes(backup_dir, "mode") then
      logger.info("Removing existing backup directory")
      os.execute('rm -rf "' .. backup_dir .. '"')
    end
    local rename_ok, rename_err = os.rename(old_dir, backup_dir)
    if not rename_ok then
      logger.warn("Failed to backup old directory: " .. tostring(rename_err))
      -- Don't mark as complete if we couldn't even backup
      stats.failed = 1  -- Force retry
    else
      -- Mark migration complete only after successful backup
      -- v2 = chats stored in metadata.lua for automatic move tracking
      G_reader_settings:saveSetting("chat_storage_version", 2)
      logger.info("Migration successful, marked as v2 storage (metadata.lua)")
    end
  else
    logger.warn("Migration had " .. stats.failed .. " failures, keeping v1 storage for retry")
  end

  -- Clear any interruption marker left by an earlier release.
  G_reader_settings:delSetting("chat_migration_in_progress")
  G_reader_settings:flush()
end

return function(ChatHistoryManager, old_dir, stats)
  local grouped = scan(ChatHistoryManager, old_dir, stats)
  import(ChatHistoryManager, grouped, stats)
  complete(old_dir, stats)
end
