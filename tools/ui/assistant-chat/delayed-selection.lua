local controls = ...

return function(reader)
    local ReaderUI = require("apps/reader/readerui")
    local NetworkMgr = require("ui/network/manager")
    local Dialogs = require("koassistant_dialogs")
    local assistant = reader.koassistant
    local old_actions = assistant.settings:readSetting("highlight_menu_actions")
    local old_buttons = {}
    local registered = reader.highlight._highlight_buttons
    for id, callback in pairs(registered) do old_buttons[id] = callback end
    local original_reader, original_document = ReaderUI.instance, reader.document
    local original_network = NetworkMgr.runWhenOnline
    local original_extract = Dialogs.extractSurroundingContext
    local original_execute = rawget(assistant, "executeQuickAction")
    local ok, err = xpcall(function()
        assistant.settings:saveSetting("highlight_menu_actions", { "quick_define", "explain" })
        assistant:registerHighlightMenuActions()
        local pending, dispatched
        NetworkMgr.runWhenOnline = function(_, callback) pending = callback end
        Dialogs.extractSurroundingContext = function(owner, quote)
            assert(owner == reader and quote == "Original passage")
            return "Original nearby text"
        end
        assistant.executeQuickAction = function(_, action, quote, _, selection, nearby)
            assert(quote == "Original passage" and selection.text == quote and selection.pos0 == 42)
            assert(nearby == "Original nearby text")
            dispatched = action.id
        end
        for _, name in ipairs{ "quick_define", "explain" } do
            local factory
            for id, callback in pairs(registered) do
                if id:match("^90_%d%d_koassistant_" .. name .. "$") then factory = callback break end
            end
            assert(factory, "Selection action missing: " .. name)
            local function tapSelection()
                local highlight = {
                    selected_text = { text = "Original passage", pos0 = 42 },
                    onClose = function(self) self.selected_text = nil end,
                }
                pending, dispatched = nil, nil
                factory(highlight).callback()
                assert(not highlight.selected_text, "Selection overlay stayed open")
                return assert(pending, "Selection action never reached the network boundary")
            end

            tapSelection()()
            assert(dispatched == name, "Original selection was lost on reconnection")
            local finish_old_request = tapSelection()
            ReaderUI.instance, reader.document = {}, nil
            finish_old_request()
            assert(not dispatched, "Old selection dispatched after closing the original Reader: " .. name)
            ReaderUI.instance, reader.document = original_reader, original_document
            local finish_replaced_request = tapSelection()
            reader.document = { file = "/different.epub" }
            finish_replaced_request()
            assert(not dispatched, "Old selection dispatched against a different document: " .. name)
            reader.document = original_document
        end
    end, debug.traceback)
    ReaderUI.instance, reader.document = original_reader, original_document
    NetworkMgr.runWhenOnline = original_network
    Dialogs.extractSurroundingContext = original_extract
    assistant.executeQuickAction = original_execute
    assistant.settings:saveSetting("highlight_menu_actions", old_actions)
    for id in pairs(registered) do registered[id] = nil end
    for id, callback in pairs(old_buttons) do registered[id] = callback end
    assert(ok, err)
end
