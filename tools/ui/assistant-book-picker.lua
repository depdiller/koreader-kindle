local Device = require("device")
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReadHistory = require("readhistory")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function tap(widget)
    local box = assert(widget.dimen)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap",
        pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) },
        time = time.now(),
    }))
    UIManager:forceRePaint()
end

local function button(dialog, expected)
    local grid = assert(dialog.buttontable or dialog.button_table, "Missing dialog button table")
    for _, row in ipairs(grid.buttons_layout) do
        for _, widget in ipairs(row) do
            if widget.text == expected then return widget end
        end
    end
    error("Missing button: " .. expected)
end

local function box(widget)
    local dimen = assert(widget.dimen)
    return { dimen.x, dimen.y, dimen.w, dimen.h }
end

local function shownDialog(title)
    for index = #UIManager._window_stack, 1, -1 do
        local widget = UIManager._window_stack[index].widget
        if widget.title == title then return widget end
    end
    error("Dialog is not on screen: " .. title)
end

local function typeText(text)
    UIManager:sendEvent(Event:new("TextInput", text))
    UIManager:forceRePaint()
end

local function writeJson(file, fields)
    local stream = assert(io.open(file, "w"))
    assert(stream:write(require("json").encode(fields), "\n"))
    assert(stream:close())
end

local function seedBook(root, name, title, author, status, progress, timestamp)
    local file = root .. "/" .. name .. ".txt"
    local stream = assert(io.open(file, "w"))
    assert(stream:write("A local book for the KOAssistant picker: ", title, "\n"))
    assert(stream:close())
    local settings = DocSettings:open(file)
    settings:saveSetting("doc_props", { title = title, authors = author, display_title = title })
    settings:saveSetting("summary", { status = status })
    settings:saveSetting("percent_finished", progress)
    settings:flush()
    assert(ReadHistory:addItem(file, timestamp))
    return file
end

return function(reader, _, output, done)
    local Screen = Device.screen
    local assistant = reader.koassistant
    local NetworkMgr = require("ui/network/manager")
    local BookPicker = require("koassistant_book_picker")
    local old_online = NetworkMgr.runWhenOnline
    local online_checks = 0
    local records = {}
    local function record(label, fields)
        fields.event = label
        records[#records + 1] = fields
        assert(Screen:shot(output .. "/book-picker-" .. label .. ".png") ~= false)
    end
    local original_document = reader.document
    local function list(menu)
        local labels = {}
        for _, item in ipairs(menu.item_table) do labels[#labels + 1] = item.text end
        return labels
    end
    local function row(menu, title)
        for _, item in ipairs(menu.item_group) do
            if item.entry.text:find(title, 1, true) then return item end
        end
        error("Missing rendered row: " .. title)
    end

    local ok, err = xpcall(function()
        local books = output .. "/picker-books"
        assert(require("libs/libkoreader-lfs").mkdir(books))
        seedBook(books, "HarborManual", "Harbor Manual", "Mira", "reading", 0.30, 1700000004)
        seedBook(books, "TideAtlas", "Tide Atlas", "Harbor Guild", "complete", 1, 1700000003)
        seedBook(books, "HarborLog", "Harbor Log", "James", "abandoned", 0.4, 1700000002)
        local missing = seedBook(books, "HarborMissing", "Harbor Missing", "Mira", "complete", 1, 1700000001)
        assert(os.remove(missing))
        writeJson(output .. "/picker-history.json", dofile(DataStorage:getDataDir() .. "/history.lua"))

        NetworkMgr.runWhenOnline = function(_, callback)
            online_checks = online_checks + 1
            assert(online_checks == 1, "The fixture only allows the composer readiness check")
            return callback()
        end
        UIManager:sendEvent(Event:new("KOAssistantMultiBookActions"))
        UIManager:forceRePaint()
        local menu = assert(BookPicker.current_menu, "Integrated Book Picker entry did not open")
        assert(UIManager:isWidgetShown(menu))
        record("history", { title = menu.title_bar.title_widget.text, labels = list(menu) })

        local function options()
            tap(menu.title_bar.left_button)
            return assert(menu._assistant_submenu, "Picker options did not open")
        end

        local first_options = options()
        local unavailable = button(first_options, "Confirm Selection (0)")
        assert(unavailable.enabled == false, "Confirmation must require at least two books")
        tap(button(first_options, "Search…"))
        local search = shownDialog("Search by title or author")
        assert(search:isKeyboardVisible(), "Search opened without the keyboard")
        typeText("hArBoR")
        local submit = button(search, "Search")
        local keyboard = search._input_widget:getKeyboardDimen()
        record("search", { query = search:getInputText(), keyboard = search:isKeyboardVisible(),
            keyboard_top = Screen:getHeight() - keyboard.h, submit = box(submit) })
        tap(submit)
        assert(not UIManager:isWidgetShown(search) and not search:isKeyboardVisible())
        record("matches", { title = menu.title_bar.title_widget.text, labels = list(menu) })

        tap(row(menu, "Harbor Manual"))
        tap(button(options(), "Filter…"))
        local filter = assert(menu._assistant_submenu, "Picker status filter did not open")
        local finished = button(filter, "Finished (1)")
        record("filter", { title = filter.title, finished = finished.text, control = box(finished) })
        tap(finished)
        assert(not UIManager:isWidgetShown(filter))
        record("finished", { title = menu.title_bar.title_widget.text, labels = list(menu) })
        tap(row(menu, "Tide Atlas"))
        record("chosen", { title = menu.title_bar.title_widget.text, labels = list(menu) })

        tap(button(options(), 'Search: "harbor"'))
        local cancel_search = shownDialog(search.title)
        assert(cancel_search:isKeyboardVisible(), "Reopened search lost the keyboard")
        typeText(" changed")
        tap(button(cancel_search, "Cancel"))
        assert(not UIManager:isWidgetShown(cancel_search) and not cancel_search:isKeyboardVisible())
        record("cancel-search", { title = menu.title_bar.title_widget.text, labels = list(menu), query = BookPicker._search_string })

        tap(button(options(), "Confirm Selection (2)"))
        local composer = assert(assistant.current_input_dialog, "Selection did not open the integrated composer")
        assert(not UIManager:isWidgetShown(menu) and BookPicker.current_menu == nil)
        assert(composer:getInputText() == "" and UIManager:isWidgetShown(composer))
        record("composer", { title = composer.title, readiness_checks = online_checks })
        tap(composer._input_widget)
        assert(composer:isKeyboardVisible(), "The composer input target did not bring up a keyboard")
        typeText("Compare the maps.")
        assert(composer:getInputText() == "Compare the maps.", "The input event did not reach the composer")
        -- Close the keyboard before opening the action utilities so their full menu is visible.
        composer:onCloseKeyboard()
        tap(composer.title_bar.left_button)
        local utility = assert(composer._assistant_submenu)
        local more = button(utility, "Show More Actions…")
        record("composer-options", { option = more.text, draft = composer:getInputText(), control = box(more) })
        tap(more)
        local expanded = assert(assistant.current_input_dialog, "Utilities lost the composer")
        assert(expanded ~= composer and not UIManager:isWidgetShown(utility) and not UIManager:isWidgetShown(composer))
        record("composer-expanded", { title = expanded.title, draft = expanded:getInputText() })
        tap(expanded.title_bar.right_button)
        assert(assistant.current_input_dialog == nil and not UIManager:isWidgetShown(expanded))
        assert(UIManager:getTopmostVisibleWidget() == reader and reader.document == original_document,
            "Closing the composer did not return to the same reader")
        record("reader", { return_to_reader = true, readiness_checks = online_checks })
        writeJson(output .. "/book-picker.json", records)
    end, debug.traceback)
    NetworkMgr.runWhenOnline = old_online
    done(ok, err)
end
