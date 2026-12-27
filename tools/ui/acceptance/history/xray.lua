local controls = ...
local UI = controls.UI
local Device = controls.Device
local Geom = controls.Geom
local screen = controls.screen
local dir = controls.dir
local top = controls.top
local gesture = controls.gesture
local tap = controls.tap
local button = controls.button
local bounds = controls.bounds
local replace = controls.replace
local book = controls.book
local clear = controls.clear

local function wordAt(text, line_number, from_right)
    local line = assert(text.vertical_string_list[line_number])
    local words = {}
    for offset, word in text.text:sub(line.offset, line.end_offset):gmatch("()(%a+)") do
        words[#words + 1] = { word = word, index = line.offset + offset - 1 }
    end
    local function point(word)
        local x, y = text:_getXYForCharPos(word.index + math.floor(#word.word / 2))
        return Geom:new{ x = text.dimen.x + x, y = text.dimen.y + y + math.floor(text.line_height_px / 2) }
    end
    local index = from_right and #words - 1 or 1
    local first, second = assert(words[index]), assert(words[index + 1])
    local phrase = text.text:sub(first.index, second.index + #second.word - 1)
    return point(first), point(second), first.word, phrase
end

local function selectText(first, last)
    gesture("hold", first)
    if last then gesture("hold_pan", last) end
    gesture("hold_release", last or first)
    UI:forceRePaint()
end

local function checkXray(reader, probe)
    local details = "xray.details/entry-and-details-selection"
    local routes = "xray.details/connections-and-view-settings"
    local Cache = require("koassistant_action_cache")
    local Browser = require("koassistant_xray_browser")
    local plugin = reader.koassistant
    local features = plugin.settings:readSetting("features")
    local original_hook = features.enable_dictionary_hook
    features.enable_dictionary_hook = false
    local base = top()
    plugin:viewCache()
    local unavailable = top()
    assert(unavailable.text:find("No cached content", 1, true))
    probe(routes, "xray-no-cache", bounds(unavailable))
    clear(base)
    local path = book("Harbor")
    local text = ("Reader watches the ships cross the narrow harbour. "):rep(75)
    local json = require("json").encode({type = "fiction", current_state = {summary = text}})
    local now, created = os.time, 1700000000
    replace(os, "time", function(t) if t then return now(t) end return created end, function()
        assert(Cache.setXrayCache(path, json, 1, {model = "local"}))
        created = created + 1
        assert(Cache.setXrayCache(reader.document.file, json, 1, {model = "local"}))
        plugin:viewCache()
    end)
    local selector = top()
    local item = selector.buttontable.buttons_layout[1][1]
    assert(item.text:find("X-Ray", 1, true))
    probe(routes, "xray-cache-choice", bounds(item))
    local categories = tap(item)
    assert(categories == Browser.menu and Browser.ui == reader)
    probe(routes, "xray-cache", categories.item_table[1].text)
    local cached = tap(categories.item_group[1])
    assert(cached == Browser._detail_viewer)
    probe(routes, "xray-cache-details", bounds(cached.scroll_text_w))
    clear(base)
    -- Same unprefixed paragraph as xray.lua: no progress title or blank second line.
    Browser:show({type = "fiction", current_state = {summary = text}},
        {title = "Fixture", enable_emoji = false, plugin = plugin}, reader)
    local viewer = tap(top().item_group[1])
    assert(viewer == Browser._detail_viewer)
    local inner = viewer.scroll_text_w.text_widget
    local dbg = require("dbg")
    local verbose = dbg.v
    local function corners()
        local w, h = screen:getWidth(), screen:getHeight()
        local pixels = {}
        for _, corner in ipairs({{0,0}, {w-1,0}, {0,h-1}, {w-1,h-1}}) do
            pixels[#pixels+1] = screen.bb:getPixel(corner[1], corner[2]):getColor8().a
        end
        return table.concat(pixels, ",")
    end
    local initial = corners()
    local function measure(label, action)
        local refresh = {}
        replace(dbg, "v", function(self, msg, update, ...)
            if msg == "triggering refresh" then
                refresh[#refresh+1] = update.mode .. ":" .. bounds({dimen = update.region})
            end
            return verbose(self, msg, update, ...)
        end, action)
        assert(#refresh > 0, label)
        assert(corners() == initial, label .. " outer corners changed: " .. initial .. " to " .. corners())
        if label:match("^xray%-word%-") then
            local expected = os.getenv("KINDLE_ACCEPT_SIDE") == "base" and "flashui:" or "ui:"
            assert(#refresh == 1 and refresh[1]:sub(1, #expected) == expected, label)
            refresh[1] = refresh[1]:sub(#expected + 1)
        end
        probe(details, label, table.concat(refresh, ";"))
    end
    for _, pos in ipairs({{"left",1}, {"right-two",2}, {"right-three",3}, {"right-four",4},
            {"bottom",inner.lines_per_page}}) do
        local first, last, word, phrase = wordAt(inner, pos[2], pos[2] ~= 1)
        for _, command in ipairs({"dismiss","copy","lookup","translate"}) do
            local name = "xray-" .. pos[1] .. "-" .. command
            local selectedText
            measure(name .. "-menu", function()
                selectText(first, last)
                local popup = assert(viewer._text_selection_popup)
                selectedText = inner._xtext and inner._xtext:getText(inner.highlight_start_idx, inner.highlight_end_idx)
                    or table.concat(inner.charlist, "", inner.highlight_start_idx, inner.highlight_end_idx)
                assert(selectedText:find(phrase, 1, true), selectedText .. " / " .. phrase)
                local box = popup:getContentSize()
                assert(inner.highlight_rects and not box:intersectWith(viewer.titlebar.dimen)
                    and not box:intersectWith(viewer.button_table.dimen))
                bounds({dimen = box})
            end)
            measure(name, function()
                local menu = viewer._text_selection_popup
                if command == "dismiss" then
                    gesture("tap", Geom:new{x=1,y=math.floor(screen:getHeight()/2)})
                    assert(top() == viewer)
                elseif command == "copy" then
                    tap(menu:getButtonById("copy_selection"))
                    assert(Device.input.getClipboardText() == selectedText, name .. " " .. Device.input.getClipboardText() .. " / " .. phrase)
                elseif command == "lookup" then
                    tap(menu:getButtonById("lookup_selection"))
                    local dictionary = assert(reader.dictionary.dict_window)
                    assert(UI:isWidgetShown(dictionary) and dictionary.word == selectedText:match("^%s*(.-)%s*$"), name .. " " .. dictionary.word .. " / " .. phrase)
                else
                    local calls = 0
                    replace(require("koassistant_dialogs"), "executeDirectAction", function(ui, action, selected, config)
                        assert(ui == reader and action.id == "translate" and selected == selectedText)
                        assert(config.features._no_context_available and not config.features.selection_data)
                        calls = calls + 1
                    end, function() tap(menu:getButtonById("translate_selection")) end)
                    assert(calls == 1)
                end
                assert(not UI:isWidgetShown(menu), name)
            end)
            if command == "lookup" then reader.dictionary.dict_window:onClose() end
            clear(viewer)
        end
        measure("xray-word-" .. pos[1], function()
            selectText(first)
            local dictionary = assert(reader.dictionary.dict_window)
            assert(UI:isWidgetShown(dictionary) and dictionary.word == word)
        end)
        reader.dictionary.dict_window:onClose()
        clear(viewer)
    end
    features.enable_dictionary_hook = original_hook
    clear(base)
    G_reader_settings:saveSetting("chat_storage_version", 2)
    local History = require("koassistant_chat_history_manager"):new()
    local Chat = require("koassistant_chat_history_dialog")
    assert(History:saveChatToDocSettings(nil, {document_path = path, id = "harbor", title = "Harbor",
        timestamp = 1700000010, messages = {{role = "assistant", content = "Harbor"}}}))
    Chat:showChatHistoryBrowser(reader, nil, History, {features = {}})
    local history = top()
    local options = tap(history.title_bar.left_button)
    local artifacts = tap(button(options, "Artifacts"))
    local harbor
    for _, row in ipairs(artifacts.item_group) do
        if row.entry.text:find("Harbor") then harbor = row end
    end
    local chooser = tap(assert(harbor))
    local category = tap(button(chooser, "X-Ray"))
    assert(category == Browser.menu and not Browser.ui and Browser.metadata.book_file == path)
    probe(routes, "xray-history", category.item_table[1].text)
    Browser:showMentions()
    assert(top().text == "No book open.")
    probe(routes, "xray-unavailable", bounds(top()))
    clear(category)
    Browser:showSearchResults("No such person")
    local results = top()
    assert(results.item_table[1].text == "No results in this X-Ray")
    probe(routes, "xray-empty-search", results.item_table[1].text)
    clear(base)
    Browser:show({type = "fiction", current_state = {}}, {title = "Empty fixture", enable_emoji = false})
    local blank = tap(top().item_group[1])
    assert(#blank.scroll_text_w.text_widget.vertical_string_list == 0)
    probe(routes, "xray-empty", bounds(blank.scroll_text_w))
end

-- On the aarch64 AppImage the same rounded border occasionally paints 67
-- different corner pixels under LuaJIT, including on the released build.
-- Disabling just paintRoundedCorner does not clear all compiled callers.
-- Interpret the X-Ray sequence on both sides, then restore the engine.
return function(reader, probe)
    local jit = require("jit")
    local enabled = jit.status()
    jit.off()
    jit.flush()
    local restore_upload
    local ok, err = xpcall(function()
        restore_upload = dofile(dir .. "../bb8-upload.lua")(screen)
        checkXray(reader, probe)
    end, debug.traceback)
    if restore_upload then restore_upload() end
    if enabled then jit.on() end
    assert(ok, err)
end
