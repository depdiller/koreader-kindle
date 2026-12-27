local controls = ...
local UI = controls.UI
local DocSettings = controls.DocSettings
local top = controls.top
local tap = controls.tap
local button = controls.button
local replace = controls.replace
local book = controls.book

return function(reader, probe)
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
