-- Run from the repository root with LuaJIT. No files, book, network or display needed.
package.path = "addons/plugins/koassistant.koplugin/?.lua;" .. package.path
local loaded = package.loaded
local function noop() end
local function identity(value) return value end
local function root() return "/profile" end
loaded.datastorage = { getDataDir = root, getSettingsDir = root }
loaded.logger = { info = noop, dbg = noop, warn = noop, err = noop }
loaded.koassistant_gettext = identity
loaded.koassistant_debug_utils = { truncate = identity }
loaded["libs/libkoreader-lfs"] = { attributes = function(path)
    if path == "book" or path:match("/koassistant_settings%.lua$") or path:match("/koassistant_chats%.json$") then return "file" end
end }
loaded["ffi/sha2"] = { md5 = identity }
loaded["ffi/util"] = { template = identity }
loaded.device = { screen = {} }
for _, name in ipairs({
    "koassistant_file_storage", "luasettings", "util", "json", "dump", "model_constraints",
    "koassistant_ui.action_grid", "koassistant_ui.chat_actions", "koassistant_constants",
    "ui/widget/menu", "ui/widget/buttondialog", "ui/widget/inputdialog", "ui/widget/confirmbox",
}) do
    loaded[name] = {}
end

local function queryHistory()
    local History = require("koassistant_chat_history_manager")
    local function chat(id, timestamp, tag, domain)
        return { id = id, timestamp = timestamp, tags = { tag }, domain = domain, messages = { {} } }
    end
    local book = chat("b", 20, "two")
    local general = chat("g", 30, "one", "notes")
    local multi = chat("m", 10, "one", "notes")
    multi.starred = true
    book.starred = true
    local empty = { tags = { "empty" }, starred = true, messages = {}, timestamp = 40 }
    loaded.docsettings = { open = function(_, path)
        assert(path == "book")
        return { readSetting = function(_, key)
            assert(key == "koassistant_chats")
            return { b = book, e = empty }
        end }
    end }
    local manager = setmetatable({
        useDocSettingsStorage = function() return true end,
        getGeneralChats = function() return { general } end,
        getMultiBookChats = function() return { multi } end,
        getChatIndex = function() return { book = {}, missing = {} } end,
    }, { __index = History })
    local recent, path = manager:getMostRecentChat()
    assert(recent == general and path == "__GENERAL_CHATS__")
    assert(table.concat(manager:getAllTags(), ",") == "empty,one,two")
    local counts = manager:getTagChatCounts()
    assert(counts.empty == nil and counts.one == 2 and counts.two == 1)
    local matches = manager:getChatsByTag("one")
    assert(matches[1].chat == general and matches[2].document_path == "__MULTI_BOOK_CHATS__")
    local domains = manager:getDomainChatCounts()
    assert(domains.untagged == 1 and domains.notes == 2)
    assert(manager:getStarredChatCount() == 2 and manager:getStarredChats()[1].chat == book)
end

local function scopes()
    local cache = require("koassistant_action_cache")
    local prefix = cache.getSectionPrefix("xray")
    local doc = { getPageFromXPointer = function(_, value) return tonumber(value) end }
    local outer = { data = { scope_start_page = 1, scope_end_page = 12, timestamp = 20 } }
    local exact = { data = { scope_start_xpointer = "3", scope_end_xpointer = "7", timestamp = 10 } }
    local original = cache.getSections
    cache.getSections = function(path, key)
        assert(path == "book" and key == "_xray_section:")
        return { outer, exact }
    end
    assert(cache.findBestSectionForScope("book", doc, prefix, 3, 6) == exact)
    assert(cache.findBestSectionForScope("book", doc, prefix, 3, 7) == outer)
    cache.getSections = original
end

local function restore(recovery_error)
    local Backup = require("koassistant_backup_manager")
    local data = { version = "1.0", notes = 'One "two"\n', list = { 12, false } }
    local result = Backup:_decodeJSON(Backup:_encodeJSON(data))
    assert(result.version == data.version and result.notes == data.notes and result.list[2] == false)
    local trace = {}
    local function mark(value) table.insert(trace, value) end
    local backup = setmetatable({
        _acquireLock = function() mark("lock") return true end,
        _releaseLock = function() mark("release") end,
        validateBackup = function(_, path)
            mark(path)
            return { valid = true, manifest = { contents = { chats = true } } }
        end,
        createRestorePoint = function() return { success = true, backup_path = "rollback" } end,
        _extractArchive = function() return true end,
        _removeTempDir = function() mark("clean") end,
        restoreChatsFromJSON = function()
            mark("failed")
            return false, "full", {}, recovery_error
        end,
    }, { __index = Backup })
    local report = backup:restoreBackup("archive", { restore_chats = true })
    assert(not report.success and report.rolled_back == (recovery_error == nil))
    assert(report.rollback_error == recovery_error)
    assert(table.concat(trace, ",") == "lock,archive,failed,clean,rollback,clean,release")
end

-- Replacing features keeps local credentials unless the user and the manifest
-- both opt in. Merging imports individual providers without dropping local ones.
local function restoreSettings(merge, consent, included)
    local original = { features = { api_keys = { local_only = "local" }, keep = true } }
    local archive = { features = { api_keys = { extra = "remote" }, theme = "paper" } }
    local destination = "/profile/koassistant_settings.lua"
    local written
    function loaded.luasettings:open(path)
        local data = path == destination and original or archive
        return {
            data = data,
            readSetting = function(_, key) return data[key] end,
            saveSetting = function(_, key, value) data[key] = value end,
        }
    end
    loaded.koassistant_file_storage.writeTable = function(path, data)
        assert(path == destination)
        written = data
        return true
    end
    local backup = setmetatable({
        _acquireLock = function() return true end,
        _releaseLock = noop,
        _extractArchive = function() return true end,
        _removeTempDir = noop,
        validateBackup = function()
            return { valid = true, manifest = { contents = { settings = true, api_keys = included } } }
        end,
    }, { __index = require("koassistant_backup_manager") })
    local report = backup:restoreBackup("archive", {
        skip_restore_point = true, merge_mode = merge, restore_api_keys = consent,
    })
    assert(report.success and written.features.theme == "paper")
    local keys = written.features.api_keys
    assert(keys.extra == (consent and included and "remote" or nil))
    assert(keys.local_only == ((merge or not consent or not included) and "local" or nil))
    assert(written.features.keep == (merge or nil))
end

local pending, shown
local widget = { new = function(_, args) return args end }
loaded["ui/widget/infomessage"] = widget
loaded["ui/widget/notification"] = widget
loaded["ui/uimanager"] = {
    show = function(_, window) shown = window end,
    close = function(_, window) window.closed = true end,
    nextTick = function(_, fn) fn() end,
}
loaded["koassistant_ui.action_menu"] = { titledDialog = identity }
loaded.koassistant_chatgptviewer = widget
loaded.koassistant_config_helper = { buildDebugInfo = function() return { provider = "demo" } end }
loaded.koassistant_gpt_query = {
    query = function(messages, _, done)
        assert(not pending and #messages == 4 and messages[4].content == "next")
        pending = done
        return "stream"
    end,
    isStreamingInProgress = function(result) return result == "stream" end,
}

local function continueChat(browser)
    local path = "__MULTI_BOOK_CHATS__"
    local chat = {
        id = "saved", title = "Initial", timestamp = 10, used_cache = true, cached_progress = "25%",
        metadata = { books_info = { "First", "Second" } },
        messages = {
            { role = "system", content = "system" },
            { role = "user", content = "hello" },
            { role = "assistant", content = "answer" },
        },
    }
    local saved
    local manager = {
        getChatById = function(_, p, id) assert(p == path and id == chat.id) return chat end,
        useDocSettingsStorage = function() return true end,
        setLastOpenedChat = function(_, p, id) assert(p == path and id == chat.id) end,
        saveMultiBookChat = function(_, data) saved = data return data.id end,
    }
    local config = { features = { show_debug_in_chat = true, debug_display_level = "full" } }
    browser:showChatOptions(nil, path, { id = chat.id }, manager, config)
    local options = shown
    options.buttons[1][1].callback()
    assert(options.closed and shown == browser.current_chat_viewer and shown.text:find("25%", 1, true))
    assert(config.features.books_info == chat.metadata.books_info)
    local viewer = shown
    viewer._recreate_func({ reply_draft = "draft", scroll_ratio = 0.5 })
    assert(viewer.closed and shown.reply_draft == "draft" and shown._initial_scroll_ratio == 0.5)
    viewer = shown
    viewer:onAskQuestion("next")
    viewer:onAskQuestion("next")
    pending(true, "")
    pending = nil
    assert(not saved and #viewer.original_history:getMessages() == 3)
    chat.title = "Renamed"
    -- A retry must use the active transport even if the viewer is already open.
    local previous, calls = loaded.koassistant_gpt_query.query, 0
    loaded.koassistant_gpt_query.query = function(...)
        calls = calls + 1
        return previous(...)
    end
    viewer:onAskQuestion("next")
    loaded.koassistant_gpt_query.query = previous
    assert(calls == 1 and pending)
    pending(true, "new answer")
    pending = nil
    assert(saved.title == "Renamed" and #saved.messages == 5 and #chat.messages == 3)
    assert(shown.text:find("new answer", 1, true) and shown.text:find("provider=demo", 1, true))
    browser:closeAllDialogs()
    assert(shown.closed and not browser.current_chat_viewer)
end

queryHistory()
scopes()
restore()
restore("chat recovery failed")
for _, merge in ipairs({ true, false }) do
    restoreSettings(merge, true, true)
    restoreSettings(merge, false, true)
    restoreSettings(merge, true, false)
end
local original = require("koassistant_chat_history_dialog")
continueChat(original)
loaded.koassistant_chat_history_dialog = nil
local reopened = require("koassistant_chat_history_dialog")
assert(reopened ~= original and reopened.confirmBulkDelete)
continueChat(reopened)
print("KOAssistant storage: history, X-Ray scope, restore, reply retry and plugin recreation passed")
