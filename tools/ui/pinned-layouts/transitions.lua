local Manager = require("ui/network/manager")
local Translator = require("ui/translator")

-- Keep the real translation request, dialog and cache. No network access.
local function withFixture(run)
    local defer, load = rawget(Manager, "willRerunWhenOnline"), rawget(Translator, "loadPage")
    Manager.willRerunWhenOnline = function() return false end
    Translator.loadPage = function() return { { { "A safe place.", "Anchorage" } }, false, "en" } end
    local ok, err = xpcall(run, debug.traceback)
    Manager.willRerunWhenOnline, Translator.loadPage = defer, load
    if not ok then error(err, 0) end
end

return function(test, session, active)
    local controls, highlight = test.controls, test.reader.highlight
    local function switch()
        controls.tap({ dimen = session().view._pin_buttons.switch }, "Switch channel")
    end
    withFixture(function()
        switch()
        test.await("translated article", function()
            return session() and session().channel == "trans" and test.top() == session().view
        end)
        assert(session().view.text:find("A safe place.", 1, true))
        assert(session().view.scroll_text_w.width == session().column, "Translation changed text inset")
        test.shot("translated")
        local calls, stale, resume = 0
        Manager.willRerunWhenOnline = function(_, callback)
            calls, stale, resume = calls + 1, stale or callback, callback
            return true
        end
        controls.tapText("starts")
        assert(highlight.selected_text == session().selection, "Waiting changed the book selection")
        controls.tapText("starts")
        assert(calls == 2, "Dismissed Wi-Fi prompt blocked retry")
        controls.hold("starts")()
        assert(calls == 3 and highlight.selected_text == session().selection, "Hold failed to restore the prior word")
        stale()
        assert(session().pending and session().pending.deferred and highlight.selected_text == session().selection)
        controls.margin()
        resume()
        assert(not session().pending and highlight.selected_text == session().selection)
        Manager.willRerunWhenOnline = function() return false end
        switch()
        active("Anchorage", false)
        assert(#test.requests == 4, "Cache miss returning from Translate")
        switch()
        Manager.willRerunWhenOnline = function(_, callback) resume = callback return true end
        controls.tapText("starts")
        assert(session().pending.deferred and highlight.selected_text == session().selection)
        resume()
        test.await("Wi-Fi resumed", function()
            return session() and session().text == "starts" and test.top() == session().view
        end)
        assert(highlight.selected_text == session().selection and highlight.selected_text.text == "starts")
        Manager.willRerunWhenOnline = function() return false end
        controls.tapText("Anchorage")
        test.await("original word", function()
            return session() and session().text == "Anchorage" and test.top() == session().view
        end)
        switch()
        active("Anchorage", false)
    end)

    controls.phrase("Anchorage", "starts")
    assert(highlight.highlight_dialog, "No phrase menu")
    assert(#test.requests == 5 and highlight.selected_text.text == "Anchorage starts", "Unexpected phrase")
    test.shot("phrase")
    highlight:onClose()
    test.await("back to panel", function() return session() and test.top() == session().view end)
    controls.tapText("the")
    test.await("missing word", function()
        return session() and session().text == "the" and test.top() == session().view
    end)
    local view = session().view
    assert(view.results[view.dict_index].no_result and not view[1].dock:getButtonById("vocabulary"),
        "An absent article should not offer to save an old definition")
    test.shot("missing")
    controls.tapText("Anchorage")
end
