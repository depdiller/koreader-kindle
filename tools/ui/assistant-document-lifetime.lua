local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local ReaderUI = require("apps/reader/readerui")
local time = require("ui/time")
local collect = dofile(assert(os.getenv("KINDLE_UI_DIR")) .. "/window-stack/retention.lua")

local function tap(button)
    local box = button.dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) },
        time = time.now(),
    }))
    UIManager:forceRePaint()
end

return function(original, output, finish)
    local single = assert(os.getenv("KINDLE_ASSISTANT_SINGLE_BOOK"))
    local epub = assert(os.getenv("KINDLE_ASSISTANT_FLOW_BOOK"))
    local extractor = require("koassistant_context_extractor")
    local browser = require("koassistant_xray_browser")
    local cache = require("koassistant_action_cache")
    local json = require("json")
    local watched = setmetatable({}, { __mode = "v" })
    local state = {}

    local function write(name, value)
        local file = assert(io.open(output .. "/" .. name, "wb"))
        assert(file:write(value))
        file:close()
    end

    local function check(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then finish(false, err) end
    end

    local function untilReady(predicate, thenDo, reason, seconds)
        local deadline = time.now() + time.s(seconds or 4)
        local function poll()
            check(function()
                if predicate() then
                    thenDo()
                elseif time.now() < deadline then
                    UIManager:scheduleIn(0.05, poll)
                else
                    error(type(reason) == "function" and reason() or reason)
                end
            end)
        end
        UIManager:tickAfterNext(poll)
    end

    local function open(path, thenDo)
        ReaderUI.instance:switchDocument(path)
        untilReady(function()
            local current = ReaderUI.instance
            return current and current.document and current.document.file == path
                and UIManager:getTopmostVisibleWidget() == current
        end, function() thenDo(ReaderUI.instance) end, "Fixture Reader did not open: " .. path)
    end

    local function capture(reader, label, extract)
        local before = reader.document:getXPointer()
        local page = reader:getCurrentPage()
        local text = assert(extract())
        local after = reader.document:getXPointer()
        state[label] = {
            pages = reader.document.info.number_of_pages, page = page, before = before, after = after,
            hidden = not not reader.document:hasHiddenFlows(), bytes = #text,
        }
        assert(before == after and page == reader:getCurrentPage(), "Extracting " .. label .. " moved Reader")
        assert(#text > 0, "Extracting " .. label .. " returned no text")
        write(label .. ".txt", text)
    end

    local function fullText(reader, label)
        capture(reader, label, function()
            local extracted = extractor:new(reader, { enable_book_text_extraction = true }):getFullDocumentText()
            assert(not extracted.disabled and not extracted.truncated)
            return extracted.text
        end)
    end

    local function retainedReaders()
        local remaining, target = {}, {}
        for label, widget in pairs(watched) do target[widget] = label end
        local queue, seen = {}, {}
        local function visit(value, path)
            local kind = type(value)
            if (kind == "table" or kind == "function") and not seen[value] then
                seen[value] = true
                queue[#queue + 1] = { value, path }
            end
        end
        visit(UIManager, "UIManager")
        visit(package.loaded, "package.loaded")
        visit(_G, "_G")
        local index = 1
        while queue[index] and index <= 30000 do
            local item = queue[index]
            local object, path = item[1], item[2]
            index = index + 1
            if target[object] and not remaining[target[object]] then
                remaining[target[object]] = path
            end
            if type(object) == "table" then
                local meta = getmetatable(object)
                if type(meta) == "table" then visit(meta, path .. " (metatable)") end
                local mode = type(meta) == "table" and meta.__mode or ""
                for key, child in pairs(object) do
                    if not mode:find("k", 1, true) then visit(key, path .. " (key)") end
                    if not mode:find("v", 1, true) then visit(child, path .. "." .. tostring(key)) end
                end
            else
                local upvalue = 1
                while true do
                    local name, child = debug.getupvalue(object, upvalue)
                    if not name then break end
                    visit(child, path .. " (" .. name .. ")")
                    upvalue = upvalue + 1
                end
            end
        end
        for label in pairs(watched) do remaining[label] = remaining[label] or "unresolved" end
        state.closed.remaining = remaining
        write("assistant-document-retained.json", json.encode(state) .. "\n")
        return "Document close retained the Reader or a window: " .. json.encode(remaining)
    end

    local function inspectEpub(reader)
        if reader.rolling.hide_nonlinear_flows then reader.rolling:onToggleHideNonlinear() end
        assert(not reader.document:hasHiddenFlows() and reader.document.info.number_of_pages >= 3)
        reader.rolling:onGotoPage(2)
        fullText(reader, "all-flow")
        reader.rolling:onToggleHideNonlinear()
        assert(reader.document:hasHiddenFlows(), "EPUB does not exercise a hidden nonlinear spine item")
        fullText(reader, "visible-flow")

        assert(cache.setXrayCache(epub, json.encode{
            type = "fiction",
            characters = { { name = "Reader", description = "The Reader searches the harbour." } },
        }, 1, { full_document = true }))
        reader.koassistant.settings:saveSetting("dictionary_popup_actions", { "dictionary", "xray_lookup" })
        reader.dictionary:showDict("Reader", {
            { dict = "Fixture", word = "Reader", definition = "The fixture Reader." },
            { dict = "Second fixture", word = "Reader", definition = "The person reading." },
        })
        local dictionary = assert(reader.dictionary.dict_window)
        UIManager:forceRePaint()
        tap(assert(dictionary.button_table:getButtonById("koa_dictionary_more")))
        local actions = assert(dictionary._assistant_actions_menu)
        tap(assert(actions:getButtonById("koa_dictionary_xray_lookup")))
        local details = assert(browser._detail_viewer)
        local menu = assert(browser.menu)
        state.lookup = {
            dictionary_source = browser._cleanup_widgets[1] == dictionary,
            visible_detail = UIManager:getTopmostVisibleWidget() == details,
            actions_closed = not UIManager:isWidgetShown(actions),
        }
        assert(state.lookup.dictionary_source and state.lookup.visible_detail and state.lookup.actions_closed)
        Device.screen:shot(output .. "/dictionary-xray.png")
        capture(reader, "xray-flow", function()
            return browser:_getChapterText{ start_page = 1, end_page = reader.document.info.number_of_pages }
        end)
        watched.reader, watched.document, watched.plugin = reader, reader.document, reader.koassistant
        watched.details, watched.menu, watched.dictionary, watched.actions = details, menu, dictionary, actions
        open(single, function(current)
            local retained = 0
            state.closed = {
                replaced_by_book = current.document.file == single,
                browser_detached = not browser.ui and not browser.menu and not browser._detail_viewer,
                dictionary_hidden = not UIManager:isWidgetShown(watched.dictionary),
                details_hidden = not UIManager:isWidgetShown(watched.details),
                menu_hidden = not UIManager:isWidgetShown(watched.menu),
            }
            untilReady(function()
                collect()
                retained = 0
                for _ in pairs(watched) do retained = retained + 1 end
                return retained == 0
            end, function()
                state.closed.retained = retained
                write("assistant-document.json", json.encode(state) .. "\n")
                print("ASSISTANT_DOCUMENT_LIFETIME_OK")
                finish(true)
            end, retainedReaders, 2)
        end)
    end

    check(function()
        assert(original == ReaderUI.instance)
        open(single, function(reader)
            assert(reader.document.info.number_of_pages == 1, "The single-page book reflowed to more than one page")
            fullText(reader, "single")
            open(epub, function()
                -- Reader startup schedules KOAssistant registration through 5s.
                -- Exercise steady-state teardown with those callbacks already run.
                UIManager:scheduleIn(5.25, function()
                    check(function() inspectEpub(ReaderUI.instance) end)
                end)
            end)
        end)
    end)
end
