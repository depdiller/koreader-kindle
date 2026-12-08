local Event = require("ui/event")
local FileManager = require("apps/filemanager/filemanager")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local screen = require("device").screen
local time = require("ui/time")

local book = assert(os.getenv("KINDLE_FIRST_BOOK"))
local phase = assert(os.getenv("KINDLE_FIRST_BOOK_PHASE"))
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local position_file = output .. "/first-book-position.tsv"
local state_file = output .. "/first-book-state.tsv"
local setting = "highlight_action_on_single_word"
local upgrading = os.getenv("KINDLE_FIRST_BOOK_UPGRADE") == "1"

local function record(label, page, item)
    local file = assert(io.open(state_file, "a"))
    local text = item.text:gsub("%s+", " ")
    file:write(label, "\t", tostring(page), "\t", text, "\t",
        tostring(G_reader_settings:isTrue(setting)), "\n")
    file:close()
end

local function turn(reader, pagination, page, frame)
    reader:handleEvent(Event:new("GotoPage", page))
    UIManager:forceRePaint()
    assert(pagination.current_page == page, "Page turn did not reach the next reading location")
    screen:shot(output .. "/" .. frame .. ".png")
end

local function expect(what, lookup, ready)
    local deadline = time.now() + time.s(15)
    local function step()
        local ok, err = xpcall(function()
            local value = lookup()
            if value and UIManager:getTopmostVisibleWidget() == value then
                ready(value)
            elseif time.now() < deadline then
                UIManager:scheduleIn(0.1, step)
            else
                error("First-book scenario did not reach " .. what)
            end
        end, debug.traceback)
        if not ok then
            io.stderr:write(err .. "\n")
            UIManager:quit(1)
        end
    end
    UIManager:tickAfterNext(step)
end

local function findWord(reader, word)
    for y = 12, math.floor(screen:getHeight() / 2), 6 do
        for x = 12, math.floor(screen:getWidth() * 0.7), 6 do
            local location = Geom:new{x = x, y = y}
            local page = reader.view:screenToPageTransform(location)
            local hit = page and reader.document:getWordFromPosition(page, true)
            if hit and hit.word == word then return location end
        end
    end
    error("Expected rendered word: " .. word)
end

local function gesture(name, pos)
    UIManager:sendEvent(Event:new("Gesture", {ges = name, pos = pos, time = time.now()}))
end

local function snapshot(name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

local function verify(reader)
    assert(reader.document.file == book, "Library opened a different book")
    for name, loaded in pairs(require("userpatch").execution_status) do
        assert(loaded, "Patch failed to load: " .. name)
    end
    local pagination = reader.paging or reader.rolling
    assert(pagination and pagination.current_page)
    local page_step = reader.paging and 2 or 1
    if phase == "open" then
        assert(#reader.annotation.annotations == 0, "Fresh profile already has an annotation")
        snapshot("first-book")
        local point = findWord(reader, "Anchorage")
        gesture("hold", point)
        gesture("hold_release", point)
        UIManager:forceRePaint()
        local dialog = assert(reader.highlight.highlight_dialog, "First page has no selection actions")
        local save = assert(dialog:getButtonById("save_book_highlight"), "Missing Highlight action")
        local x, y = save.dimen.x + math.floor(save.dimen.w / 2), save.dimen.y + math.floor(save.dimen.h / 2)
        gesture("tap", Geom:new{x = x, y = y})
        local item = assert(reader.annotation.annotations[1], "Saving from the first page did not create an annotation")
        assert(item.text:find("Anchorage", 1, true), "Saved annotation has a different word")

        local page = pagination.current_page
        local next_page = page + page_step
        turn(reader, pagination, next_page, "first-book-turn")
        G_reader_settings:saveSetting(setting, false)
        record("open", next_page, item)
        local file = assert(io.open(position_file, "w"))
        file:write(tostring(page), "\t", tostring(next_page), "\n")
        file:close()
    else
        local file = assert(io.open(position_file, "r"))
        local _, last = file:read("*n", "*n")
        file:close()
        local expected_page = phase == "rollback" and last + page_step or last
        assert(pagination.current_page == expected_page, "Restart did not resume the saved page")
        local item = assert(reader.annotation.annotations[1], "Annotation was lost on restart")
        assert(#reader.annotation.annotations == 1 and item.text:find("Anchorage", 1, true),
            "Annotation changed on restart")
        if phase == "rollback" then
            assert(G_reader_settings:isTrue(setting), "Rollback lost the setting saved by the new version")
            record("rollback", expected_page, item)
            snapshot("first-book-rollback")
        else
            assert(G_reader_settings:isFalse(setting), "Reader setting was lost on restart")
            record("resume", expected_page, item)
            snapshot("first-book-resume")
            if upgrading then
                local updated_page = last + page_step
                turn(reader, pagination, updated_page, "first-book-update-turn")
                G_reader_settings:saveSetting(setting, true)
                record("update", updated_page, item)
            end
        end
    end

    reader:onHome()
    expect("the library after closing the book", function() return FileManager.instance end, function()
        print("KINDLE_UI_TEST_OK")
        UIManager:quit(0)
    end)
end

expect("the library before opening the book", function() return FileManager.instance end, function(library)
    local chooser = assert(library.file_chooser)
    for _, item in ipairs(chooser.item_table) do
        if item.path == book then
            chooser:onMenuSelect(item)
            expect("the first book", function() return ReaderUI.instance end, verify)
            return
        end
    end
    error("First book was not listed in the library")
end)
