-- Run from the repository root with luajit tools/test-assistant-compose-contract.lua.
-- Drive the real Send button and response dialog with simulated windows, storage and provider.
local root = "addons/plugins/koassistant.koplugin/"
local function empty() return {} end
local function noop() end
local function spec(_, opts) return opts end
local function sendButton(input)
    for _, row in ipairs(input.buttons) do
        for _, button in ipairs(row) do
            if button.id == "send" then return button end
        end
    end
    error("Send button missing")
end

local pending, queries, saves, notices = {}, {}, {}, {}
local partial
local reader = { document = { file = "A.epub" }, doc_props = { title = "Book", authors = "Writer" } }
local plugin = { action_service = {
    getInputActionObjects = empty, _getEligibleInputActionIds = empty,
    getAllPrompts = empty, getAllActions = empty,
} }
local ui = { unschedule = noop }
function ui:show(widget)
    widget.visible = true
    if widget.timeout then notices[#notices + 1] = widget.text end
end
function ui:close(widget)
    widget.visible = false
    if widget.onCloseWidget then widget:onCloseWidget() end
end
function ui:isWidgetShown(widget) return widget and widget.visible end
function ui:scheduleIn(_, fn) pending[#pending + 1] = fn end
function ui:nextTick(fn) self:scheduleIn(0, fn) end
local function tick()
    local batch = pending
    pending = {}
    for _, fn in ipairs(batch) do fn() end
end

local Input = { onCloseWidget = noop }
function Input:new(input)
    input.title_bar = { init = noop }
    input._input_widget = { _frame_textwidget = {}, resyncPos = noop }
    input.button_table = { getButtonById = function(_, id) assert(id == "send") return sendButton(input) end }
    function input:getInputText() return self.input end
    function input:onShowKeyboard() self.keyboard = true end
    function input:onCloseKeyboard() self.keyboard = false end
    function input:isKeyboardVisible() return self.keyboard end
    return input
end

local History = {}
function History:new() return setmetatable({ messages = {} }, { __index = self }) end
function History:getMessages() return self.messages end
function History:getModel() return "test-model" end
function History:getSuggestedTitle() return self.source_input end
function History:createResultText() return self.messages[2].content end
function History:addUserMessage(text, context, question, sources)
    self.messages[1] = { content = text, context = context, question = question, sources = sources }
end
function History:addAssistantMessage(text) self.messages[#self.messages + 1] = { content = text } end
local store = { useDocSettingsStorage = function() return false end }
function store:saveChat(path, title, history, metadata)
    saves[#saves + 1] = { path = path, title = title, history = history, metadata = metadata }
    return "id-" .. #saves
end

local modules = {
    ["ffi/util"] = { template = function(text, count) return (text:gsub("%%1", tostring(count))) end },
    ["apps/filemanager/filemanager"] = {},
    device = { screen = { getWidth = function() return 600 end } },
    ["ui/uimanager"] = ui, ["ui/widget/inputdialog"] = Input, ["ui/widget/infomessage"] = { new = spec },
    ["ui/font"] = { getFace = noop }, ["apps/reader/readerui"] = { instance = reader },
    logger = { info = noop, warn = noop }, koassistant_gettext = function(text) return text end,
    koassistant_constants = { getEmojiText = spec },
    ["koassistant_ui.action_menu"] = { close = noop }, ["koassistant_ui.reply_composer"] = { focusedButtons = function(rows) return rows end },
    koassistant_chatgptviewer = { new = spec, closeComposerOverlay = noop,
        showPartialResponse = function(text, options) partial = { text = text, options = options } end },
    koassistant_message_history = History, koassistant_chat_history_manager = { new = function() return store end },
    koassistant_config_helper = { getModelInfo = noop, buildDebugInfo = noop },
    koassistant_gpt_query = { query = function(messages, config, done)
        queries[#queries + 1] = { messages = messages, config = config, done = done }
    end },
}
modules["koassistant_ui.answer_windows"] = { shown = function(widget) return ui:isWidgetShown(widget) end }
local globals = {}
local env = setmetatable({ _G = globals, package = { loaded = modules }, dofile = empty,
    require = function(name)
        if modules[name] then return modules[name] end
        if name == "koassistant_compose" or name == "koassistant_chat_save"
                or name == "koassistant_request_owner" or name == "koassistant_request" then
            return dofile(root .. name .. ".lua")
        end
        return {}
    end,
}, { __index = _G })
local show = setfenv(assert(loadfile(root .. "koassistant_dialogs.lua")), env)().showChatGPTDialog
for i = 1, debug.getinfo(show, "u").nups do
    if debug.getupvalue(show, i) == "buildUnifiedRequestConfig" then debug.setupvalue(show, i, noop) end
end
local function open(focused, autosave)
    local features = { _focused_composer = focused, _hide_artifacts = true, auto_save_all_chats = autosave,
        _compose_include_nearby = true, _compose_nearby_text = "Before. After." }
    local input = show(reader, "passage", { features = features }, nil, plugin, nil, "question")
    input.original = features
    return input
end
local function send(input)
    local previous = #queries
    sendButton(input).callback()
    tick()
    assert(#queries == previous + 1)
    return queries[#queries]
end

local first = open(false, true)
local a = send(first)
local second = send(open(false, false))
second.done(true, "answer B")
local b = assert(globals.ActiveChatViewer)
assert(b.text == "answer B" and b.visible)
a.done(true, "late A")
tick()
assert(globals.ActiveChatViewer == b and b.visible and b.text == "answer B", "late A closed the newer conversation B")
assert(not first.original.chat_saved)
assert(#saves == 1 and saves[1].path == "A.epub" and saves[1].history.messages[2].content == "late A")
assert(saves[1].metadata.original_highlighted_text == "passage" and saves[1].title == "question")
a.done(true, "duplicate A")
tick()
assert(#saves == 1 and #saves[1].history.messages == 2 and not b.configuration.features.chat_saved)

-- B can also be opened from history without sending a second request.
local stale = send(open(false, true))
local other = { _message_history = {}, visible = true }
globals.ActiveChatViewer = other
stale.done(false, nil, "timeout", nil, nil, "partial")
assert(globals.ActiveChatViewer == other and other.visible and not partial and #notices == 0)

-- Opening a draft claims the screen before Send. Callbacks from a closed editor are harmless.
local old = open(false, false)
local waiting = send(old)
local draft = open(true, false)
waiting.done(true, "late A over draft")
old.title_bar.close_callback()
old:onCloseDialog()
assert(plugin.current_input_dialog == draft and draft.visible and globals.ActiveChatViewer == other)
ui:close(draft)

-- Document replacement, reader replacement and a change before the scheduled write.
local original = reader.document
local class = modules["apps/reader/readerui"]
for _, change in ipairs({ "document", "reader", "path", "before_save" }) do
    local old = send(open(false, true))
    local next_viewer = { visible = true }
    globals.ActiveChatViewer = next_viewer
    if change == "document" then reader.document = { file = "B.epub" }
    elseif change == "reader" then class.instance = { document = original }
    elseif change == "path" then original.file = "B.epub" end
    old.done(true, "belongs to A")
    if change == "before_save" then reader.document = { file = "B.epub" } end
    tick()
    assert(#saves == 1 and globals.ActiveChatViewer == next_viewer and next_viewer.visible, change)
    reader.document, original.file, class.instance = original, "A.epub", reader
end

-- Rotation transfers the pending send to a new editor. Retry uses its live draft once.
local ask = open(true, true)
local request = send(ask)
local message = request.messages[1]
assert(message.content == '[Context]\nFrom "Book" by Writer\n\nSelected text:\n"passage"\n\n'
    .. 'Nearby text:\nBefore. After.\n\n[User Question]\nquestion')
assert(not message.context and message.question == "question" and #message.sources == 2)
assert(message.sources[1].kind == "selection" and message.sources[2].kind == "nearby")
ask:onSetRotationMode()
tick()
local rotated = assert(plugin.current_input_dialog)
assert(rotated ~= ask and rotated.visible and not ask.visible and not rotated.keyboard)
ask.title_bar.close_callback()
ask:onCloseDialog()
sendButton(ask).callback()
assert(plugin.current_input_dialog == rotated and rotated.visible)
request.done(false, nil, "timeout", nil, nil, "first part")
assert(partial.text == "first part" and partial.options.composer == rotated and rotated.keyboard)
rotated.input = "edited"
local count = #queries
partial.options.retry()
partial.options.retry()
request.done(true, "late duplicate")
tick()
assert(#queries == count + 1 and queries[#queries].messages[1].question == "edited")
queries[#queries].done(true, "final")
queries[#queries].done(true, "duplicate")
tick()
assert(not rotated.visible and globals.ActiveChatViewer.text == "final")
assert(#saves == 2 and saves[2].history == globals.ActiveChatViewer._message_history and saves[2].title == "edited")
assert(#saves[2].history.messages == 2 and saves[2].history.messages[2].content == "final")
local active = globals.ActiveChatViewer
local dismissed = open(true, true)
local late = send(dismissed)
ui:close(dismissed)
late.done(true, "cancelled")
tick()
assert(globals.ActiveChatViewer == active and #saves == 2 and #notices == 0)

-- Exercise the isolated state machine and request formatting without UI fixtures.
local Compose = dofile(root .. "koassistant_compose.lua")
local function current() return false end
local function getReader() return reader end
local state = { source = Compose.source(reader, "A.epub", getReader) }
for _, key in ipairs({ "__SKIP__", "__GENERAL_CHATS__", "__MULTI_BOOK_CHATS__", "B.epub", "A.epub" }) do
    local attempt = Compose.begin(state, false, current, noop, { auto_save_all_chats = true, storage_key = key })
    local outcome = attempt.finish(true, "ok")
    assert(outcome == (key == "A.epub" and "save" or nil) and not state.pending)
    assert(not attempt.finish(true, "duplicate"))
end
local book = History:new()
Compose.addQuestion(book, { is_book_context = true }, "", nil, { title = "Book" })
assert(book.messages[1].content == '[Context]\nBook: "Book"\n' and book.messages[1].context)
local xray = History:new()
Compose.addQuestion(xray, {}, "ask", "text", nil, "X-Ray")
assert(#xray.messages[1].sources == 0 and xray.messages[1].content:find("X-Ray", 1, true))
dofile("tools/test-assistant-compose-contract/autosave.lua")({
    reader = reader, reader_class = class, files_class = modules["apps/filemanager/filemanager"],
    plugin = plugin, globals = globals, ui = ui, store = store, saves = saves,
    show = show, send = send, tick = tick,
})
print("KOAssistant composer preserves ownership, scoped auto-save, rotation, retry and request sources")
