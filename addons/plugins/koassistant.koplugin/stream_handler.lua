--- Stream handler module for handling streaming AI responses
--- Based on assistant.koplugin's streaming implementation
--- Uses polling approach to avoid coroutine yield issues on some platforms
-- Keep KOReader dependency initialization in its original order across the UI adapters.
local _ = require("koassistant_gettext")
require("ui/widget/inputtext")
require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
require("ui/font")
require("ui/size")
require("device")
local logger = require("logger")
require("json")
require("ffi")
require("ffi/util")
require("koassistant_ui.constants")
require("koassistant_ui.action_grid")
require("koassistant_constants")

local Activity = require("koassistant.transport.stream_activity")

local StreamHandler = {
    interrupt_stream = nil,      -- function to interrupt the stream query
    user_interrupted = false,    -- flag to indicate if the stream was interrupted
}

function StreamHandler:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end

local StreamWindow = require("koassistant_ui.stream_window")
local StreamText = StreamWindow.Text
local Response = require("koassistant_stream_response")
require("koassistant_child")
local Events = require("koassistant.transport.stream_events")
local newPipe = require("koassistant.transport.stream_pipe")
local newScroll = require("koassistant.transport.stream_scroll")
local newDialog = require("koassistant.transport.stream_dialog")
local newFrames = require("koassistant.transport.stream_frames")
local newContent = require("koassistant.transport.stream_content")
local deliver = require("koassistant.transport.stream_result")

-- Export StreamText class
StreamHandler.StreamText = StreamText
StreamHandler.checkIfTruncated = Events.checkIfTruncated
StreamHandler.extractContentFromSSE = Events.extractContentFromSSE

--- Create a bouncing dot animation for waiting state
function StreamHandler:createWaitingAnimation()
    local frames = { ".", "..", "...", "..", "." }
    local currentIndex = 1

    return {
        getNextFrame = function()
            local frame = frames[currentIndex]
            currentIndex = currentIndex + 1
            if currentIndex > #frames then
                currentIndex = 1
            end
            return frame
        end,
        reset = function()
            currentIndex = 1
        end
    }
end

--- Show streaming dialog and process the stream using polling
--- This function returns immediately; use the callback to get results
--- @param backgroundQueryFunc function: The background request function from handler
--- @param provider_name string: Name of the provider (for display)
--- @param model string: Model name (for display)
--- @param settings table: Plugin settings (optional)
--- @param on_complete function: Callback with (success, content, error, reasoning, web_search_used, partial, stopped)
function StreamHandler:showStreamDialog(backgroundQueryFunc, provider_name, model, settings, on_complete)
    self.user_interrupted = false
    local state = {
        result_buffer = {},
        reasoning_buffer = {},
        has_answer_content = false,
        response = Response.new(),
        auto_scroll_active = settings and settings.stream_auto_scroll ~= false,
        page_top_line = 1,
    }
    local pipe = newPipe()
    local animation_task, poll_task, ui_update_task, resize_task
    local check_interval_sec = ((settings and settings.poll_interval_ms) or 125) / 1000
    local display_interval_sec = ((settings and settings.display_interval_ms) or 250) / 1000

    local function stopAnimation()
        if animation_task then
            UIManager:unschedule(animation_task)
            animation_task = nil
        end
    end

    local function finishStream(stream_error)
        if state.completed then return end
        state.completed = true
        stopAnimation()
        if poll_task then
            UIManager:unschedule(poll_task)
            poll_task = nil
        end
        pipe.close()
        local idle = Activity.finish()

        -- Cancel pending UI update if any
        if ui_update_task then
            UIManager:unschedule(ui_update_task)
            ui_update_task = nil
        end
        if resize_task then UIManager:unschedule(resize_task) end
        if UIManager:isWidgetShown(state.streamDialog) then UIManager:close(state.streamDialog) end
        local updater = package.loaded.koassistant_update_checker
        if idle and type(updater) == "table" then
            updater.showPendingUpdate()
        end
        deliver(state, self, settings, provider_name, on_complete, stream_error)
    end

    local function _closeStreamDialog()
        if state.completed then return end
        self.user_interrupted = true
        finishStream()
    end

    local controls = newScroll(state, settings, self)
    local function scheduleUIUpdate()
        if ui_update_task or state.completed then return end
        ui_update_task = function()
            ui_update_task = nil
            controls.display()
        end
        UIManager:scheduleIn(display_interval_sec, ui_update_task)
    end

    local reflow = newDialog(state, settings, self, controls, _closeStreamDialog)
    local streamDialog = state.streamDialog
    resize_task = function()
        reflow()
    end
    local function queueReflow()
        -- ReaderView updates the screen after dispatch reaches the stream window.
        UIManager:unschedule(resize_task)
        UIManager:nextTick(resize_task)
    end
    streamDialog.onSetRotationMode = queueReflow
    streamDialog.onScreenResize = queueReflow
    UIManager:show(streamDialog)

    -- Set up waiting animation
    local animation = self:createWaitingAnimation()
    streamDialog._input_widget:setText(animation:getNextFrame(), true)
    animation_task = function()
        if not state.first_content_received and not state.completed and not self.user_interrupted then
            streamDialog._input_widget:setText(animation:getNextFrame(), true)
            UIManager:scheduleIn(0.4, animation_task)
        end
    end
    UIManager:scheduleIn(0.4, animation_task)

    -- Keep update popups deferred while any stream is active.
    Activity.start()

    -- Both a failed fork and a Lua error must release this stream's UI and activity.
    local started, pid = pcall(pipe.start, backgroundQueryFunc)
    if not started or not pid then
        logger.warn("Failed to start background query process.")
        finishStream(_("Failed to start subprocess for request"))
        return
    end

    local append = newContent(state, settings, stopAnimation, scheduleUIUpdate)
    local consume = newFrames(state, self, settings, append, finishStream)
    poll_task = function()
        if state.completed or self.user_interrupted then return end
        local ok, err = pcall(pipe.poll, consume, finishStream)
        if not ok then
            if state.completed then error(err, 0) end
            logger.warn("Failed to process AI stream:", err)
            finishStream(_("Failed to parse the AI response"))
        elseif not state.completed then
            UIManager:scheduleIn(check_interval_sec, poll_task)
        end
    end

    -- Start polling
    UIManager:scheduleIn(check_interval_sec, poll_task)
end

return StreamHandler
