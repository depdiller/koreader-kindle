local _ = require("koassistant_gettext")
local Constants = require("koassistant_constants")

-- A new answer may replace a waiting frame, a reasoning page, or the
-- preamble before the first tool call. Later searches keep existing answers.
return function(state, settings, stopAnimation, scheduleUIUpdate)
    local function clearPage()
        state.streamDialog._input_widget:setText("", true)
        if state.auto_scroll_active then state.page_top_line = 1 end
    end

    local function startContent()
        if state.first_content_received then return false end
        state.first_content_received = true
        stopAnimation()
        return true
    end

    local function startSearch()
        state.in_web_search_phase = true
        state.web_search_used = true
        if not state.has_post_search_content then state.result_buffer = {} end
        startContent()
        local search = Constants.getEmojiText("🔍", _("Searching the web..."),
            settings and settings.enable_emoji_icons)
        state.streamDialog._input_widget:setText(search, true)
    end

    return function(content, reasoning, sse)
        if type(reasoning) == "string" and #reasoning > 0 then
            table.insert(state.reasoning_buffer, reasoning)
            if startContent() then
                state.in_reasoning_phase = true
                clearPage()
            end
            scheduleUIUpdate()
        end

        if type(content) ~= "string" or #content == 0 then return end
        if sse and content == "__WEB_SEARCH_START__" then
            startSearch()
            return
        end
        if sse and state.in_web_search_phase then
            state.in_web_search_phase = false
            state.has_post_search_content = true
            clearPage()
        end
        if state.in_reasoning_phase then
            state.in_reasoning_phase = false
            clearPage()
        end
        table.insert(state.result_buffer, content)
        state.has_answer_content = true
        if startContent() then clearPage() end
        scheduleUIUpdate()
    end
end
