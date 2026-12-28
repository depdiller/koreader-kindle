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
        test.shot("translated")
        switch()
        active("Anchorage", false)
        assert(#test.requests == 4, "Cache miss returning from Translate")
    end)

    controls.phrase("Anchorage", "starts")
    assert(highlight.highlight_dialog, "No phrase menu")
    assert(#test.requests == 4 and highlight.selected_text.text == "Anchorage starts", "Unexpected phrase")
    test.shot("phrase")
    highlight:onClose()
    test.await("back to panel", function() return session() and test.top() == session().view end)
    controls.hold("the")()
    test.await("missing word", function()
        return session() and session().text == "the" and test.top() == session().view
    end)
    local view = session().view
    assert(view.results[view.dict_index].no_result and not view[1].dock:getButtonById("vocabulary"),
        "An absent article should not offer to save an old definition")
    test.shot("missing")
    controls.hold("Anchorage")()
end
