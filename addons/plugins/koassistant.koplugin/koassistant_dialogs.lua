-- Preserve KOReader initialization order before opening any dialog.
require("device")
require("ui/widget/inputdialog")
require("ui/widget/buttondialog")
require("koassistant_ui.action_menu")
require("koassistant_ui.chat_actions")
require("koassistant_chatgptviewer")
require("ui/uimanager")
require("ui/widget/infomessage")
require("koassistant_gettext")
require("ffi/util")

require("koassistant_gpt_query")
require("koassistant_config_helper")
require("koassistant_message_history")
require("koassistant_chat_history_manager")
require("message_builder")
require("model_constraints")
require("koassistant_api.defaults")
require("koassistant_constants")
require("logger")
require("util")

require("action_service")

local CONFIGURATION = nil

-- Try to load configuration from the same directory as this script
local function script_path()
   local str = debug.getinfo(2, "S").source:sub(2)
   return str:match("(.*/)")
end

local plugin_dir = script_path()
local config_path = plugin_dir .. "configuration.lua"

local success, result = pcall(dofile, config_path)
if success then
    CONFIGURATION = result
else
    print("configuration.lua not found at " .. config_path .. ", skipping...")
end

require("koassistant_request")
require("koassistant_compose")
require("koassistant_answer")
require("koassistant_ui.reply_composer")
require("koassistant_ui.answer_windows")
local Active = require("koassistant.viewer.active")
local beginAnswer = require("koassistant_request_owner")()
local function currentReader()
    local class = package.loaded["apps/reader/readerui"]
    return class and class.instance
end

local function firstAnswer(ui)
    local current = beginAnswer(ui, currentReader(), Active.current())
    return function() return current(currentReader(), Active.current()) end
end

require("koassistant_chat_save")

local extractSurroundingContext = require("koassistant.dialogs.surrounding")
local prompt = require("koassistant.dialogs.prompt")
local response = require("koassistant.dialogs.response")

-- Each load owns its fallback configuration and request generation.
local ports = {
    configuration = CONFIGURATION,
    firstAnswer = firstAnswer,
    beginAnswer = beginAnswer,
    currentReader = currentReader,
    prompt = function(...) return prompt(CONFIGURATION, ...) end,
    showResponse = function(...) return response(CONFIGURATION, ...) end,
}

local executeActionForResult, generateSummaryCache = require("koassistant.dialogs.headless")(ports.prompt)
local executeDirectAction = require("koassistant.dialogs.direct")(ports, executeActionForResult)
local showChatGPTDialog = require("koassistant.dialogs.composer")(ports)
local launchArtifactChat = require("koassistant.dialogs.artifact_chat")(ports.showResponse)

return {
    showChatGPTDialog = showChatGPTDialog,
    executeDirectAction = executeDirectAction,
    executeActionForResult = executeActionForResult,
    generateSummaryCache = generateSummaryCache,
    extractSurroundingContext = extractSurroundingContext,
    launchArtifactChat = launchArtifactChat,
}
