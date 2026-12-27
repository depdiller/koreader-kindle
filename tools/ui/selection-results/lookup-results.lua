local NetworkMgr = require("ui/network/manager")
local Trapper = require("ui/trapper")
local Translator = require("ui/translator")
local UIManager = require("ui/uimanager")

return function(session, original_stardict, original_defer, default_action, checkDictionary)
    local dictionary, point, top, tap = session.dictionary, session.point, session.top, session.tap
    local gesture, selectWord, pressIcon = session.gesture, session.selectWord, session.pressIcon
    local assertCleared, closeResult = session.assertCleared, session.closeResult
    local closeMessage = session.closeMessage

    local mode, deferred
    dictionary.startSdcv = function()
        return { { dict = "Fixture", word = "Reader", definition = "One who reads." } }
    end
    Trapper.dismissableRunInSubprocess = function()
        local language = mode == "malformed-language" and {} or "en"
        return mode ~= "interrupted", mode == "failed" and {} or { { { "Translated text.", "Reader" } }, nil, language }
    end
    NetworkMgr.willRerunWhenOnline = function() return false end
    NetworkMgr.runWhenOnline = function(_, run) run() end

    checkDictionary(session, original_stardict)

    pressIcon("hl.translate")
    local result = top()
    assert(result.context and result.context.original == "Reader", "Missing Translate result")
    closeResult("translate", function() result:onClose() end)

    mode = "malformed-language"
    pressIcon("hl.translate")
    result = top()
    assert(result.context and result.context.original == "Reader", "Invalid detected language prevented translation")
    closeResult("translate-malformed-language", function() result:onClose() end)

    mode = "failed"
    pressIcon("hl.translate")
    closeResult("translate-failed", function() closeMessage("Translation failed.") end)
    gesture("tap", point)
    assertCleared("Tap after failed Translate")

    mode = "interrupted"
    pressIcon("hl.translate")
    closeResult("translate-cancel", function() closeMessage("Translation interrupted.") end)
    G_reader_settings:saveSetting("default_highlight_action", "translate")
    assert(not selectWord(), "Hold Translate opened a selection menu")
    closeResult("translate-hold-cancel", function() closeMessage("Translation interrupted.") end)
    mode = "failed"
    assert(not selectWord(), "Hold Translate opened a selection menu")
    closeResult("translate-hold-failed", function() closeMessage("Translation failed.") end)
    gesture("tap", point)
    assertCleared("Tap after interrupted Hold Translate")
    G_reader_settings:saveSetting("default_highlight_action", default_action)

    mode = nil
    NetworkMgr.willRerunWhenOnline = function(_, run)
        deferred = run
        return true
    end
    pressIcon("hl.translate")
    assertCleared("Pending Wi-Fi")
    assert(deferred, "Translate did not defer the request")()
    result = top()
    assert(result.context and result.context.original == "Reader")
    UIManager:forceRePaint()
    tap(result.titlebar.left_button)
    local translate_menu = assert(result.child)
    assert(translate_menu:getButtonById("book_note"), "Deferred Translate lost its source actions")
    assert(translate_menu:onClose() and top() == result)
    closeResult("translate-after-wifi", function() result:onClose() end)

    deferred = nil
    Translator:showTranslation("Reader", true, nil, nil, true)
    local ReaderUI = require("apps/reader/readerui")
    local open_reader = ReaderUI.instance
    ReaderUI.instance = nil
    local invoked, failure = pcall(deferred)
    ReaderUI.instance = open_reader
    assert(invoked, failure)
    assertCleared("Deferred translation after the book closes")

    NetworkMgr.willRerunWhenOnline = original_defer
end
