--- Stream handler module for handling streaming AI responses
--- Based on assistant.koplugin's streaming implementation
--- Uses polling approach to avoid coroutine yield issues on some platforms
local _ = require("koassistant_gettext")
local InputText = require("ui/widget/inputtext")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local Font = require("ui/font")
local Size = require("ui/size")
local Device = require("device")
local Screen = Device.screen
local logger = require("logger")
local json = require("json")
local ffi = require("ffi")
local ffiutil = require("ffi/util")
local UIConstants = require("koassistant_ui.constants")
local ActionGrid = require("koassistant_ui.action_grid")
local Constants = require("koassistant_constants")

local active_streams = 0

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

--- Custom InputText class for showing streaming responses
--- Keeps automatic updates in a bounded ui refresh and supports manual scrolling.
local StreamText = InputText:extend{}

function StreamText:addChars(chars)
    self.readonly = false                           -- widget is inited with `readonly = true`
    InputText.addChars(self, chars)                 -- can only add text by our method
end

function StreamText:initTextBox(text, char_added)
    local measuring = self.for_measurement_only
    self.for_measurement_only = true
    InputText.initTextBox(self, text, char_added)
    self.for_measurement_only = measuring
    if not measuring then
        -- The inner scroll widget must still request a repaint for manual input.
        self.text_widget.for_measurement_only = false
        UIManager:setDirty(self.parent, function() return "ui", self.dimen end)
    end
end

function StreamText:scrollToBottom()
    local scroll = self.text_widget
    local measuring = scroll.for_measurement_only
    -- The caller already queued a ui refresh for the new text or scroll button.
    scroll.for_measurement_only = true
    InputText.scrollToBottom(self)
    scroll.for_measurement_only = measuring
end

local StreamDialog = InputDialog:extend{}

function StreamDialog:_addScrollButtons(nav_bar)
    InputDialog._addScrollButtons(self, nav_bar)
    local height = ActionGrid.buttonHeight()
    for _, button in ipairs(self.buttons[1]) do
        button.height = height
    end
end

-- Export StreamText class
StreamHandler.StreamText = StreamText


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

local function getProviderError(event)
    if type(event) ~= "table" then return end
    local err = event.error
    if type(err) == "table" then
        return tostring(err.message or err.type or err.code or json.encode(err))
    end
    if type(err) == "string" or type(err) == "number" then return tostring(err) end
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
    local streamDialog
    local animation_task = nil
    local poll_task = nil
    local ui_update_task = nil  -- Forward declaration for display throttling
    local resize_task
    local first_content_received = false

    -- Stream processing state
    local pid, parent_read_fd = nil, nil
    local partial_data = ""
    local result_buffer = {}
    local reasoning_buffer = {}  -- Capture reasoning content during stream
    local has_answer_content = false
    local non200 = false
    local completed = false
    local in_reasoning_phase = false  -- Track if we're currently showing reasoning
    local in_web_search_phase = false  -- Track if web search tool is executing
    local web_search_used = false  -- Track if web search was ever used during this stream
    local has_post_search_content = false  -- Track if real answer content arrived after a search
    local perplexity_citations = nil  -- Capture Perplexity citations from SSE events
    local was_truncated = false  -- Track if response was truncated (max tokens)
    local usage_data = nil  -- Track token usage from SSE events
    -- State for <think> tag parsing (R1-style models: groq, together, fireworks, sambanova, ollama, perplexity)
    local think_tag_active = false   -- Currently inside <think> block
    local think_tag_checked = false  -- Already determined if response starts with <think>
    local think_tag_partial = ""     -- Buffer for a tag split across provider messages

    local chunksize = 1024 * 16
    local buffer = ffi.new('char[?]', chunksize, {0})
    local buffer_ptr = ffi.cast('void*', buffer)
    local PROTOCOL_NON_200 = "X-NON-200-STATUS:"
    -- Poll interval from settings (default 125ms), converted to seconds
    local poll_interval_ms = settings and settings.poll_interval_ms or 125
    local check_interval_sec = poll_interval_ms / 1000

    --- Process streamed content through <think> tag state machine.
    --- R1-style models (groq, together, fireworks, sambanova, ollama, perplexity)
    --- wrap reasoning in <think>...</think> inline in content. This splits
    --- that into separate reasoning and content streams.
    --- @param content string: Raw streamed content chunk
    --- @param reasoning string|nil: Reasoning already extracted by extractContentFromSSE
    --- @return string|nil content, string|nil reasoning
    local function processThinkTags(content, reasoning)
        -- Skip if provider already returned native reasoning (DeepSeek, Anthropic, Gemini, Z.AI)
        if reasoning then return content, reasoning end
        if type(content) ~= "string" or content == "" then return content, nil end

        if not think_tag_checked then
            -- Accumulate start of response to detect <think> prefix
            think_tag_partial = think_tag_partial .. content
            local trimmed = think_tag_partial:gsub("^%s+", "")
            if trimmed:match("^<[Tt]hink>") then
                -- Response starts with <think> — enter thinking mode
                think_tag_active = true
                think_tag_checked = true
                content = trimmed:gsub("^<[Tt]hink>", "")
                think_tag_partial = ""
            elseif ("<think>"):sub(1, #trimmed) ~= trimmed:gsub("^<T", "<t") then
                -- The initial text cannot be a partial opening tag.
                think_tag_checked = true
                content = think_tag_partial
                think_tag_partial = ""
                return content, nil  -- Normal content
            else
                -- Still accumulating (e.g., just "<" or "<th")
                return nil, nil
            end
        end

        if think_tag_active then
            content = think_tag_partial .. content
            think_tag_partial = ""
            local s, e = content:find("</[Tt]hink>")
            if s then
                think_tag_active = false
                local think_part = content:sub(1, s - 1)
                local content_part = content:sub(e + 1):gsub("^%s*\n?", "")
                return content_part, think_part
            end

            local closing_tag = "</think>"
            for length = math.min(#content, #closing_tag - 1), 1, -1 do
                local suffix = content:sub(-length)
                if suffix:gsub("^</T", "</t") == closing_tag:sub(1, length) then
                    think_tag_partial = suffix
                    return nil, content:sub(1, #content - length)
                end
            end
            return nil, content
        end

        return content, nil
    end

    local function cleanup()
        if animation_task then
            UIManager:unschedule(animation_task)
            animation_task = nil
        end
        if poll_task then
            UIManager:unschedule(poll_task)
            poll_task = nil
        end
        if type(parent_read_fd) == "number" then
            ffi.C.close(parent_read_fd)
        end
        parent_read_fd = nil
        if pid then
            local child = pid
            pid = nil
            local function collect()
                -- The first termination attempt can race with the child's setpgid().
                ffiutil.terminateSubProcess(child)
                if not ffiutil.isSubProcessDone(child) then
                    UIManager:scheduleIn(0.1, collect)
                end
            end
            collect()
        end
    end

    local function finishStream(stream_error)
        if completed then return end
        completed = true
        cleanup()
        active_streams = active_streams - 1
        _G.KOAssistantStreaming = active_streams > 0 and true or nil

        -- Cancel pending UI update if any
        if ui_update_task then
            UIManager:unschedule(ui_update_task)
            ui_update_task = nil
        end
        if resize_task then UIManager:unschedule(resize_task) end
        if UIManager:isWidgetShown(streamDialog) then UIManager:close(streamDialog) end
        local updater = package.loaded.koassistant_update_checker
        if active_streams == 0 and type(updater) == "table" then
            updater.showPendingUpdate()
        end

        if think_tag_partial ~= "" then
            if think_tag_active then
                table.insert(reasoning_buffer, think_tag_partial)
            else
                table.insert(result_buffer, think_tag_partial)
                has_answer_content = has_answer_content or think_tag_partial:find("%S") ~= nil
            end
        end
        local raw_result = table.concat(result_buffer)
        if self.user_interrupted then
            stream_error = _("Request cancelled by user.")
        end
        if stream_error then
            local partial = (self.user_interrupted or has_answer_content) and raw_result ~= "" and raw_result or nil
            if on_complete then on_complete(false, nil, stream_error, nil, nil, partial, self.user_interrupted) end
            return
        end

        local result = raw_result:match("^%s*(.-)%s*$") or "" -- trim
        if non200 then
            -- Try to parse error from JSON in result
            -- The opening '{' may have been consumed by the NDJSON branch
            -- (it tries json.decode("{") which fails, silently dropping the line),
            -- so try prepending '{' if result doesn't start with it
            local json_candidate = result
            if result:sub(1, 1) ~= '{' then
                json_candidate = '{' .. result
            end

            local endPos = json_candidate:reverse():find("}")
            if endPos and endPos > 0 then
                local ok, j = pcall(json.decode, json_candidate:sub(1, #json_candidate - endPos + 1))
                if ok then
                    local err = getProviderError(j) or (type(j) == "table" and j.message)
                    if type(err) == "string" and err ~= "" then
                        if on_complete then on_complete(false, nil, err) end
                        return
                    end
                end
            end

            -- Pattern match fallback: extract "message" value from raw text
            local msg = result:match('"message"%s*:%s*"([^"]+)"')
            if msg then
                if on_complete then on_complete(false, nil, msg) end
                return
            end

            if on_complete then on_complete(false, nil, result) end
            return
        end

        -- Check for empty result - this can happen if the stream completed
        -- but no content was received (e.g., API returned empty response or error)
        if result == "" then
            if on_complete then on_complete(false, nil, _("No response received from AI")) end
            return
        end

        -- Append truncation notice if response was cut short
        if was_truncated then
            local ResponseParser = require("koassistant_api.response_parser")
            result = result .. ResponseParser.TRUNCATION_NOTICE
        end

        -- Append Perplexity citation footnotes (captured during streaming)
        if perplexity_citations then
            local ResponseParser = require("koassistant_api.response_parser")
            result = result .. ResponseParser.formatCitations(perplexity_citations)
        end

        -- Debug: Print token usage from accumulated SSE events
        if settings and settings.debug and usage_data then
            local DebugUtils = require("koassistant_debug_utils")
            print(string.format("[%s] Token usage: %s", provider_name or "Stream",
                DebugUtils.formatUsage(usage_data)))
        end

        -- Pass reasoning content as 4th arg (string if captured, nil otherwise)
        -- Pass web_search_used as 5th arg (true if search was used, nil otherwise)
        local reasoning_content = #reasoning_buffer > 0 and table.concat(reasoning_buffer) or nil
        local search_used = web_search_used and true or nil
        if on_complete then on_complete(true, result, nil, reasoning_content, search_used) end

    end

    local function _closeStreamDialog()
        if completed then return end
        self.user_interrupted = true
        finishStream()
    end

    local large_dialog = settings and settings.large_stream_dialog ~= false

    local font_size = (settings and settings.response_font_size) or 20
    local auto_scroll = settings and settings.stream_auto_scroll ~= false

    -- Auto-scroll state: starts based on setting, can be toggled by user
    local auto_scroll_active = auto_scroll
    local page_scroll = settings and settings.stream_page_scroll ~= false  -- default true
    local page_top_line = 1  -- Top line of current auto-scroll page (page-based mode only)

    -- Display throttling for performance (affects both auto-scroll and manual modes)
    local display_interval_sec = ((settings and settings.display_interval_ms) or 250) / 1000

    -- Apply page-based scroll: advance page if overflowed, pad text to fill page, scroll
    -- Must be called after iw:setText(display, true) so widget dimensions are available.
    -- Uses scrollToBottom() instead of directly setting virtual_line_num, so the
    -- ScrollTextWidget's scroll indicator and position tracking stay in sync.
    -- This works because padding aligns text to the page boundary, making "bottom"
    -- equal to the correct page position.
    local function applyPageScroll(iw, display)
        local stw = iw.text_widget  -- ScrollTextWidget
        local inner = stw and stw.text_widget  -- TextBoxWidget
        if not inner or not inner.lines_per_page or inner.lines_per_page <= 0 then return end
        local lpp = inner.lines_per_page
        local total_lines = #(inner.vertical_string_list or {})

        -- Check if content overflowed current page
        if total_lines > page_top_line + lpp - 1 then
            while total_lines > page_top_line + lpp - 1 do
                page_top_line = page_top_line + lpp
            end
        end

        -- Pad text with empty lines to fill the current page.
        -- This creates the blank space for text to stream into.
        local page_end = page_top_line + lpp - 1
        if total_lines < page_end then
            iw:setText(display .. string.rep("\n", page_end - total_lines), true)
        end

        -- Scroll to current page via scrollToBottom (padding makes bottom = page position).
        -- Goes through InputText → ScrollTextWidget → TextBoxWidget chain,
        -- keeping scroll indicator and position tracking in sync.
        iw:scrollToBottom()
    end

    -- Throttled UI update function - batches multiple chunks into single display refresh
    local function scheduleUIUpdate()
        if ui_update_task or completed then return end
        ui_update_task = function()
            ui_update_task = nil
            if not completed and not self.user_interrupted and streamDialog and streamDialog._input_widget then
                local iw = streamDialog._input_widget
                if not auto_scroll_active then
                    -- Preserve user's manual scroll position
                    iw:resyncPos()
                end
                local display = in_reasoning_phase and table.concat(reasoning_buffer) or table.concat(result_buffer)
                iw:setText(display, true)

                if auto_scroll_active then
                    if page_scroll then
                        applyPageScroll(iw, display)
                    else
                        iw:scrollToBottom()
                    end
                end
            end
        end
        UIManager:scheduleIn(display_interval_sec, ui_update_task)
    end

    -- Functions to toggle auto-scroll (forward declarations)
    local turnOffAutoScroll, turnOnAutoScroll
    local autoscroll_on = (_("Autoscroll ON ↓"):gsub(" ↓$", ""))
    local autoscroll_off = _("Jump to latest")

    turnOffAutoScroll = function()
        if auto_scroll_active then
            auto_scroll_active = false
            -- Update button to show current state (OFF)
            local btn = streamDialog.button_table:getButtonById("scroll_control")
            if btn then
                btn:setText(autoscroll_off, btn.width)
                btn.callback = turnOnAutoScroll
                streamDialog:refreshButtons()
            end
        end
    end

    turnOnAutoScroll = function()
        auto_scroll_active = true
        local iw = streamDialog._input_widget
        if iw then
            if page_scroll then
                -- Page-based: jump to the last page of content
                local display = in_reasoning_phase and table.concat(reasoning_buffer) or table.concat(result_buffer)
                iw:setText(display, true)
                local stw = iw.text_widget
                local inner = stw and stw.text_widget
                if inner and inner.lines_per_page and inner.lines_per_page > 0 then
                    local total_lines = #(inner.vertical_string_list or {})
                    if total_lines > inner.lines_per_page then
                        local pages = math.ceil(total_lines / inner.lines_per_page)
                        page_top_line = (pages - 1) * inner.lines_per_page + 1
                    else
                        page_top_line = 1
                    end
                else
                    page_top_line = 1
                end
                applyPageScroll(iw, display)
            else
                -- Bottom-scroll: just scroll to bottom
                iw:scrollToBottom()
            end
        end
        -- Update button to show current state (ON)
        local btn = streamDialog.button_table:getButtonById("scroll_control")
        if btn then
            btn:setText(autoscroll_on, btn.width)
            btn.callback = turnOffAutoScroll
            streamDialog:refreshButtons()
        end
    end

    local function getLayout()
        local width = UIConstants.CHAT_WIDTH()
        local target = ActionGrid.target()
        local chrome_height = Screen:scaleBySize(120) + math.max(0, target - Screen:scaleBySize(38))
        local text_height = (large_dialog and UIConstants.CHAT_HEIGHT() or UIConstants.COMPACT_DIALOG_HEIGHT())
            - chrome_height
        local button_room = width - 2 * Size.padding.default - 3 * Size.line.medium
        local status_width = math.max(ActionGrid.labelWidth(autoscroll_on), ActionGrid.labelWidth(autoscroll_off))
        local scroll_width = math.min(button_room - 3 * target,
            math.max(math.floor(button_room / 3), status_width + 2 * Size.margin.default))
        local stop_width = math.floor((button_room - scroll_width) / 3)
        return width, text_height, stop_width, scroll_width
    end

    local width, text_height, stop_width, scroll_width = getLayout()

    -- Build buttons - always include Autoscroll toggle
    local dialog_buttons = {
        {
            {
                text = _("Stop"),
                id = "close",
                width = stop_width,
                callback = _closeStreamDialog,
            },
            {
                -- Button shows current state, click toggles
                text = auto_scroll and autoscroll_on or autoscroll_off,
                id = "scroll_control",
                width = scroll_width,
                font_bold = false,
                callback = auto_scroll and turnOffAutoScroll or turnOnAutoScroll,
            },
        }
    }

    streamDialog = StreamDialog:new{
        title = _("AI is responding"),
        inputtext_class = StreamText,
        input_face = Font:getFace("infofont", font_size),

        -- size parameters
        width = width,
        text_height = text_height,
        is_movable = not large_dialog,

        -- behavior parameters
        readonly = true,
        fullscreen = false,
        allow_newline = true,
        add_nav_bar = false,
        cursor_at_end = true,
        add_scroll_buttons = true,
        condensed = true,
        auto_para_direction = true,
        scroll_by_pan = true,
        buttons = dialog_buttons,
        onCloseWidget = function(dialog)
            InputDialog.onCloseWidget(dialog)
            if not completed and not self.user_interrupted then
                -- Stop callbacks now and finish after UIManager removes the dialog.
                self.user_interrupted = true
                UIManager:nextTick(_closeStreamDialog)
            end
        end,
    }

    -- Install manual-scroll handlers even when auto-scroll starts disabled.
    local function hookManualScroll()
        -- Hook scroll buttons on InputText (called by △/▽ button callbacks)
        local original_scrollUp = streamDialog._input_widget.scrollUp
        streamDialog._input_widget.scrollUp = function(self_widget, ...)
            turnOffAutoScroll()
            return original_scrollUp(self_widget, ...)
        end

        local original_scrollDown = streamDialog._input_widget.scrollDown
        streamDialog._input_widget.scrollDown = function(self_widget, ...)
            turnOffAutoScroll()
            return original_scrollDown(self_widget, ...)
        end

        -- Hook the inner ScrollTextWidget for swipe, device key, and pan scrolling.
        -- Swipes and device keys dispatch directly to the inner widget (bypassing
        -- InputText), calling scrollText(). Pan/drag calls onPanReleaseText().
        -- The inner widget is recreated on every setText(), so we hook initTextBox
        -- to re-apply hooks to each new instance.
        local function hookInnerWidget(input_widget)
            local inner = input_widget.text_widget
            if not inner then return end

            -- Manual scrolling belongs to this stream, not to the reader's
            -- periodic page-cleaning cycle. Leave the counter for the next page.
            local update = inner.updateScrollBar
            if update then
                inner.updateScrollBar = function(widget, partial, ...)
                    if partial and UIManager:isWidgetShown(streamDialog) then
                        local low, high = widget.text_widget:getVisibleHeightRatios()
                        if low ~= widget.prev_low or high ~= widget.prev_high then
                            UIManager:avoidFlashOnNextRepaint()
                        end
                    end
                    return update(widget, partial, ...)
                end
            end

            local orig_scrollText = inner.scrollText
            if orig_scrollText then
                inner.scrollText = function(self_w, ...)
                    turnOffAutoScroll()
                    return orig_scrollText(self_w, ...)
                end
            end

            local orig_onPanRelease = inner.onPanReleaseText
            if orig_onPanRelease then
                inner.onPanReleaseText = function(self_w, ...)
                    turnOffAutoScroll()
                    return orig_onPanRelease(self_w, ...)
                end
            end

            -- Hook onScrollUp to catch page-up key when content fits on one page.
            -- ScrollTextWidget.onScrollUp() only calls scrollText() when virtual_line_num > 1,
            -- so on page 1 the scrollText hook above never fires.
            local orig_onScrollUp = inner.onScrollUp
            if orig_onScrollUp then
                inner.onScrollUp = function(self_w, ...)
                    turnOffAutoScroll()
                    return orig_onScrollUp(self_w, ...)
                end
            end
        end

        local original_initTextBox = streamDialog._input_widget.initTextBox
        streamDialog._input_widget.initTextBox = function(self_widget, ...)
            original_initTextBox(self_widget, ...)
            hookInnerWidget(self_widget)
        end
        hookInnerWidget(streamDialog._input_widget)
    end
    hookManualScroll()

    resize_task = function()
        if completed or not UIManager:isWidgetShown(streamDialog) then return end
        if streamDialog.screen_width == Screen:getWidth() and streamDialog.screen_height == Screen:getHeight() then
            return
        end
        local scroll = streamDialog._input_widget.text_widget
        local inner = scroll and scroll.text_widget
        local first_line = inner and inner.vertical_string_list[inner.virtual_line_num]
        local anchor = first_line and first_line.offset

        local resized_width, resized_height, resized_stop, resized_scroll = getLayout()
        streamDialog.width = resized_width
        streamDialog.orig_text_height = resized_height
        dialog_buttons[1][1].width = resized_stop
        local scroll_button = dialog_buttons[1][2]
        scroll_button.width = resized_scroll
        scroll_button.text = auto_scroll_active and autoscroll_on or autoscroll_off
        scroll_button.callback = auto_scroll_active and turnOffAutoScroll or turnOnAutoScroll
        streamDialog:reinit()
        hookManualScroll()

        local input = streamDialog._input_widget
        page_top_line = 1
        if auto_scroll_active and first_content_received then
            if page_scroll then
                applyPageScroll(input, input:getText())
            else
                input:scrollToBottom()
            end
        elseif anchor then
            input.text_widget:moveCursorToCharPos(anchor, 1)
        end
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
        if not first_content_received and not completed and not self.user_interrupted then
            streamDialog._input_widget:setText(animation:getNextFrame(), true)
            UIManager:scheduleIn(0.4, animation_task)
        end
    end
    UIManager:scheduleIn(0.4, animation_task)

    -- Keep update popups deferred while any stream is active.
    active_streams = active_streams + 1
    _G.KOAssistantStreaming = true

    -- Start the subprocess
    pid, parent_read_fd = ffiutil.runInSubProcess(backgroundQueryFunc, true)

    if not pid then
        logger.warn("Failed to start background query process.")
        finishStream(_("Failed to start subprocess for request"))
        return
    end

    -- Polling function to check for data
    local function poll()
        local readsize = ffiutil.getNonBlockingReadSize(parent_read_fd)
        if readsize == 0 and pid and ffiutil.isSubProcessDone(pid) then
            pid = nil
            -- The child can write between the first size check and waitpid.
            readsize = ffiutil.getNonBlockingReadSize(parent_read_fd)
        end
        local eof = readsize == 0 and not pid
        if eof or (readsize and readsize > 0) then
            local bytes_read = eof and 0 or tonumber(ffi.C.read(parent_read_fd, buffer_ptr, chunksize))
            if bytes_read < 0 then
                local err = ffi.errno()
                logger.warn("readAllFromFD() error: " .. ffi.string(ffi.C.strerror(err)))
                finishStream(_("Failed to read the AI response"))
                return
            else
                eof = bytes_read == 0
                -- Parse the final line even when the response ended without a newline.
                local data_chunk = eof and "\n" or ffi.string(buffer, bytes_read)
                partial_data = partial_data .. data_chunk

                -- Process complete lines
                while true do
                    local line_end = partial_data:find("[\r\n]")
                    if not line_end then break end

                    local line = partial_data:sub(1, line_end - 1)
                    -- Handle both \r\n and \n line endings
                    local next_start = line_end + 1
                    if partial_data:sub(line_end, line_end) == "\r" and
                       partial_data:sub(line_end + 1, line_end + 1) == "\n" then
                        next_start = line_end + 2  -- Skip both \r and \n
                    end
                    partial_data = partial_data:sub(next_start)

                    -- Parse SSE data line (handle both "data: " and "data:" formats)
                    local data_prefix_len = nil
                    if line:sub(1, 6) == "data: " then
                        data_prefix_len = 6
                    elseif line:sub(1, 5) == "data:" then
                        data_prefix_len = 5
                    end

                    if data_prefix_len then
                        local json_str = line:sub(data_prefix_len + 1):match("^%s*(.-)%s*$") -- trim
                        if json_str == '[DONE]' then
                            finishStream()
                            return
                        end

                        local ok, event = pcall(json.decode, json_str)
                        if ok and type(event) == "table" then
                            -- Debug: Log SSE event structure (first few events only)
                            if settings and settings.debug and not first_content_received then
                                local preview = json_str:sub(1, 200)
                                if #json_str > 200 then preview = preview .. "..." end
                                print("SSE event:", preview)
                            end

                            -- Check for error response in SSE data (OpenRouter/OpenAI format)
                            local err_message = getProviderError(event)
                            if err_message then
                                logger.warn("SSE error event received:", err_message)
                                finishStream(err_message)
                                return
                            end

                            -- Check for truncation before extracting content
                            if self:checkIfTruncated(event) then
                                was_truncated = true
                            end

                            -- Capture token usage from SSE events (provider-specific)
                            local DebugUtils = require("koassistant_debug_utils")
                            local event_usage = DebugUtils.extractUsage(event)
                            if event_usage then
                                -- Merge: later events may have more complete data
                                usage_data = usage_data or {}
                                if event_usage.input_tokens then usage_data.input_tokens = event_usage.input_tokens end
                                if event_usage.output_tokens then usage_data.output_tokens = event_usage.output_tokens end
                                if event_usage.total_tokens then usage_data.total_tokens = event_usage.total_tokens end
                                if event_usage.cache_read then usage_data.cache_read = event_usage.cache_read end
                                if event_usage.cache_creation then usage_data.cache_creation = event_usage.cache_creation end
                            end

                            local content, reasoning = self:extractContentFromSSE(event)

                            -- Process <think> tags from R1-style models
                            content, reasoning = processThinkTags(content, reasoning)

                            -- Check for Gemini groundingMetadata (web search indicator)
                            -- Only set web_search_used if metadata contains actual search results
                            local gm = event.candidates and event.candidates[1] and event.candidates[1].groundingMetadata
                            if gm then
                                -- Check if search was actually performed (not just enabled)
                                if (gm.webSearchQueries and #gm.webSearchQueries > 0) or
                                   (gm.groundingChunks and #gm.groundingChunks > 0) or
                                   (gm.groundingSupports and #gm.groundingSupports > 0) then
                                    web_search_used = true
                                end
                            end

                            -- Capture Perplexity citations (top-level array in SSE events)
                            if event.citations and type(event.citations) == "table" and #event.citations > 0 then
                                perplexity_citations = event.citations
                                web_search_used = true
                            end

                            -- Handle reasoning content (displayed with header, saved separately)
                            if type(reasoning) == "string" and #reasoning > 0 then
                                table.insert(reasoning_buffer, reasoning)

                                -- Update UI with reasoning
                                if not first_content_received then
                                    first_content_received = true
                                    if animation_task then
                                        UIManager:unschedule(animation_task)
                                        animation_task = nil
                                    end
                                    in_reasoning_phase = true
                                    streamDialog._input_widget:setText("", true)
                                    if auto_scroll_active then page_top_line = 1 end
                                end

                                scheduleUIUpdate()
                            end

                            -- Handle regular content
                            if type(content) == "string" and #content > 0 then
                                -- Check for web search marker
                                if content == "__WEB_SEARCH_START__" then
                                    in_web_search_phase = true
                                    web_search_used = true
                                    -- Only discard pre-search thinking text ("Let me search...")
                                    -- on the FIRST search. Subsequent searches must not wipe
                                    -- accumulated answer content from earlier searches.
                                    if not has_post_search_content then
                                        result_buffer = {}
                                    end
                                    if not first_content_received then
                                        first_content_received = true
                                        if animation_task then
                                            UIManager:unschedule(animation_task)
                                            animation_task = nil
                                        end
                                    end
                                    local search_text = Constants.getEmojiText("🔍", _("Searching the web..."), settings and settings.enable_emoji_icons)
                                    streamDialog._input_widget:setText(search_text, true)
                                    -- Don't add to result buffer - this is just UI feedback
                                else
                                    -- If transitioning from web search or reasoning to answer, clear display
                                    if in_web_search_phase then
                                        in_web_search_phase = false
                                        has_post_search_content = true
                                        streamDialog._input_widget:setText("", true)
                                        if auto_scroll_active then page_top_line = 1 end
                                    end
                                    if in_reasoning_phase then
                                        in_reasoning_phase = false
                                        -- Clear the reasoning display and show answer
                                        streamDialog._input_widget:setText("", true)
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    table.insert(result_buffer, content)
                                    has_answer_content = true

                                    -- Update UI
                                    if not first_content_received then
                                        first_content_received = true
                                        if animation_task then
                                            UIManager:unschedule(animation_task)
                                            animation_task = nil
                                        end
                                        streamDialog._input_widget:setText("", true)
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    scheduleUIUpdate()
                                end
                            end
                        else
                            logger.warn("Failed to parse JSON from SSE data:", json_str)
                        end
                    elseif line:sub(1, 7) == "event: " then
                        -- Ignore SSE event lines
                    elseif line:sub(1, 1) == ":" then
                        -- SSE comment/keep-alive
                    elseif line:sub(1, 1) == "{" then
                        -- Raw JSON line (NDJSON format - used by Ollama)
                        local ok, event = pcall(json.decode, line)
                        if ok and type(event) == "table" then
                            -- Check for truncation
                            if self:checkIfTruncated(event) then
                                was_truncated = true
                            end

                            -- Capture token usage from NDJSON events
                            local DebugUtils = require("koassistant_debug_utils")
                            local event_usage = DebugUtils.extractUsage(event)
                            if event_usage then
                                usage_data = usage_data or {}
                                if event_usage.input_tokens then usage_data.input_tokens = event_usage.input_tokens end
                                if event_usage.output_tokens then usage_data.output_tokens = event_usage.output_tokens end
                                if event_usage.total_tokens then usage_data.total_tokens = event_usage.total_tokens end
                                if event_usage.cache_read then usage_data.cache_read = event_usage.cache_read end
                                if event_usage.cache_creation then usage_data.cache_creation = event_usage.cache_creation end
                            end

                            -- Check for error response
                            local err_message = getProviderError(event)
                            if err_message then
                                finishStream(err_message)
                                return
                            else
                                -- Try to extract streaming content
                                local content, reasoning = self:extractContentFromSSE(event)

                                -- Process <think> tags from R1-style models
                                content, reasoning = processThinkTags(content, reasoning)

                                -- Check for Gemini groundingMetadata (web search indicator)
                                if event.candidates and event.candidates[1] and event.candidates[1].groundingMetadata then
                                    web_search_used = true
                                end

                                -- Handle reasoning content (same logic as SSE handling)
                                if type(reasoning) == "string" and #reasoning > 0 then
                                    table.insert(reasoning_buffer, reasoning)

                                    if not first_content_received then
                                        first_content_received = true
                                        if animation_task then
                                            UIManager:unschedule(animation_task)
                                            animation_task = nil
                                        end
                                        in_reasoning_phase = true
                                        streamDialog._input_widget:setText("", true)
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    scheduleUIUpdate()
                                end

                                -- Handle regular content
                                if type(content) == "string" and #content > 0 then
                                    if in_reasoning_phase then
                                        in_reasoning_phase = false
                                        streamDialog._input_widget:setText("", true)
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    table.insert(result_buffer, content)
                                    has_answer_content = true

                                    if not first_content_received then
                                        first_content_received = true
                                        if animation_task then
                                            UIManager:unschedule(animation_task)
                                            animation_task = nil
                                        end
                                        streamDialog._input_widget:setText("", true)
                                        if auto_scroll_active then page_top_line = 1 end
                                    end

                                    scheduleUIUpdate()
                                end

                                if event.done == true then
                                    finishStream()
                                    return
                                end
                            end
                        else
                            logger.warn("Failed to parse NDJSON line:", line)
                        end
                    elseif line:sub(1, #PROTOCOL_NON_200) == PROTOCOL_NON_200 then
                        local status = line:sub(#PROTOCOL_NON_200 + 1)
                        if has_answer_content then
                            finishStream(status)
                        else
                            non200 = true
                            table.insert(result_buffer, "\n\n" .. status)
                            finishStream()
                        end
                        return
                    else
                        if #line:match("^%s*(.-)%s*$") > 0 then
                            table.insert(result_buffer, line)
                            logger.warn("Unrecognized line format:", line)
                        end
                    end
                end
            end
        elseif readsize ~= 0 then
            -- Error reading
            local err = ffi.errno()
            logger.warn("Error reading from parent_read_fd:", err, ffi.string(ffi.C.strerror(err)))
            finishStream(_("Failed to read the AI response"))
            return
        end

        if eof then
            finishStream()
        end
    end

    poll_task = function()
        if completed or self.user_interrupted then return end
        local ok, err = pcall(poll)
        if not ok then
            if completed then error(err, 0) end
            logger.warn("Failed to process AI stream:", err)
            finishStream(_("Failed to parse the AI response"))
        elseif not completed then
            UIManager:scheduleIn(check_interval_sec, poll_task)
        end
    end

    -- Start polling
    UIManager:scheduleIn(check_interval_sec, poll_task)
end

--- Check if an SSE event indicates the response was truncated (max tokens)
--- @param event table: Parsed JSON event
--- @return boolean truncated
function StreamHandler:checkIfTruncated(event)
    -- OpenAI/DeepSeek format: finish_reason = "length"
    local choice = event.choices and event.choices[1]
    if choice and choice.finish_reason == "length" then
        return true
    end

    -- Anthropic format: message_stop event with stop_reason = "max_tokens"
    if event.type == "message_stop" or event.type == "message_delta" then
        if event.delta and event.delta.stop_reason == "max_tokens" then
            return true
        end
    end

    -- Gemini format: finishReason = "MAX_TOKENS"
    local gemini_candidate = event.candidates and event.candidates[1]
    if gemini_candidate and gemini_candidate.finishReason == "MAX_TOKENS" then
        return true
    end

    return false
end

--- Extract content from SSE event based on provider format
--- @param event table: Parsed JSON event
--- @return string|nil content, string|nil reasoning_content
--- Returns: (content, nil) for regular content
---          (nil, reasoning) for reasoning-only chunks
---          (content, reasoning) if both present in same event
function StreamHandler:extractContentFromSSE(event)
    -- OpenAI/DeepSeek/xAI format: choices[0].delta.content
    local choice = event.choices and event.choices[1]
    if choice then
        -- Check for actual stop reasons (not just truthy - JSON null can be truthy in some parsers)
        local finish = choice.finish_reason
        if finish and type(finish) == "string" and finish ~= "" then
            return nil, nil
        end
        local delta = choice.delta
        if delta then
            -- Check for web search tool calls (OpenAI/xAI)
            -- xAI uses "live_search" type
            if delta.tool_calls then
                for _idx, tool_call in ipairs(delta.tool_calls) do
                    if tool_call.type == "web_search" or tool_call.type == "live_search" or
                       (tool_call["function"] and (tool_call["function"].name == "web_search" or tool_call["function"].name == "live_search")) then
                        return "__WEB_SEARCH_START__", nil
                    end
                end
            end

            -- Check for OpenRouter web search annotations (url_citation)
            -- OpenRouter uses Exa search via :online suffix, annotations appear in delta
            if delta.annotations then
                for _idx, annotation in ipairs(delta.annotations) do
                    if annotation.type == "url_citation" then
                        return "__WEB_SEARCH_START__", nil
                    end
                end
            end

            -- DeepSeek/OpenRouter: reasoning_content or reasoning comes alongside regular content
            local reasoning = delta.reasoning_content or delta.reasoning
            local content = delta.content

            -- Handle structured content blocks (Mistral Magistral)
            if type(content) == "table" then
                local text_parts, think_parts = {}, {}
                for _idx, block in ipairs(content) do
                    if type(block) == "table" then
                        if block.type == "thinking" and block.thinking then
                            for _j, t in ipairs(block.thinking) do
                                if t.text then table.insert(think_parts, t.text) end
                            end
                        elseif block.type == "text" and block.text then
                            table.insert(text_parts, block.text)
                        elseif block.text then
                            table.insert(text_parts, block.text)
                        end
                    end
                end
                content = #text_parts > 0 and table.concat(text_parts) or nil
                local think = #think_parts > 0 and table.concat(think_parts) or nil
                if content or think then return content, think end
            end

            if reasoning or content then
                return content, reasoning
            end
        end
    end

    -- Anthropic format: Check for thinking block start (no content yet, just marker)
    if event.type == "content_block_start" and event.content_block then
        if event.content_block.type == "thinking" then
            -- Initial thinking text might be in the block
            local text = event.content_block.thinking
            return nil, text  -- May be nil, that's okay
        end
        -- Web search tool use indicator
        -- Note: Anthropic uses "server_tool_use" for built-in tools like web_search,
        -- and "tool_use" for user-defined tools
        local block_type = event.content_block.type
        if block_type == "tool_use" or block_type == "server_tool_use" then
            if event.content_block.name == "web_search" then
                return "__WEB_SEARCH_START__", nil
            end
        end
    end

    -- Anthropic format: content_block_stop indicates tool finished executing
    if event.type == "content_block_stop" then
        -- This could be end of tool execution; caller tracks state
        -- Return nil, nil - the next content_block_start with type="text" will clear search phase
    end

    -- Anthropic format: delta.text or delta.thinking
    local anthropic_delta = event.delta
    if anthropic_delta then
        if anthropic_delta.thinking then
            -- This is thinking/reasoning content
            return nil, anthropic_delta.thinking
        end
        if anthropic_delta.text then
            return anthropic_delta.text, nil
        end
    end

    -- Anthropic message event: content[0].text or content[0].thinking
    local anthropic_content = event.content and event.content[1]
    if anthropic_content then
        if anthropic_content.type == "thinking" and anthropic_content.thinking then
            return nil, anthropic_content.thinking
        end
        if anthropic_content.text then
            return anthropic_content.text, nil
        end
    end

    -- Gemini format: candidates[0].content.parts[0].text
    -- Parts with thought=true are thinking/reasoning
    local gemini_candidate = event.candidates and event.candidates[1]
    if gemini_candidate then
        local parts = gemini_candidate.content and gemini_candidate.content.parts

        -- Check for Google Search grounding (web search indicator)
        -- Only show search indicator if metadata contains actual search results
        -- and no content in this chunk (to not lose text)
        local gm = gemini_candidate.groundingMetadata
        if gm then
            -- Check if search was actually performed
            local search_used = (gm.webSearchQueries and #gm.webSearchQueries > 0) or
                               (gm.groundingChunks and #gm.groundingChunks > 0) or
                               (gm.groundingSupports and #gm.groundingSupports > 0)
            if search_used then
                local has_content = false
                if parts then
                    for _idx, part in ipairs(parts) do
                        if part.text and part.text ~= "" then
                            has_content = true
                            break
                        end
                    end
                end
                if not has_content then
                    return "__WEB_SEARCH_START__", nil
                end
            end
        end

        if parts then
            local content_text = nil
            local reasoning_text = nil

            for _idx, part in ipairs(parts) do
                if part.text then
                    if part.thought then
                        -- Thinking/reasoning part
                        reasoning_text = (reasoning_text or "") .. part.text
                    else
                        -- Regular content part
                        content_text = (content_text or "") .. part.text
                    end
                end
            end

            if content_text or reasoning_text then
                return content_text, reasoning_text
            end
        end
    end

    -- Ollama format: message.content (NDJSON streaming)
    local ollama_message = event.message
    if ollama_message and ollama_message.content then
        return ollama_message.content, nil
    end

    return nil, nil
end

return StreamHandler
