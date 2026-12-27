local _ = require("koassistant_gettext")

return function(state, settings, self)
    local page_scroll = settings and settings.stream_page_scroll ~= false  -- default true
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
        if total_lines > state.page_top_line + lpp - 1 then
            while total_lines > state.page_top_line + lpp - 1 do
                state.page_top_line = state.page_top_line + lpp
            end
        end

        -- Pad text with empty lines to fill the current page.
        -- This creates the blank space for text to stream into.
        local page_end = state.page_top_line + lpp - 1
        if total_lines < page_end then
            iw:setText(display .. string.rep("\n", page_end - total_lines), true)
        end

        -- Scroll to current page via scrollToBottom (padding makes bottom = page position).
        -- Goes through InputText → ScrollTextWidget → TextBoxWidget chain,
        -- keeping scroll indicator and position tracking in sync.
        iw:scrollToBottom()
    end

    local function displayContent()
        if not state.completed and not self.user_interrupted and state.streamDialog and state.streamDialog._input_widget then
            local iw = state.streamDialog._input_widget
            if not state.auto_scroll_active then
                -- Preserve user's manual scroll position
                iw:resyncPos()
            end
            local display = state.in_reasoning_phase and table.concat(state.reasoning_buffer) or table.concat(state.result_buffer)
            iw:setText(display, true)

            if state.auto_scroll_active then
                if page_scroll then
                    applyPageScroll(iw, display)
                else
                    iw:scrollToBottom()
                end
            end
        end
    end

    -- Functions to toggle auto-scroll (forward declarations)
    local turnOffAutoScroll, turnOnAutoScroll
    local autoscroll_on = (_("Autoscroll ON ↓"):gsub(" ↓$", ""))
    local autoscroll_off = _("Jump to latest")

    turnOffAutoScroll = function()
        if state.auto_scroll_active then
            state.auto_scroll_active = false
            -- Update button to show current state (OFF)
            local btn = state.streamDialog.button_table:getButtonById("scroll_control")
            if btn then
                btn:setText(autoscroll_off, btn.width)
                btn.callback = turnOnAutoScroll
                state.streamDialog:refreshButtons()
            end
        end
    end

    turnOnAutoScroll = function()
        state.auto_scroll_active = true
        local iw = state.streamDialog._input_widget
        if iw then
            if page_scroll then
                -- Page-based: jump to the last page of content
                local display = state.in_reasoning_phase and table.concat(state.reasoning_buffer) or table.concat(state.result_buffer)
                iw:setText(display, true)
                local stw = iw.text_widget
                local inner = stw and stw.text_widget
                if inner and inner.lines_per_page and inner.lines_per_page > 0 then
                    local total_lines = #(inner.vertical_string_list or {})
                    if total_lines > inner.lines_per_page then
                        local pages = math.ceil(total_lines / inner.lines_per_page)
                        state.page_top_line = (pages - 1) * inner.lines_per_page + 1
                    else
                        state.page_top_line = 1
                    end
                else
                    state.page_top_line = 1
                end
                applyPageScroll(iw, display)
            else
                -- Bottom-scroll: just scroll to bottom
                iw:scrollToBottom()
            end
        end
        -- Update button to show current state (ON)
        local btn = state.streamDialog.button_table:getButtonById("scroll_control")
        if btn then
            btn:setText(autoscroll_on, btn.width)
            btn.callback = turnOffAutoScroll
            state.streamDialog:refreshButtons()
        end
    end

    local function restore(input, anchor)
        state.page_top_line = 1
        if state.auto_scroll_active and state.first_content_received then
            if page_scroll then
                applyPageScroll(input, input:getText())
            else
                input:scrollToBottom()
            end
        elseif anchor then
            input.text_widget:moveCursorToCharPos(anchor, 1)
        end
    end

    return {
        labelOn = autoscroll_on,
        labelOff = autoscroll_off,
        disable = turnOffAutoScroll,
        enable = turnOnAutoScroll,
        display = displayContent,
        restore = restore,
    }
end
