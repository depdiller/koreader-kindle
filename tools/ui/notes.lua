local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local dbg = require("dbg")
local time = require("ui/time")

local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/notes/"
local createNotes = dofile(directory .. "editor.lua")
local checkViewer = dofile(directory .. "viewer.lua")
local checkBookmarkDetails = dofile(directory .. "bookmark-details.lua")
local checkHighlightActions = dofile(directory .. "highlight-actions.lua")
local checkPreview = dofile(directory .. "preview.lua")

return function(reader, point, output, finish)
    local screen = Device.screen
    local threshold = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local highlight, bookmark = reader.highlight, reader.bookmark
    local input_new, text_new, get_height = InputDialog.new, TextViewer.new, screen.getHeight
    local original_verbose = dbg.v
    local session = {}
    local refresh = assert(io.open(output .. "/notes-refresh.tsv", "w"))
    local geometry = assert(io.open(output .. "/notes-geometry.tsv", "w"))
    local function done(ok, err)
        dbg.v = original_verbose
        refresh:close()
        geometry:close()
        finish(ok, err)
    end
    refresh:write("phase\tmode\tx\ty\tw\th\n")
    geometry:write("state\trow\tcol\tlabel\tx\ty\tw\th\tsize_adjusted\tkeyboard_height\tvisible_lines\n")
    function dbg:v(message, update, ...)
        local phase = session.phase
        if phase and message == "triggering refresh" then
            local r = update.region
            assert(r.x >= 0 and r.y >= 0 and r.w > 0 and r.h > 0
                and r.x + r.w <= screen:getWidth() and r.y + r.h <= screen:getHeight(),
                "Out-of-bounds refresh " .. tostring(r))
            refresh:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n", phase, update.mode, r.x, r.y, r.w, r.h))
        end
        return original_verbose(self, message, update, ...)
    end

    local function stage(name)
        session.phase = name
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. name .. ".png")
    end

    local function inspect(window, name)
        stage(name)
        local keyboard = window._input_widget
        local keyboard_height = keyboard and keyboard:getKeyboardDimen().h or 0
        local max_y = screen:getHeight() - keyboard_height
        local panel = (window.dialog_frame or window.frame).dimen
        assert(panel.y >= 0 and panel.y + panel.h <= max_y, "Dialog overlaps its keyboard: " .. tostring(panel))
        local text = assert(window._input_widget or window.scroll_text_w)
        local text_widget = text.text_widget
        if keyboard then text_widget = text_widget.text_widget end
        local visible_lines = text_widget.lines_per_page
        if keyboard then
            assert(visible_lines >= 2, "The note editor has room for only one line")
        elseif name == "bookmark-details-first" then
            assert(visible_lines >= 3, "Bookmark actions leave fewer than three lines of the note")
        end
        local buttons = window.button_table
        local layout = buttons.buttons_layout
        local up, down = buttons:getButtonById("up"), buttons:getButtonById("down")
        if keyboard and up and down then
            for _, row in ipairs(window.buttons) do
                for i = 2, #row - 1 do
                    if row[i].id == "up" and row[i + 1].id == "down" then
                        assert(row[i - 1].no_vertical_sep == false,
                            "There is no divider before the scroll group")
                        assert(row[i].no_vertical_sep == true, "The scroll arrows are split into two groups")
                    end
                end
            end
        end
        local offset = #layout - #(window.buttons_table or window.buttons)
        for ri = offset + 1, #layout do
            local font_size
            local bold_count = 0
            for ci, button in ipairs(layout[ri]) do
                local box = button.dimen
                local label = button.text or button.icon
                assert(box.x >= 0 and box.y >= 0
                    and box.x + box.w <= screen:getWidth() and box.y + box.h <= max_y,
                    "Button disabled by clipping: " .. label .. " " .. tostring(box))
                geometry:write(string.format("%s\t%d\t%d\t%s\t%d\t%d\t%d\t%d\t%s\t%d\t%d\n",
                    name, ri, ci, label, box.x, box.y, box.w, box.h,
                    tostring(button.did_truncation_tweaks), keyboard_height, visible_lines))
                assert(box.w >= threshold and box.h >= threshold, "Small target " .. label)
                assert(not button.did_truncation_tweaks, "Reduced text " .. label)
                if button.text and not button.icon and button ~= up and button ~= down then
                    local text_label = button.label_widget
                    font_size = font_size or text_label.face.size
                    assert(font_size == text_label.face.size, "Different text sizes in " .. name .. ": " .. label)
                    if text_label.bold then bold_count = bold_count + 1 end
                end
            end
            assert(bold_count <= 1, "Multiple bold buttons in " .. name)
        end
    end

    local function tap(button, x_offset, y_offset)
        UIManager:forceRePaint()
        local box = button.dimen
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "tap",
            pos = Geom:new{
                x = box.x + (x_offset or math.floor(box.w / 2)),
                y = box.y + (y_offset or 2),
            },
            time = time.now(),
        }))
    end

    local function viewer_button(window, row, column)
        local layout = window.button_table.buttons_layout
        local offset = #layout - #window.buttons_table
        return layout[row + offset][column]
    end

    local function find_editor()
        for widget in UIManager:topdown_widgets_iter() do
            if widget._input_widget then return widget end
        end
    end

    session.reader = reader
    session.point = point
    session.output = output
    session.screen = screen
    session.threshold = threshold
    session.highlight = highlight
    session.bookmark = bookmark
    session.input_new = input_new
    session.text_new = text_new
    session.get_height = get_height
    session.stage = stage
    session.inspect = inspect
    session.tap = tap
    session.viewer_button = viewer_button
    session.find_editor = find_editor

    local ok, err = xpcall(function()
        local annotations = createNotes(session)
        local original, checkQuote = checkViewer(session, annotations)
        checkBookmarkDetails(session, annotations, original, checkQuote)
        return checkHighlightActions(session, annotations)
    end, debug.traceback)
    if not ok then return done(false, err) end
    local note = err
    checkPreview(session, note, done)
end
