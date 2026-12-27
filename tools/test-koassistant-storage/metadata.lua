local History = require("koassistant_chat_history_manager")
local LuaSettings = require("luasettings")

local context = ...
local app_directory = context.app_directory
local attributes = context.attributes
local chat = context.chat
local doc_directory = context.doc_directory
local doc_settings = context.doc_settings
local injectFailure = context.injectFailure
local modification_times = context.modification_times
local open_file = context.open_file
local read = context.read
local staged = context.staged
local util = context.util

local general = History.GENERAL_CHAT_FILE
local before = read(general)
injectFailure(staged(general), "write")
assert(not History:saveGeneralChat(chat("b")))
assert(not History:updateGeneralChat("a", { starred = true }))
io.open = open_file
assert(read(general) == before and not attributes(general .. ".koassistant-tmp"))
assert(History:saveGeneralChat(chat("b")) == "b")
assert(History:deleteGeneralChat("a") and not History:getGeneralChatById("a"))

-- Run the real DocSettings:flush, including its alternate location fallback.
assert(History:saveChatToDocSettings(nil, chat("a")) == "a")
local metadata_file = doc_directory .. "/metadata.epub.lua"
local metadata_write, backup = util.writeToFile, LuaSettings.backup
local metadata_before = read(metadata_file)
injectFailure(function(path) return path:find("metadata.epub.lua.koassistant-tmp", 1, true) end, "close")
assert(not History:saveChatToDocSettings(nil, chat("b")))
io.open = open_file
assert(read(metadata_file) == metadata_before and dofile(metadata_file).annotations[1] == "saved annotation")
assert(doc_settings.data.koassistant_chats.a and not doc_settings.data.koassistant_chats.b)
assert(util.writeToFile == metadata_write and LuaSettings.backup == backup)
assert(not attributes(metadata_file .. ".koassistant-tmp"))

-- The 60-second backup policy keeps the prior good metadata readable.
local metadata_backup = metadata_file .. ".old"
modification_times[metadata_file] = os.time() - 61
assert(History:saveChatToDocSettings(nil, chat("b")) == "b")
assert(read(metadata_backup) == metadata_before)
assert(dofile(metadata_file).koassistant_chats.b)
metadata_before = read(metadata_file)
local backup_before = read(metadata_backup)
injectFailure(function(path)
    return path == metadata_backup .. ".koassistant-tmp"
        or path == app_directory .. "/metadata.epub.lua.koassistant-tmp"
end, "write")
assert(not History:saveChatToDocSettings(nil, chat("c")))
io.open = open_file
assert(read(metadata_file) == metadata_before and read(metadata_backup) == backup_before)

local original_id = "1706889600_847291"
local existing_chat = chat(original_id)
local legacy_chat = chat(original_id)
legacy_chat.messages[1].content = "Legacy conversation"
local another_legacy_chat = chat(original_id)
another_legacy_chat.messages[1].content = "Different legacy conversation"
local chat_without_collision = chat("1706889600_847292")
assert(History:saveMultiBookChat(existing_chat) == original_id)
assert(History:importLegacyChats("__MULTI_BOOK_CHATS__", { legacy_chat, another_legacy_chat, chat_without_collision }))
assert(History:importLegacyChats("__MULTI_BOOK_CHATS__", { chat_without_collision, another_legacy_chat, legacy_chat }))
assert(History:getMultiBookChatById(original_id).messages[1].content == original_id)
local remapped_chat = History:getMultiBookChatById(original_id .. "_v1_1")
assert(remapped_chat.id == original_id .. "_v1_1" and remapped_chat.messages[1].content == "Legacy conversation")
assert(History:getMultiBookChatById(original_id .. "_v1_2").messages[1].content == "Different legacy conversation")
assert(not History:getMultiBookChatById(original_id .. "_v1_3"))
assert(History:getMultiBookChatById(chat_without_collision.id))

return general, metadata_file
