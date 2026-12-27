--[[--
Book Picker for KOAssistant

Multi-select book picker for multi-book actions.
Shows reading history as a selectable list; selected books are passed
to compareSelectedBooks() for the standard multi-book action flow.

Supports filtering by book status (All, Reading, On Hold, Finished,
Finished 75%+) and search by title/author.

@module koassistant_book_picker
]]

local DocSettings = require("docsettings")
local InfoMessage = require("ui/widget/infomessage")
local Menu = require("ui/widget/menu")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local Selection = require("koassistant.reading.picker.selection")
local Options = require("koassistant.reading.picker.options")

local BookPicker = {}

--- Get book title, author, status, and progress from DocSettings metadata
--- @param doc_path string The document file path
--- @return string title The book title
--- @return string|nil author The book author, or nil
--- @return string|nil status The book status ("reading", "abandoned", "complete", or nil)
--- @return number|nil progress Reading progress (0.0-1.0), or nil
local function getBookMetadata(doc_path)
    local doc_settings = DocSettings:open(doc_path)
    local doc_props = doc_settings:readSetting("doc_props")
    local title = doc_props and (doc_props.display_title or doc_props.title) or nil
    if not title or title == "" then
        title = doc_path:match("([^/]+)%.[^%.]+$") or doc_path
    end
    local author = doc_props and doc_props.authors or nil
    -- Normalize multi-author strings (KOReader stores as newline-separated)
    if author and author:find("\n") then
        author = author:gsub("\n", ", ")
    end
    local summary = doc_settings:readSetting("summary")
    local status = summary and summary.status or nil
    local progress = doc_settings:readSetting("percent_finished")
    return title, author, status, progress
end

--- Build menu items from entries and selection state
--- @param entries table Array of book entries
--- @param selected table Hash of selected file paths
--- @param toggle_callback function Called with (entry) when an item is tapped
--- @return table menu_items Array of menu item tables
local function buildMenuItems(entries, selected, toggle_callback)
    local items = {}
    for _idx, entry in ipairs(entries) do
        local is_selected = selected[entry.file] == true
        local check = is_selected and "\u{2611} " or "\u{2610} "
        local display = check .. entry.title
        if entry.author and entry.author ~= "" then
            display = display .. " \u{00B7} " .. entry.author
        end
        local captured_entry = entry
        table.insert(items, {
            text = display,
            mandatory = entry.mandatory,
            mandatory_dim = true,
            callback = function()
                toggle_callback(captured_entry)
            end,
        })
    end
    return items
end

--- Show reading history book picker for multi-book selection
--- @param opts table Options: on_confirm = function(selected_files_hash)
function BookPicker:show(opts)
    local ReadHistory = require("readhistory")

    -- Force reload to get latest history
    ReadHistory:reload()

    -- Build entries from history, filtering to existing files only
    local entries = {}
    for _idx, hist_entry in ipairs(ReadHistory.hist) do
        if not hist_entry.dim then
            local title, author, status, progress = getBookMetadata(hist_entry.file)
            table.insert(entries, {
                file = hist_entry.file,
                title = title,
                author = author,
                status = status,
                progress = progress,
                mandatory = hist_entry.mandatory,
            })
        end
    end

    if #entries == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No books in reading history."),
        })
        return
    end

    local selected = {}
    local menu
    local self_ref = self
    local on_confirm = opts and opts.on_confirm
    self._filter = "all"
    self._search_string = nil

    -- Confirm and close
    local function confirmSelection()
        if Selection.count(selected) < 2 then
            UIManager:show(InfoMessage:new{
                text = _("Please select at least 2 books."),
            })
            return
        end
        UIManager:close(menu)
        self_ref.current_menu = nil
        if on_confirm then
            on_confirm(selected)
        end
    end

    local filtered = Selection.filter(entries, self._filter, self._search_string)

    local menu_items = buildMenuItems(filtered, selected, function(entry)
        Selection.toggle(selected, entry.file)
        self_ref:_refresh(menu, entries, selected)
    end)

    menu = Menu:new{
        title = Options.title(self._filter, Selection.count(selected)),
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:_showPickerOptions(menu, entries, selected, confirmSelection)
        end,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        search_callback = function(search_string)
            if search_string and search_string ~= "" then
                self_ref._search_string = search_string:lower()
            else
                self_ref._search_string = nil
            end
            self_ref:_refresh(menu, entries, selected)
        end,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }

    menu.close_callback = function()
        if self_ref.current_menu == menu then
            self_ref.current_menu = nil
        end
    end

    self.current_menu = menu
    UIManager:show(menu)
end

--- Refresh menu items and title after selection/filter/search change
--- @param menu userdata The Menu widget
--- @param entries table Full array of book entries (unfiltered)
--- @param selected table Hash of selected file paths
function BookPicker:_refresh(menu, entries, selected)
    local self_ref = self
    local filtered = Selection.filter(entries, self._filter, self._search_string)

    local items = buildMenuItems(filtered, selected, function(entry)
        Selection.toggle(selected, entry.file)
        self_ref:_refresh(menu, entries, selected)
    end)

    menu:switchItemTable(Options.title(self._filter, Selection.count(selected)), items, -1)
end

BookPicker._showPickerOptions = Options._showPickerOptions
BookPicker._showFilterMenu = Options._showFilterMenu
BookPicker._showSearchDialog = Options._showSearchDialog

return BookPicker
