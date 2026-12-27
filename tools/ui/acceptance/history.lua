local UI = require("ui/uimanager")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local DocSettings = require("docsettings")
local screen = Device.screen
local dir = assert(debug.getinfo(1, "S").source:match("^@(.*/)"))
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local function top()
    UI:forceRePaint()
    return assert(UI:getTopmostVisibleWidget())
end
local function gesture(name, pos)
    UI:sendEvent(Event:new("Gesture", {ges = name, pos = pos, time = time.now()}))
end
local function tap(widget)
    local b = assert(widget.dimen)
    gesture("tap", Geom:new{x = b.x + math.floor(b.w/2), y = b.y + math.floor(b.h/2)})
    return top()
end
local function button(dialog, label)
    local grid = dialog.buttontable or dialog.button_table or dialog
    for _, row in ipairs(grid.buttons_layout) do
        for _, b in ipairs(row) do
            if b.text == label then return b end
        end
    end
    error("Missing " .. label)
end
local function bounds(widget)
    local b = assert((widget.movable or widget).dimen)
    assert(b.w > 0 and b.h > 0 and b.x >= 0 and b.y >= 0
        and b.x + b.w <= screen:getWidth() and b.y + b.h <= screen:getHeight(), tostring(b))
    return table.concat({b.x,b.y,b.w,b.h}, ",")
end
local function replace(owner, key, value, action)
    local old = rawget(owner, key)
    owner[key] = value
    local ok, err = xpcall(action, debug.traceback)
    owner[key] = old
    assert(ok, err and err:match("^[^\n]+"))
end
local function book(name)
    local path = output .. "/" .. name .. ".txt"
    local stream = assert(io.open(path, "w"))
    stream:write(name)
    stream:close()
    return path
end
local function clear(base)
    local closing = {}
    for widget in UI:topdown_widgets_iter() do
        if widget == base then break end
        closing[#closing+1] = widget
    end
    for _, widget in ipairs(closing) do
        if UI:isWidgetShown(widget) then UI:close(widget) end
    end
    assert(top() == base)
end

local function fixedCallback(location, kind, callback, repair, label)
    local ok, err = pcall(callback)
    if os.getenv("KINDLE_ACCEPT_SIDE") == "base" then
        local expected = location .. ": attempt to call local '_' (a " .. kind .. " value)"
        assert(not ok and tostring(err):find(expected, 1, true), tostring(err))
        repair(label, expected)
        return false
    end
    assert(ok, err)
    return true
end

local metadata = "assistant.notebook-and-metadata/book-stars-tags-pins"
local function history(reader, probe, repair)
    local list = "assistant.history/history-detail-save-reopen-and-rename"
    local bulk = "assistant.history/history-bulk-delete-and-retry"
    local Browser = require("koassistant_chat_history_dialog")
    local History = require("koassistant_chat_history_manager"):new()
    local actions = require("koassistant_ui.chat_actions")
    local path = book("North")
    local config = {features = {}}
    G_reader_settings:saveSetting("chat_storage_version", 2)
    G_reader_settings:saveSetting("koassistant_chat_index", {})
    local function open(file)
        Browser:showChatHistoryBrowser(reader, file, History, config)
        return top()
    end
    local empty = open()
    assert(empty.text == "No saved chats found")
    probe(list, "history-empty", empty.text)
    UI:close(empty)
    for i, tag in ipairs({"north", "south"}) do
        assert(History:saveChatToDocSettings(nil, {
            document_path = path, id = tag, title = tag, timestamp = 1700000000 + i,
            model = "local", book_title = "North", tags = {tag},
            messages = {{role = "assistant", content = "A stored answer"}},
        }))
    end
    local menu = open(path)
    assert(#menu.item_table == 2 and menu.item_table[1].text:find("south"))
    probe(list, "history-list", menu.item_table[1].text)
    local function failure(action)
        local flush, hits = DocSettings.flush, 0
        replace(DocSettings, "flush", function(self, ...)
            if self.data.doc_path == path then hits = hits + 1 return nil end
            return flush(self, ...)
        end, action)
        assert(hits == 1, hits)
    end
    local function errorShot(label, expected)
        local notice = top()
        assert(notice.text == expected, tostring(notice.text))
        probe(metadata, label, notice.text)
        UI:close(notice)
    end
    failure(function() actions.toggleStar(path, "north", History) end)
    errorShot("history-star-error", "Failed to star chat")
    assert(History:starChat(path, "north"))
    failure(function() actions.toggleStar(path, "north", History) end)
    errorShot("history-unstar-error", "Failed to unstar chat")
    assert(actions.getStarState(path, "north", History))
    local fixed = fixedCallback("chat_actions.lua:74", "number", function()
        actions.showTags(nil, path, "north", History)
    end, repair, "existing-tag")
    if fixed then
        local tags = top()
        assert(tags.title == "Manage Tags")
        tap(button(tags, "#south"))
        local saved = History:getChatById(path, "north").tags
        assert(#saved == 2 and (saved[1] == "south" or saved[2] == "south"))
        repair("existing-tag", "south saved")
        clear(menu)
        assert(History:removeTagFromChat(path, "north", "south"))
    end
    assert(History:removeTagFromChat(path, "south", "south"))
    clear(menu)
    probe(metadata, "history-existing-tag", table.concat(History:getChatById(path, "north").tags))
    actions.showTags(nil, path, "north", History)
    for _, case in ipairs({{"#south","add"}, {"#north ✕","remove"}}) do
        local tags = top()
        assert(tags.title == "Manage Tags")
        local target
        if case[2] == "add" then
            tap(button(tags, "+ Add new tag"))
            for window in UI:topdown_widgets_iter() do
                if window.title == "New Tag" then
                    window:setInputText("south", true)
                    UI:forceRePaint()
                    target = button(window, "Add")
                    break
                end
            end
        else
            target = button(tags, case[1])
        end
        failure(function() tap(assert(target)) end)
        errorShot("history-tag-" .. case[2], "Failed to " .. case[2] .. " tag")
        assert(table.concat(History:getChatById(path, "north").tags) == "north")
    end
    clear(menu)
    Browser:closeAllDialogs()
    Browser:showChatsByTagBrowser(reader, History, config)
    local tags = top()
    assert(#tags.item_table == 1)
    probe(list, "history-tags", tags.item_table[1].text)
    tap(tags.item_group[1])
    local results = top()
    assert(#results.item_table == 1)
    probe(list, "history-tag-results", results.item_table[1].text)
    Browser:closeAllDialogs()

    Browser:showChatsByDomainBrowser(reader, History, config)
    local domains = top()
    assert(#domains.item_table == 1 and domains.item_table[1].text == "Untagged")
    probe(list, "history-domains", domains.item_table[1].mandatory)
    local untagged = tap(domains.item_group[1])
    assert(#untagged.item_table == 2)
    probe(list, "history-domain-results", untagged.item_table[1].text)
    Browser:closeAllDialogs()

    local function confirmDelete(file, name, choice)
        local current = open(file)
        local dialog = tap(current.title_bar.left_button)
        local confirm = tap(button(dialog, file and "Delete all chats for this book" or "Delete all chats"))
        assert(getmetatable(confirm) == require("ui/widget/confirmbox"))
        local grid = confirm.movable[1][1][3]
        probe(bulk, name, bounds(confirm) .. "/" .. bounds(button(grid, choice)))
        tap(button(grid, choice))
    end
    confirmDelete(path, "bulk-cancel", "Cancel")
    assert(History:getChatById(path, "south"))
    Browser:closeAllDialogs()
    for _, mode in ipairs({"book", "global"}) do
        if mode == "global" then
            assert(History:saveGeneralChat({document_path = "__GENERAL_CHATS__", id = "other", title = "Other",
                timestamp = 1700000003, messages = {{role = "assistant", content = "Answer"}}}))
        end
        failure(function() confirmDelete(mode == "book" and path or nil, "bulk-" .. mode, "Delete") end)
        local warning = top()
        assert(warning.icon == "notice-warning" and History:getChatById(path, "south"))
        probe(bulk, "bulk-error-" .. mode, bounds(warning))
        UI:close(warning)
        Browser:closeAllDialogs()
    end
    confirmDelete(nil, "bulk-retry", "Delete")
    assert(not History:getChatById(path, "north") and not next(History:getChatIndex()))
    probe(bulk, "bulk-success", bounds(top()))
    UI:close(top())
    local schema = require("koassistant_settings_schema")
    local settings = require("koassistant_ui.settings_manager")
    local node = schema
    for _, key in ipairs({"backup_and_reset", "reset_settings", "clear_chat_history"}) do
        local found
        for _, child in ipairs(node.items) do
            if child.id == key then found = child end
        end
        node = assert(found, key)
    end
    local reset = settings:createMenuItem(reader.koassistant, node, schema)
    assert(History:saveChatToDocSettings(nil, {document_path = path, id = "retry", title = "Retry",
        timestamp = 1700000000, messages = {{role = "assistant", content = "Retry"}}}))
    for _, mode in ipairs({"fail", "retry"}) do
        reset.callback()
        local confirm = top()
        assert(getmetatable(confirm) == require("ui/widget/confirmbox"))
        local ok = button(confirm.movable[1][1][3], "OK")
        probe(bulk, "bulk-settings-" .. mode, bounds(confirm) .. "/" .. bounds(ok))
        if mode == "fail" then
            failure(function() tap(ok) end)
            assert(top().icon == "notice-warning" and History:getChatById(path, "retry"))
        else
            tap(ok)
            assert(top().text == "One chat deleted." and not History:getChatById(path, "retry"))
        end
        probe(bulk, "bulk-settings-result-" .. mode, bounds(top()))
        UI:close(top())
    end
end

local function picker(reader, probe)
    local state = "assistant.book-picker/multi-book-selection-and-filters"
    local Picker = require("koassistant_book_picker")
    local history = require("readhistory")
    local entries = {}
    -- Isolate the source list; BookPicker preserves ReadHistory order and has no sort control.
    replace(history, "reload", function(self) self.hist = entries end, function()
        local old = history.hist
        Picker:show()
        local empty = top()
        assert(empty.text == "No books in reading history.")
        probe(state, "picker-empty", empty.text)
        UI:close(empty)
        for i = 1, 40 do
            local file = book(("Volume %02d"):format(41-i))
            local doc = DocSettings:open(file)
            doc:saveSetting("summary", {status = ({"reading", "abandoned", "complete", "reading"})[1+(i-1)%4]})
            doc:saveSetting("percent_finished", i%4 == 0 and 0.8 or 0.3)
            assert(doc:flush())
            entries[i] = {file = file}
        end
        Picker:show()
        history.hist = old
    end)
    local menu = top()
    assert(menu == Picker.current_menu and #menu.item_table == 40)
    assert(menu.item_table[1].text:find("Volume 40") and menu.item_table[40].text:find("Volume 01"))
    probe(state, "picker-first", menu.item_table[1].text)
    menu:onNextPage()
    assert(top() == menu and menu.page == 2)
    probe(state, "picker-second", menu.item_group[1].entry.text)
    for _, item in ipairs({{"Reading",20,"reading"},{"On Hold",10,"on_hold"},{"Finished",10,"finished"},
            {"Finished 75%+",20,"finished_75"},{"All",40,"all"}}) do
        local options = tap(menu.title_bar.left_button)
        local filters = tap(button(options, "Filter…"))
        local label = item[1] .. " (" .. item[2] .. ")"
        tap(button(filters, label))
        assert(Picker._filter == item[3] and #menu.item_table == item[2])
        local names = {}
        for _, row in ipairs(menu.item_table) do names[#names+1] = row.text end
        probe(state, "picker-" .. item[3]:gsub("_","-"), table.concat(names, ","))
    end
end
local function notebook(reader, probe, repair)
    local state = "assistant.notebook-and-metadata/save-target-title-and-notebook-editor"
    local Notebook = require("koassistant_notebook")
    local Manager = require("koassistant_notebook_manager")
    local docs = {}
    local index = {}
    for i, name in ipairs({"Oak", "Pine"}) do
        local path = book(name)
        docs[i] = path
        assert(Notebook.append(Notebook.getPath(path), "# " .. name .. "\n\n## First entry\n\n"
            .. ("A sheltered forest beside the river. "):rep(16) .. "\n\n## Second entry\n\nEnd."))
        index[path] = {modified = 1700000010-i}
    end
    G_reader_settings:saveSetting("koassistant_notebook_index", index)
    Manager:showNotebookBrowser()
    local menu = top()
    assert(#menu.item_table == 2 and menu.item_table[1].text == "Oak")
    probe(state, "notebook-list", menu.item_table[1].text)
    local options = tap(menu.item_group[1])
    probe(state, "notebook-options", bounds(button(options, "View")))
    local viewer = tap(button(options, "View"))
    assert(viewer.simple_view and viewer.text:find("Second entry"))
    viewer:showViewerSettings()
    local settings = top()
    local font = assert(settings:getButtonById("font_size"))
    probe(state, "notebook-settings", bounds(font))
    tap(font)
    for size = 12, 32 do
        if size ~= 12 then viewer:showFontSizeSpinner() end
        local spinner = top()
        assert(spinner.value_min == 12 and spinner.value_max == 32 and spinner.value_step == 1)
        spinner:update(size)
        UI:forceRePaint()
        if size == 12 then probe(state, "notebook-font-picker", bounds(spinner)) end
        local row = spinner.layout[#spinner.layout]
        assert(row[#row].text == "Set")
        tap(row[#row])
        clear(viewer)
        assert(viewer.markdown_font_size == size and viewer.configuration.features.markdown_font_size == size)
        probe(state, "notebook-size-" .. size, size .. "/" .. bounds(viewer.scroll_text_w))
    end
    for _, alignment in ipairs({"right", "left", "justify"}) do
        viewer:showViewerSettings()
        local panel = top()
        local changed = fixedCallback("koassistant_chatgptviewer.lua:5612", "table", function()
            tap(panel:getButtonById("alignment"))
        end, repair, "align-" .. alignment)
        if changed then
            assert(UI:isWidgetShown(panel) and panel:getButtonById("alignment").text:find("Alignment: "))
            assert(viewer.configuration.features.text_align == alignment)
            repair("align-" .. alignment, viewer.text_align)
        end
        clear(viewer)
        assert(viewer.text_align == alignment, tostring(viewer.text_align))
        probe(state, "notebook-" .. alignment, viewer.text_align)
    end
    viewer:onClose()
    assert(top() == menu)
    for _, choice in ipairs({"Cancel","Delete"}) do
        options = tap(menu.item_group[1])
        local confirm = tap(button(options, "Delete Notebook"))
        assert(getmetatable(confirm) == require("ui/widget/confirmbox"))
        local action = button(confirm.movable[1][1][3], choice)
        probe(state, "notebook-" .. choice:lower(), bounds(action))
        tap(action)
        assert(Notebook.exists(docs[1]) == (choice == "Cancel") and Notebook.exists(docs[2]))
    end
    local remaining = top()
    assert(#remaining.item_table == 1 and remaining.item_table[1].text == "Pine")
    probe(state, "notebook-remaining", remaining.item_table[1].text)
end

local function artifacts(reader, probe)
    local state = "assistant.artifacts/collections-artifacts-and-pinned"
    local Browser = require("koassistant_artifact_browser")
    local Pins = require("koassistant_pinned_manager")
    local Cache = require("koassistant_action_cache")
    local plugin = reader.koassistant
    local path = book("Atlas")
    local base = top()
    G_reader_settings:saveSetting("koassistant_artifact_index", {})
    Browser:showArtifactBrowser()
    local empty = top()
    assert(empty.text:find("No artifacts yet.", 1, true))
    probe(state, "artifacts-empty", bounds(empty))
    UI:close(empty)
    Browser:showPinnedList({}, "Pinned", path)
    assert(top().text == "No pinned artifacts.")
    probe(state, "pins-empty", bounds(top()))
    UI:close(top())
    local entries, sections = {}, {}
    for i = 1, 36 do
        local entry = {name = "Survey " .. i, id = "survey-" .. i, result = "Local findings " .. i,
            timestamp = 1700000000 + i, action_text = "Survey", model = "local"}
        entries[i] = entry
        sections[i] = {key = entry.id, label = entry.name, data = entry}
        assert(Pins.addPin(Pins.GENERAL_KEY, entry))
    end
    assert(Pins.addPin(Pins.MULTI_BOOK_KEY, entries[1]))
    assert(Pins.addPin(path, entries[2]))
    replace(os, "time", function() return 1700000000 end, function()
        assert(Cache.setSummaryCache(path, "Atlas summary", 1, {model = "local"}))
    end)
    Browser:showArtifactBrowser()
    local mixed = top()
    assert(#mixed.item_table == 3 and mixed.item_table[3].text:find("Atlas"))
    probe(state, "artifacts-mixed", mixed.item_table[3].mandatory)
    local selector = tap(mixed.item_group[3])
    assert(#selector.buttontable.buttons_layout >= 3)
    probe(state, "artifacts-book", bounds(selector))
    clear(mixed)
    local pins = tap(mixed.item_group[1])
    assert(#pins.item_table == 36 and pins.item_table[1].text:find("Survey 36"))
    probe(state, "pins-long", pins.item_table[1].text)
    pins:onNextPage()
    assert(top() == pins and pins.page == 2)
    probe(state, "pins-second", pins.item_group[1].entry.text)
    local expected = pins.item_group[1].entry.text
    for _, mode in ipairs({"reader","library","reopen"}) do
        local function open()
            local viewer = tap(pins.item_group[1])
            assert(viewer.simple_view and viewer._book_open == (mode == "reader"))
            assert(viewer.title:find(expected, 1, true) and viewer.text:find("Local findings"))
            probe(mode == "reader" and metadata or state, "pinned-" .. mode, viewer.title)
            viewer:onClose()
            assert(top() == pins and pins.page == 2)
        end
        if mode == "reader" then open() else replace(plugin, "ui", {}, open) end
    end
    clear(base)
    local function group(label, show)
        show()
        local panel = top()
        local first = button(panel, "Survey 1")
        assert(first.enabled ~= false and button(panel, "Survey 36"))
        probe(state, "collection-" .. label:gsub("_", "-"), bounds(first))
        local selected = tap(first)
        assert(selected.simple_view and selected.text == "Local findings 1")
        probe(state, "collection-entry-" .. label:gsub("_", "-"), selected.title)
        clear(base)
    end
    for _, key in ipairs({"xray","summary","analyze","key_arguments","discussion_questions","generate_quiz","extract_insights"}) do
        assert(Cache.SECTION_TYPE_LABELS[key])
        group(key, function()
            if key == "xray" then
                Browser:_showSectionXrayGroupPopup(sections, path, "Atlas", plugin)
            else
                Browser:_showSectionGroupPopup(sections, path, "Atlas", plugin, key)
            end
        end)
    end
    group("wiki", function() Browser:_showWikiGroupPopup(sections, path, plugin, "Atlas") end)
    group("pinned", function() Browser:_showPinnedGroupPopup(entries, path, "Atlas") end)
end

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
local function xray(reader, probe)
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

return function(reader, _, probe, finish, repair)
    local base = top()
    for _, run in ipairs({xray, history, picker, notebook, artifacts}) do
        run(reader, probe, repair)
        clear(base)
    end
    dofile(dir .. "history-standalone.lua")(reader, nil, probe, finish)
end
