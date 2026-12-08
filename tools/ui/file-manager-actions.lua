local Device = require("device")
local Event = require("ui/event")
local FileManager = require("apps/filemanager/filemanager")
local Geom = require("ui/geometry")
local NetworkMgr = require("ui/network/manager")
local ReadHistory = require("readhistory")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local names = {
    "Ada Finch - Tide Atlas of Harbours and River Crossings in the Northern Provinces and Along the Atlantic Coast.epub",
    "Ben Marsh - River Notes.epub",
}
local folder = "Empty folder"
local compare = "Compare with KOAssistant"
local Screen = Device.screen

local function button(dialog, label)
    local grid = assert(dialog.buttontable or dialog.button_table, "Missing visible button table")
    for _, row in ipairs(grid.buttons_layout) do
        for _, widget in ipairs(row) do
            if widget.text == label then return widget end
        end
    end
end

local function run(manager, output, mark, network)
    local directory = assert(os.getenv("KINDLE_FILE_ACTION_BOOKS"))
    local assistant = assert(manager.koassistant)
    local chooser = manager.file_chooser
    local trace = { root = directory, events = {} }
    local function record(fields)
        assert(FileManager.instance == manager and ReaderUI.instance == nil and #ReadHistory.hist == 0,
            "The library was replaced or a book was opened")
        fields.library = true
        fields.reader = false
        fields.history = #ReadHistory.hist
        trace.events[#trace.events + 1] = fields
        if fields.event ~= "input" then
            assert(Screen:shot(output .. "/file-actions-" .. fields.event .. ".png") ~= false)
        end
    end
    local function touch(kind, widget, label)
        local d = assert(widget.dimen, "Unpainted control: " .. label)
        local x, y = d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2)
        assert(d.w > 0 and d.h > 0 and x >= 0 and x < Screen:getWidth() and y >= 0 and y < Screen:getHeight(),
            string.format("Off-screen %s at (%d,%d) size (%d,%d)", label, d.x, d.y, d.w, d.h))
        record{ event = "input", gesture = kind, label = label, hit = { x, y }, bounds = { d.x, d.y, d.w, d.h } }
        UIManager:sendEvent(Event:new("Gesture", { ges = kind, pos = Geom:new{ x = x, y = y }, time = time.now() }))
        UIManager:forceRePaint()
    end
    local function tap(widget, label)
        touch("tap", assert(widget, "Missing visible " .. label), label)
    end
    local function press(dialog, label)
        local control = assert(button(dialog, label), "Missing dialog action: " .. label)
        assert(control.enabled ~= false, "Disabled dialog action: " .. label)
        tap(control, label)
    end
    local function row(name)
        for _, widget in ipairs(chooser.item_group) do
            if widget.entry.path == directory .. "/" .. name then return widget end
        end
        error("File row was not rendered: " .. name)
    end
    local function selected()
        local result = {}
        for file in pairs(manager.selected_files or {}) do result[#result + 1] = file end
        table.sort(result)
        return result
    end
    local function plus()
        tap(manager.title_bar.right_button, "Library control")
        assert(UIManager:isWidgetShown(manager.plus_dialog), "Tap did not open the library menu")
        return manager.plus_dialog
    end
    local function hold(name)
        touch("hold", row(name), name)
        local dialog = assert(chooser.file_dialog)
        assert(UIManager:isWidgetShown(dialog), "Holding a file row did not open its menu")
        return dialog
    end
    local function waitFor(get, label)
        for _ = 1, 200 do
            local value = get()
            if value then return value end
            coroutine.yield()
        end
        error("Timed out waiting for " .. label)
    end
    local function current(text)
        local widget = UIManager:getTopmostVisibleWidget()
        return widget and widget.text == text and widget or nil
    end

    waitFor(function() return manager.koassistant.file_dialog_buttons_added end, "assistant setup")
    assert(assistant.ui == manager, "KOAssistant belongs to another UI")
    assert(chooser.path == directory, "FileManager opened " .. tostring(chooser.path))
    assert(Device:hasWifiToggle(), "Expected SDL emulation to use the normal readiness check")
    assert(manager.selected_files == nil)
    assert(row(names[1]).entry.is_file and row(names[2]).entry.is_file and not row(folder).entry.is_file)
    record{ event = "library", path = chooser.path, books = names, folder = folder, dns_checks = network.count }

    local folder_dialog = hold(folder)
    assert(not button(folder_dialog, "Chat/Action (KOA)"))
    record{ event = "folder-menu", title = folder_dialog.title, assistant_action = false }
    press(folder_dialog, "Select")
    local empty = plus()
    assert(empty.title == "No files selected" and not button(empty, compare))
    record{ event = "empty-selection", title = empty.title, compare = false }
    press(empty, "Exit select mode")
    assert(manager.selected_files == nil)

    local file_dialog = hold(names[1])
    local chat = assert(button(file_dialog, "Chat/Action (KOA)"))
    assert(chat.enabled ~= false)
    local heading = file_dialog.title_group[1][1]
    local d = heading.dimen
    record{ event = "book-menu", title = file_dialog.title, assistant_action = chat.text,
        heading = { d.x, d.y, d.w, d.h }, lines = heading:getAllLineCount(),
        line_height = heading:getLineHeight(), chat_top = chat.dimen.y }
    press(file_dialog, "Select")
    assert(manager.selected_files[directory .. "/" .. names[1]])
    local one = plus()
    assert(one.title == "1 file selected")
    record{ event = "one-book", title = one.title, files = selected(), compare = compare }
    press(one, compare)
    local message = waitFor(function()
        local widget = current("Please select at least 2 books to compare")
        return widget and widget:getVisibleArea() and widget
    end, "one-book guard")
    UIManager:forceRePaint()
    assert(assistant.current_input_dialog == nil)
    record{ event = "minimum", text = message.text, composer = false, dns_checks = network.count }
    local hit = assert(message:getVisibleArea())
    tap({ dimen = hit }, "Dismiss minimum selection")
    assert(not UIManager:isWidgetShown(message))

    tap(row(names[2]), names[2])
    assert(manager.selected_files[directory .. "/" .. names[2]])
    record{ event = "selected", files = selected() }
    local two = plus()
    assert(two.title == "2 files selected")
    record{ event = "two-books", title = two.title, files = selected(), compare = compare }
    press(two, compare)
    local composer = waitFor(function() return assistant.current_input_dialog end, "real comparison composer")
    UIManager:forceRePaint()
    local features = assistant.configuration.features
    assert(UIManager:isWidgetShown(composer) and not UIManager:isWidgetShown(two))
    assert(composer:getInputText() == "" and composer.title == "Multi-Book: 2 books")
    record{ event = "composer", title = composer.title, owner = assistant.ui == manager,
        draft = composer:getInputText(), dns_checks = network.count,
        config = { multi = features.is_multi_book_context == true, single = features.is_book_context == true,
            general = features.is_general_context == true, books = features.books_info, context = features.book_context } }

    tap(composer._input_widget, "Comparison draft")
    UIManager:sendEvent(Event:new("TextInput", "Compare the maps."))
    UIManager:forceRePaint()
    assert(composer:isKeyboardVisible() and composer:getInputText() == "Compare the maps.")
    record{ event = "draft", keyboard = composer:isKeyboardVisible(), draft = composer:getInputText() }
    tap(composer.title_bar.right_button, "Close composer")
    assert(assistant.current_input_dialog == nil and not UIManager:isWidgetShown(composer) and not composer:isKeyboardVisible())
    assert(UIManager:getTopmostVisibleWidget() == manager and manager.file_chooser == chooser and chooser.path == directory)
    record{ event = "returned", path = chooser.path, files = selected(), composer = false, keyboard = false }
    press(plus(), "Exit select mode")
    assert(manager.selected_files == nil and UIManager:getTopmostVisibleWidget() == manager)
    record{ event = "exit-selection", path = chooser.path, active = manager.selected_files ~= nil }

    local single_menu = hold(names[1])
    press(single_menu, "Chat/Action (KOA)")
    local single = waitFor(function() return assistant.current_input_dialog end, "single-book composer")
    UIManager:forceRePaint()
    local single_features = assistant.configuration.features
    local book = single_features.book_metadata
    assert(UIManager:getTopmostVisibleWidget() == single)
    record{ event = "single-book", title = single.title, single = single_features.is_book_context == true,
        multi = single_features.is_multi_book_context == true, general = single_features.is_general_context == true,
        file = book.file, book_title = book.title, author = book.author, dns_checks = network.count }
    tap(single.title_bar.right_button, "Close single-book composer")
    assert(assistant.current_input_dialog == nil and not UIManager:isWidgetShown(single))
    assert(UIManager:getTopmostVisibleWidget() == single_menu and manager.selected_files == nil)
    local menu_bounds = single_menu:getContentSize()
    assert(menu_bounds.x > 0)
    tap({ dimen = Geom:new{ x = 0, y = 0, w = 1, h = 1 } }, "Outside file menu")
    assert(UIManager:getTopmostVisibleWidget() == manager and not UIManager:isWidgetShown(single_menu))
    record{ event = "single-return", path = chooser.path, composer = false }

    local file = assert(io.open(output .. "/file-actions.json", "w"))
    assert(file:write(require("json").encode(trace), "\n"))
    assert(file:close())
    mark(true)
end

UIManager:scheduleIn(0.05, function()
    local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
    local finished = false
    local old_resolver = NetworkMgr.canResolveHostnames
    local network = { count = 0 }
    NetworkMgr.canResolveHostnames = function()
        network.count = network.count + 1
        return true
    end
    local function done(ok, error)
        finished = true
        NetworkMgr.canResolveHostnames = old_resolver
        if ok then
            local renamed, message = os.rename(output .. "/file-actions-library.png", output .. "/assistant-settings.png")
            assert(renamed, message)
            print("KINDLE_UI_TEST_OK")
        else
            local frame = output .. "/file-actions-failed.png"
            Screen:shot(frame)
            print("FILE_ACTIONS_ERROR: " .. tostring(error))
        end
        UIManager:quit()
    end
    local thread = coroutine.create(function()
        local manager = assert(FileManager.instance, "KOReader did not start in the FileManager")
        run(manager, output, done, network)
    end)
    local function resume()
        local ok, error = coroutine.resume(thread)
        if not ok then
            done(false, debug.traceback(thread, tostring(error)))
        elseif not finished then
            UIManager:scheduleIn(0.03, resume)
        end
    end
    resume()
end)

