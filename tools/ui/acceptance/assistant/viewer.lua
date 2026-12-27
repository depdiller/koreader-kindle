local controls = ...
local Device = controls.Device
local UIManager = controls.UIManager
local tapButton = controls.tapButton
local top = controls.top
local layout = controls.layout
local named = controls.named
local editorWidget = controls.editorWidget
local closeTo = controls.closeTo

local function checkScroll(viewer, markdown, repair)
    local schedule, task = UIManager.scheduleIn
    function UIManager:scheduleIn(delay, callback, ...)
        if delay == 0.1 then
            assert(not task, "Duplicate delayed scroll")
            task = callback
        end
        return schedule(self, delay, callback, ...)
    end
    local ok, err = pcall(viewer.update, viewer, viewer.text, true)
    UIManager.scheduleIn = schedule
    if not ok then error(err, 0) end
    assert(task, "No delayed scroll")
    top()
    UIManager:close(viewer)
    local queued = UIManager:unschedule(task)
    -- Simulate a callback already dequeued at close and a replacement scroll widget.
    local calls = 0
    local function called() calls = calls + 1 end
    viewer.scroll_text_w = { scrollToRatio = called, scrollToBottom = called }
    task()
    repair("closed-scroll-" .. (markdown and "markdown" or "plain"),
        "queued=" .. tostring(queued) .. " calls=" .. calls)
end

return function(reader, probe, repair)
    local Viewer = require("koassistant_chatgptviewer")
    local url = "https://example.org/ocean"
    local text = "A **current** and a [source](" .. url .. ")."
    local languages = require("koassistant_languages").getAllIds()
    local function show(body, markdown)
        local history = require("koassistant_message_history"):new()
        history:addUserMessage("What is a current?")
        history:addAssistantMessage(body)
        local viewer = Viewer:new{
            title = "Chat", text = body, original_history = history,
            original_highlighted_text = ("Currents carry heat across the ocean. "):rep(80),
            configuration = { features = { render_markdown = markdown,
                response_language = languages[#languages], enable_web_search = true,
                _compose_nearby_text = "Nearby water and wind." } },
            _plugin = { getCombinedLanguages = function() return languages end },
            onAskQuestion = function() end,
        }
        UIManager:show(viewer)
        assert(top() == viewer and viewer.text:find(body, 1, true))
        return viewer
    end
    local v = show("Short answer.", false)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "plain-short", layout(v))
    UIManager:close(v)
    v = show("مختصر مفيد — Mixed English, русский и مصدر 20٪.", true)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "mixed-rtl", layout(v))
    UIManager:close(v)
    v = show(text, true)
    local scroll = v.scroll_text_w
    assert(scroll.htmlbox_widget)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "markdown-link", layout(v))
    local link = assert(scroll.html_link_tapped_callback or scroll.htmlbox_widget.html_link_tapped_callback)
    link({uri = url})
    local dialog = top()
    assert(dialog.title:find(require("ui/bidi").url(url), 1, true), dialog.title .. " " .. layout(dialog))
    probe("assistant.viewer/links-and-choice-dialogs", "reader-link", layout(dialog))
    tapButton(named(dialog, "Copy"))
    assert(Device.input.getClipboardText() == url)
    closeTo(v)
    link({uri = url})
    tapButton(named(top(), "Cancel"))
    assert(top() == v)
    probe("assistant.viewer/links-and-choice-dialogs", "link-cancel", layout(v))
    UIManager:close(v)

    local body = (text .. "\n\n"):rep(60)
    for _, markdown in ipairs({false, true}) do
        checkScroll(show(body, markdown), markdown, repair)
    end
    v = show(body, false)
    assert(v.scroll_text_w.text_widget and v.scroll_text_w.v_scroll_bar.high < 1)
    v.scroll_text_w:scrollToBottom()
    top()
    assert(v.scroll_text_w.v_scroll_bar.high == 1)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "plain-long", layout(v))
    UIManager:close(v)
    v = show(body, true)
    assert(v.scroll_text_w.v_scroll_bar.high < 1)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "markdown-long", layout(v))
    tapButton(v.button_table:getButtonById("chat_actions"))
    local menu = assert(v._actions_menu)
    probe("assistant.viewer/more-copy-view-settings-and-language", "more", layout(menu))
    tapButton(menu:getButtonById("view_settings"))
    local settings = assert(v._actions_menu)
    assert(settings.title == "View settings")
    probe("assistant.viewer/more-copy-view-settings-and-language", "view-settings", layout(settings))
    closeTo(v)
    tapButton(v.button_table:getButtonById("copy_chat"))
    assert(Device.input.getClipboardText() == body and top().text == "Copied")
    probe("assistant.viewer/more-copy-view-settings-and-language", "copy", top().text)
    closeTo(v)
    tapButton(v._titlebar.left_button)
    local picker = assert(v._actions_menu)
    probe("assistant.viewer/more-copy-view-settings-and-language", "languages", layout(picker))
    tapButton(picker:getButtonById("more_languages"))
    local all = assert(v._actions_menu)
    assert(all.cropping_widget and UIManager:isWidgetShown(picker))
    probe("assistant.viewer/more-copy-view-settings-and-language", "languages-all", layout(all))
    closeTo(v)
    v:showAttachedPassage()
    local quote = top()
    assert(quote.text:find("Currents carry heat", 1, true))
    probe("assistant.viewer/request-options-quote-and-source", "source", layout(quote))
    local bar = assert(quote.scroll_text_w.v_scroll_bar)
    assert(bar.high < 1)
    quote.scroll_text_w:scrollToRatio(1)
    top()
    assert(bar.high == 1)
    probe("assistant.viewer/request-options-quote-and-source", "source-bottom", layout(quote))
    closeTo(v)
    v:askAnotherQuestion()
    local reply = editorWidget()
    assert(reply._input_widget)
    reply:setInputText("Follow up", true)
    probe("assistant.composer/ask-reply-compose-rotate-and-restore", "reply", reply:getInputText())
    closeTo(reader)
end
