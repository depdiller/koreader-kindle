local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture = ...
local tapCenter = fixture.controls.tapCenter

return function(reader, nextStep, finish)
    local browser = require("koassistant_xray_browser")
    local cache = require("koassistant_action_cache")
    local file = reader.document.file
    local xray = require("json").encode{
        type = "fiction",
        characters = { { name = "Reader", description = "A reader from the fixture." } },
    }
    assert(cache.setXrayCache(file, xray, 1, { full_document = true }))
    local settings = reader.koassistant.settings
    local previous_actions = settings:readSetting("dictionary_popup_actions")
    settings:saveSetting("dictionary_popup_actions", { "dictionary", "xray_lookup" })

    local windows = setmetatable({}, { __mode = "v" })
    local function lookup(word, found)
        reader.dictionary:showDict(word, {
            { dict = "Fixture", word = word, definition = "First definition." },
            { dict = "Other fixture", word = word, definition = "Second definition." },
        })
        local dictionary = assert(reader.dictionary.dict_window)
        windows[word] = dictionary
        UIManager:forceRePaint()
        local trigger = assert(dictionary.button_table:getButtonById("koa_dictionary_more"))
        tapCenter(trigger.dimen)
        local menu = assert(dictionary._assistant_actions_menu)
        UIManager:forceRePaint()
        tapCenter(assert(menu:getButtonById("koa_dictionary_xray_lookup")).dimen)
        assert(not UIManager:isWidgetShown(menu))
        local result = UIManager:getTopmostVisibleWidget()
        if found then
            assert(result == browser._detail_viewer and browser.menu and browser._cleanup_widgets[1] == dictionary,
                "X-Ray lost its Dictionary source for book search")
            windows.detail = result
            local document = reader.document
            local last_page = document.info.number_of_pages
            local pointer = document:getXPointer()
            local text = browser:_getChapterText{ start_page = 1, end_page = last_page }
            assert(text:find("Harbour marks the end of the passage.", 1, true),
                "X-Ray missed text on the last page")
            assert(document:getXPointer() == pointer, "X-Ray extraction moved the reading position")
        else
            assert(result.text and result.text:find(word, 1, true) and not browser.menu,
                "A missing X-Ray entry did not show the no-results notice")
            UIManager:close(result)
        end
        -- This lookup has no book selection. Avoid the upstream unhighlight timer
        -- holding the Dictionary until after the immediate weak-reference check.
        dictionary:onClose(true)
        assert(not UIManager:isWidgetShown(dictionary) and not reader.dictionary.dict_window)
    end

    local function afterRelease(key, step)
        -- Visibility must change synchronously. Check Lua reachability after
        -- gesture dispatch, repaint and input-loop temporaries have unwound.
        -- LuaJIT can keep a constant from a compiled trace alive. Drop traces
        -- before testing reachability from the live window graph.
        local jit = require("jit")
        local deadline = time.now() + time.s(1)
        local function check()
            local ok, err = xpcall(function()
                UIManager:forceRePaint()
                jit.flush()
                collectgarbage("collect")
                collectgarbage("collect")
                if not windows[key] then
                    step()
                elseif time.now() < deadline then
                    UIManager:scheduleIn(0.05, check)
                else
                    error("X-Ray retained closed widget: " .. key)
                end
            end, debug.traceback)
            if not ok then finish(false, err) end
        end
        UIManager:tickAfterNext(check)
    end

    lookup("Missing", false)
    afterRelease("Missing", function()
        lookup("Reader", true)
        afterRelease("Reader", function()
            UIManager:close(browser._detail_viewer)
            UIManager:close(browser.menu)
            assert(not browser._detail_viewer and not browser.menu, "Closed X-Ray is still registered")
            afterRelease("detail", function()
                if previous_actions then
                    settings:saveSetting("dictionary_popup_actions", previous_actions)
                else
                    settings:delSetting("dictionary_popup_actions")
                end
                assert(cache.clearXrayCache(file))
                nextStep()
            end)
        end)
    end)
end
