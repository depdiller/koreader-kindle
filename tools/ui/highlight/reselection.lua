local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Device = require("device")
local screen = Device.screen

return function(controls)
    local reader, point, repaint, gesture = controls.reader, controls.point, controls.repaint, controls.gesture
    local tapButton, select_word = controls.tapButton, controls.select_word
    local coveredSelection, checkClear = controls.coveredSelection, controls.checkClear
    local checkActionHit, measureSelection = controls.checkActionHit, controls.measureSelection

    local function checkReselection()
        local highlight = reader.highlight
        local old = select_word()
        repaint("new-selection-from-menu-start")
        local w, h = screen:getWidth(), screen:getHeight()
        local outside = old:getContentSize()
        local candidate
        for _, band in ipairs({
            { math.floor(h * 0.65), h - 40, math.floor(w * 0.75), w - 12 },
            { math.floor(h * 0.65), h - 40, 12, math.floor(w * 0.25) },
            { 12, math.floor(h * 0.25), math.floor(w * 0.75), w - 12 },
        }) do
            for y = band[1], band[2], 8 do
                for x = band[3], band[4], 8 do
                    local probe = Geom:new{ x = x, y = y }
                    if probe:notIntersectWith(outside) then
                        local page = reader.view:screenToPageTransform(probe)
                        local word = page and reader.document:getWordFromPosition(page, true)
                        local b = word and word.sbox
                        if b and word.word ~= "Reader" and x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then
                            candidate = probe
                            break
                        end
                    end
                end
                if candidate then break end
            end
            if candidate then break end
        end
        assert(candidate, "Fixture has no off-center word outside the selection menu")
        repaint("new-selection-from-menu", function()
            gesture("hold", candidate)
            gesture("hold_release", candidate)
        end)
        local replacement = assert(highlight.highlight_dialog)
        local selection = assert(highlight.selected_text)
        assert(replacement ~= old and not UIManager:isWidgetShown(old) and selection.text ~= "Reader",
            "Holding an off-center word left the old selection open")
        local box = measureSelection(selection, replacement, "highlight-reselection")
        assert(coveredSelection(box, selection.sboxes) == 0, "The replacement menu hides the new word")
        checkActionHit(replacement.buttons[1][1], replacement.buttontable.buttons_layout[1][1])
        UIManager:close(replacement)
        checkClear()
    end

    local function checkDictionaryBypass()
        local assistant = assert(reader.koassistant)
        local settings = assistant.settings
        local before = settings:readSetting("features")
        local features = require("util").tableDeepCopy(before or {})
        features.dictionary_bypass_enabled = true
        features.dictionary_bypass_action = "quick_define"
        settings:saveSetting("features", features)
        assistant:syncDictionaryBypass()
        local network = require("ui/network/manager")
        local run = network.runWhenOnline
        local dictionary = reader.dictionary
        local lookup = dictionary.stardictLookup
        local attempts, lookups = 0, {}
        network.runWhenOnline = function() attempts = attempts + 1 end
        dictionary.stardictLookup = function(_, word) lookups[#lookups + 1] = word end
        local ok, err = pcall(function()
            local panel = select_word()
            repaint("dictionary-bypass-panel")
            local button = assert(panel:getButtonById("lookup_book_selection"))
            repaint("dictionary-explicit-lookup", function() tapButton(button.dimen) end)
            assert(attempts == 0 and lookups[1] == "Reader" and not UIManager:isWidgetShown(panel),
                "Dictionary opened AI instead of the local lookup")
            reader.highlight:clear()

            reader:handleEvent(Event:new("LookupWord", "nested"))
            assert(attempts == 0 and lookups[2] == "nested", "A lookup outside the book opened AI")

            gesture("hold", point)
            reader.highlight:lookupDictWord()
            assert(attempts == 1 and #lookups == 2, "The book word gesture did not use the configured AI action")
            checkClear()
            assert(not next(reader.view.highlight.temp), "Dictionary bypass left painted highlights")
        end)
        dictionary.stardictLookup = lookup
        network.runWhenOnline = run
        settings:saveSetting("features", before)
        assistant:syncDictionaryBypass()
        assert(ok, err)
    end

    checkDictionaryBypass()
    checkReselection()
end
