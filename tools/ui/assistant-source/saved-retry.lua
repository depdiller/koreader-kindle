local controls = ...
local UIManager = controls.UIManager
local close = controls.close

return function(reader, history, replaceQuery)
    local browser = setmetatable({}, { __index = require("koassistant_chat_history_dialog") })
    local chat = { id = "saved-retry", timestamp = os.time(), messages = history:getMessages() }
    local manager = {
        getChatById = function() return chat end,
        setLastOpenedChat = function() end,
    }
    browser:continueChat(reader, reader.document.file, chat, manager, { features = {
        auto_save_chats = false, auto_save_all_chats = false,
    } })
    local owner = assert(browser.current_chat_viewer)
    local requests = 0
    local expected_messages = #chat.messages + 1
    local restore = replaceQuery(function(messages, _, callback)
        requests = requests + 1
        assert(#messages == expected_messages, "A failed saved-chat question persisted into the next request")
        assert(messages[#messages].content == (requests == 1 and "First question" or "Retry question"))
        if requests == 1 then
            callback(false, nil, "Fixture error")
        else
            callback(true, "Answer after retry.")
        end
    end)
    local function ask(question)
        local next_tick, submit = UIManager.nextTick
        UIManager.nextTick = function(_, callback) submit = callback end
        local ok, err = pcall(owner.onAskQuestion, owner, question)
        UIManager.nextTick = next_tick
        assert(ok, err)
        local loading = UIManager:getTopmostVisibleWidget()
        assert(submit, "The saved chat did not schedule its question")()
        close(loading)
    end
    local ok, err = xpcall(function()
        ask("First question")
        assert(browser.current_chat_viewer == owner and #owner.original_history:getMessages() == #chat.messages)
        local error_message = UIManager:getTopmostVisibleWidget()
        assert(error_message ~= owner)
        close(error_message)
        ask("Retry question")
        local replied = assert(browser.current_chat_viewer)
        assert(requests == 2 and replied ~= owner)
        assert(#replied.original_history:getMessages() == expected_messages + 1)
        close(replied)
    end, debug.traceback)
    restore()
    assert(ok, err)
end
