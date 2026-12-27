local MessageHistory = {}

-- Message roles
MessageHistory.ROLES = {
    SYSTEM = "system",
    USER = "user",
    ASSISTANT = "assistant"
}

function MessageHistory:new(system_prompt, prompt_action)
    local history = {
        messages = {},
        model = nil,  -- Will be set after first response
        chat_id = nil, -- Chat ID for existing chats
        prompt_action = prompt_action, -- Store the action/prompt type for naming
        launch_context = nil, -- For general chats launched from within a book
        created_at = os.time(), -- When this chat session began
    }

    if system_prompt then
        table.insert(history.messages, {
            role = self.ROLES.SYSTEM,
            content = system_prompt
        })
    end

    setmetatable(history, self)
    self.__index = self
    return history
end

local Sources = require("koassistant_book_sources")

function MessageHistory:addUserMessage(content, is_context, display_content, sources)
    table.insert(self.messages, {
        role = self.ROLES.USER,
        content = content,
        is_context = is_context or false,
        display_content = display_content,
        book_sources = Sources.ranges(content, sources),
    })
    return #self.messages
end

function MessageHistory:addAssistantMessage(content, model, reasoning, debug_info, web_search_used)
    local message = {
        role = self.ROLES.ASSISTANT,
        content = content
    }
    -- Store reasoning if provided (for models with visible thinking)
    if reasoning then
        message.reasoning = reasoning
    end
    -- Store web search indicator if search was used
    if web_search_used then
        message.web_search_used = true
    end
    -- Store debug info for accurate historical display (NOT exported with chat)
    if debug_info then
        message._debug_info = debug_info
    end
    table.insert(self.messages, message)
    if model then
        self.model = model
    end
    return #self.messages
end

function MessageHistory:getMessages()
    return self.messages
end

function MessageHistory:getBookSourceKinds()
    return Sources.kinds(self.messages, self.ROLES.USER)
end

function MessageHistory:getBookSources()
    return Sources.preview(self.messages, self.ROLES.USER)
end

function MessageHistory:getLastMessage()
    if #self.messages > 0 then
        return self.messages[#self.messages]
    end
    return nil
end

function MessageHistory:getModel()
    return self.model
end

-- Count user messages (for determining if this is a multi-turn conversation)
-- Returns the number of user messages, excluding system messages
function MessageHistory:getUserTurnCount()
    local count = 0
    for _idx, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.USER then
            count = count + 1
        end
    end
    return count
end

-- Count assistant messages (responses) for scroll behavior
-- Returns the number of AI responses, used to determine if this is a follow-up
function MessageHistory:getAssistantTurnCount()
    local count = 0
    for _idx, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.ASSISTANT then
            count = count + 1
        end
    end
    return count
end

-- Estimate total tokens in conversation (messages + system prompt)
-- Uses rough heuristic: 1 token ≈ 4 characters
-- @param system_text string Optional system prompt text to include
-- @return number Estimated token count
function MessageHistory:estimateTokens(system_text)
    local total_chars = 0
    for _idx, msg in ipairs(self.messages) do
        if msg.content then
            total_chars = total_chars + #msg.content
        end
    end
    if system_text then
        total_chars = total_chars + #system_text
    end
    return math.floor(total_chars / 4)
end

-- Get all reasoning content from assistant messages (for "View Reasoning" feature)
-- Returns array of { index, reasoning, has_content } for messages with reasoning
function MessageHistory:getReasoningEntries()
    local entries = {}
    local msg_num = 0

    for i, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.ASSISTANT and not msg.is_context then
            msg_num = msg_num + 1
            if msg.reasoning then
                local entry = {
                    index = i,
                    msg_num = msg_num,
                    has_content = type(msg.reasoning) == "string",
                    reasoning = msg.reasoning,
                }
                -- For OpenAI requested reasoning
                if type(msg.reasoning) == "table" and msg.reasoning._requested then
                    entry.requested_only = true
                    entry.effort = msg.reasoning.effort
                end
                table.insert(entries, entry)
            end
        end
    end

    return entries
end

function MessageHistory:clear()
    -- Keep system message if it exists
    if self.messages[1] and self.messages[1].role == self.ROLES.SYSTEM then
        self.messages = {self.messages[1]}
    else
        self.messages = {}
    end
    return self
end

local Titles = require("koassistant.storage.messages.titles")
MessageHistory.getSuggestedTitle = Titles.getSuggestedTitle
MessageHistory.getPinTitle = Titles.getPinTitle

local Saved = require("koassistant.storage.messages.saved")
MessageHistory.fromSavedMessages = Saved.fromSavedMessages

local Display = require("koassistant.storage.messages.display")
MessageHistory.createResultText = Display.createResultText
MessageHistory.createTranslateViewText = Display.createTranslateViewText

return MessageHistory
