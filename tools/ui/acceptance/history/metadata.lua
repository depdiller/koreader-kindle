local controls = ...
local UI = controls.UI
local DocSettings = controls.DocSettings
local top = controls.top
local tap = controls.tap
local button = controls.button
local bounds = controls.bounds
local replace = controls.replace
local book = controls.book
local clear = controls.clear
local fixedCallback = controls.fixedCallback
local metadata = controls.metadata

return function(reader, probe, repair)
    local list = "assistant.history/history-detail-save-reopen-and-rename"
    local bulk = "assistant.history/history-bulk-delete-and-retry"
    local Browser = require("koassistant_chat_history_dialog")
    local History = require("koassistant_chat_history_manager"):new()
    local actions = require("koassistant_ui.chat_actions")
    local path = book("North")
    local config = {features = {}}
    G_reader_settings:saveSetting("chat_storage_version", 2)
    G_reader_settings:saveSetting("koassistant_chat_index", {})
    local function open(file)
        Browser:showChatHistoryBrowser(reader, file, History, config)
        return top()
    end
    local empty = open()
    assert(empty.text == "No saved chats found")
    probe(list, "history-empty", empty.text)
    UI:close(empty)
    for i, tag in ipairs({"north", "south"}) do
        assert(History:saveChatToDocSettings(nil, {
            document_path = path, id = tag, title = tag, timestamp = 1700000000 + i,
            model = "local", book_title = "North", tags = {tag},
            messages = {{role = "assistant", content = "A stored answer"}},
        }))
    end
    local menu = open(path)
    assert(#menu.item_table == 2 and menu.item_table[1].text:find("south"))
    probe(list, "history-list", menu.item_table[1].text)
    local function failure(action)
        local flush, hits = DocSettings.flush, 0
        replace(DocSettings, "flush", function(self, ...)
            if self.data.doc_path == path then hits = hits + 1 return nil end
            return flush(self, ...)
        end, action)
        assert(hits == 1, hits)
    end
    local function errorShot(label, expected)
        local notice = top()
        assert(notice.text == expected, tostring(notice.text))
        probe(metadata, label, notice.text)
        UI:close(notice)
    end
    failure(function() actions.toggleStar(path, "north", History) end)
    errorShot("history-star-error", "Failed to star chat")
    assert(History:starChat(path, "north"))
    failure(function() actions.toggleStar(path, "north", History) end)
    errorShot("history-unstar-error", "Failed to unstar chat")
    assert(actions.getStarState(path, "north", History))
    local fixed = fixedCallback("chat_actions.lua:74", "number", function()
        actions.showTags(nil, path, "north", History)
    end, repair, "existing-tag")
    if fixed then
        local tags = top()
        assert(tags.title == "Manage Tags")
        tap(button(tags, "#south"))
        local saved = History:getChatById(path, "north").tags
        assert(#saved == 2 and (saved[1] == "south" or saved[2] == "south"))
        repair("existing-tag", "south saved")
        clear(menu)
        assert(History:removeTagFromChat(path, "north", "south"))
    end
    assert(History:removeTagFromChat(path, "south", "south"))
    clear(menu)
    probe(metadata, "history-existing-tag", table.concat(History:getChatById(path, "north").tags))
    actions.showTags(nil, path, "north", History)
    for _, case in ipairs({{"#south","add"}, {"#north ✕","remove"}}) do
        local tags = top()
        assert(tags.title == "Manage Tags")
        local target
        if case[2] == "add" then
            tap(button(tags, "+ Add new tag"))
            for window in UI:topdown_widgets_iter() do
                if window.title == "New Tag" then
                    window:setInputText("south", true)
                    UI:forceRePaint()
                    target = button(window, "Add")
                    break
                end
            end
        else
            target = button(tags, case[1])
        end
        failure(function() tap(assert(target)) end)
        errorShot("history-tag-" .. case[2], "Failed to " .. case[2] .. " tag")
        assert(table.concat(History:getChatById(path, "north").tags) == "north")
    end
    clear(menu)
    Browser:closeAllDialogs()
    Browser:showChatsByTagBrowser(reader, History, config)
    local tags = top()
    assert(#tags.item_table == 1)
    probe(list, "history-tags", tags.item_table[1].text)
    tap(tags.item_group[1])
    local results = top()
    assert(#results.item_table == 1)
    probe(list, "history-tag-results", results.item_table[1].text)
    Browser:closeAllDialogs()

    Browser:showChatsByDomainBrowser(reader, History, config)
    local domains = top()
    assert(#domains.item_table == 1 and domains.item_table[1].text == "Untagged")
    probe(list, "history-domains", domains.item_table[1].mandatory)
    local untagged = tap(domains.item_group[1])
    assert(#untagged.item_table == 2)
    probe(list, "history-domain-results", untagged.item_table[1].text)
    Browser:closeAllDialogs()

    local function confirmDelete(file, name, choice)
        local current = open(file)
        local dialog = tap(current.title_bar.left_button)
        local confirm = tap(button(dialog, file and "Delete all chats for this book" or "Delete all chats"))
        assert(getmetatable(confirm) == require("ui/widget/confirmbox"))
        local grid = confirm.movable[1][1][3]
        probe(bulk, name, bounds(confirm) .. "/" .. bounds(button(grid, choice)))
        tap(button(grid, choice))
    end
    confirmDelete(path, "bulk-cancel", "Cancel")
    assert(History:getChatById(path, "south"))
    Browser:closeAllDialogs()
    for _, mode in ipairs({"book", "global"}) do
        if mode == "global" then
            assert(History:saveGeneralChat({document_path = "__GENERAL_CHATS__", id = "other", title = "Other",
                timestamp = 1700000003, messages = {{role = "assistant", content = "Answer"}}}))
        end
        failure(function() confirmDelete(mode == "book" and path or nil, "bulk-" .. mode, "Delete") end)
        local warning = top()
        assert(warning.icon == "notice-warning" and History:getChatById(path, "south"))
        probe(bulk, "bulk-error-" .. mode, bounds(warning))
        UI:close(warning)
        Browser:closeAllDialogs()
    end
    confirmDelete(nil, "bulk-retry", "Delete")
    assert(not History:getChatById(path, "north") and not next(History:getChatIndex()))
    probe(bulk, "bulk-success", bounds(top()))
    UI:close(top())
    local schema = require("koassistant_settings_schema")
    local settings = require("koassistant_ui.settings_manager")
    local node = schema
    for _, key in ipairs({"backup_and_reset", "reset_settings", "clear_chat_history"}) do
        local found
        for _, child in ipairs(node.items) do
            if child.id == key then found = child end
        end
        node = assert(found, key)
    end
    local reset = settings:createMenuItem(reader.koassistant, node, schema)
    assert(History:saveChatToDocSettings(nil, {document_path = path, id = "retry", title = "Retry",
        timestamp = 1700000000, messages = {{role = "assistant", content = "Retry"}}}))
    for _, mode in ipairs({"fail", "retry"}) do
        reset.callback()
        local confirm = top()
        assert(getmetatable(confirm) == require("ui/widget/confirmbox"))
        local ok = button(confirm.movable[1][1][3], "OK")
        probe(bulk, "bulk-settings-" .. mode, bounds(confirm) .. "/" .. bounds(ok))
        if mode == "fail" then
            failure(function() tap(ok) end)
            assert(top().icon == "notice-warning" and History:getChatById(path, "retry"))
        else
            tap(ok)
            assert(top().text == "One chat deleted." and not History:getChatById(path, "retry"))
        end
        probe(bulk, "bulk-settings-result-" .. mode, bounds(top()))
        UI:close(top())
    end
end
