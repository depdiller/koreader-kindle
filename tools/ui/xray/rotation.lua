local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager
local tap = controls.tap
local tapRange = controls.tapRange
local tapBottomOf = controls.tapBottomOf
local wordAt = controls.wordAt
local selectText = controls.selectText

local function checkEmptyRotation(later, finish)
    local screen = Device.screen
    local mode, width, height = screen:getRotationMode(), screen:getWidth(), screen:getHeight()
    local Browser = require("koassistant_xray_browser")
    local browser = setmetatable({}, { __index = Browser })
    browser:show({ type = "fiction", current_state = {} }, { title = "Empty fixture", enable_emoji = false })
    UIManager:forceRePaint()
    local categories = assert(browser.menu)
    tap(categories.item_group[1])
    local viewer = assert(browser._detail_viewer)
    assert(#viewer.scroll_text_w.text_widget.vertical_string_list == 0, "The fixture must exercise Details with no lines")
    UIManager:sendEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    later(function()
        UIManager:forceRePaint()
        assert(viewer.width == height and viewer.height == width, "Empty X-Ray Details did not resize")
        assert(#viewer.scroll_text_w.text_widget.vertical_string_list == 0)
        tapBottomOf(tapRange(viewer.titlebar.right_button))
        assert(not UIManager:isWidgetShown(viewer) and UIManager:isWidgetShown(categories))
        UIManager:sendEvent(Event:new("SetRotationMode", mode))
        later(function()
            assert(categories.width == width and categories.height == height)
            UIManager:close(categories)
            finish(true)
        end)
    end)
end

local function captureRotation(viewer, screen, output, stage)
    local filename = output .. "/xray-rotation-" .. stage .. ".png"
    screen:shot(filename)
    if os.getenv("KINDLE_VARIANT_CASE") ~= "xray-details" then return end

    local size = require("ui/size")
    local radius = size.radius.window + size.border.window
    local trace = assert(io.open(output .. "/xray-repaint.tsv", stage == "before" and "w" or "a"))
    trace:write("xray-corner\t", stage, "\t", radius, "\n")
    trace:close()
    local Blitbuffer = require("ffi/blitbuffer")
    local canvas = Blitbuffer.new(screen:getWidth(), screen:getHeight(), Blitbuffer.TYPE_BB8)
    local function draw(color, path)
        canvas:fill(color)
        viewer:paintTo(canvas, 0, 0)
        canvas:writePNG(path)
    end
    screen:shot(output .. "/xray-framebuffer-" .. stage .. ".png")
    draw(Blitbuffer.COLOR_WHITE, filename)
    draw(Blitbuffer.COLOR_GRAY, output .. "/xray-gray-" .. stage .. ".png")
    canvas:free()
end

return function(reader, output, later, finish)
    local screen = Device.screen
    local mode, width, height = screen:getRotationMode(), screen:getWidth(), screen:getHeight()
    local Browser = require("koassistant_xray_browser")
    local browser = setmetatable({}, { __index = Browser })
    local chapters = {}
    for i = 1, 150 do
        chapters[i] = string.format("Readers follow the harbour record %03d as the ships enter the narrow channel.", i)
    end
    local description = table.concat(chapters, " ")
    local characters = {}
    for i = 1, 60 do
        characters[i] = { name = string.format("Harbour reader %03d", i), description = description }
    end
    browser:show({ type = "fiction", characters = characters }, {
        title = "Rotation fixture", enable_emoji = false, plugin = reader.koassistant,
    }, reader)
    UIManager:forceRePaint()
    local categories = assert(browser.menu)
    tap(categories.item_group[1])
    tap(categories.page_info_right_chev)
    local item = (categories.page - 1) * categories.perpage + 1
    assert(categories.page == 2 and #categories.paths == 1 and #browser.nav_stack == 1)
    local category_title = categories.title_bar.title
    tap(categories.item_group[1])
    local viewer = assert(browser._detail_viewer)
    assert(viewer.title:find(characters[item].name, 1, true))
    viewer.scroll_text_w:scrollToRatio(0.52, false)
    UIManager:forceRePaint()

    local function topCharacter()
        local inner = viewer.scroll_text_w.text_widget
        return inner.vertical_string_list[inner.virtual_line_num].offset
    end

    local function checkViewport(offset)
        UIManager:forceRePaint()
        local w, h = screen:getWidth(), screen:getHeight()
        assert(browser._detail_viewer == viewer and UIManager:isWidgetShown(viewer), "Rotation replaced X-Ray Details")
        assert(viewer.width == w and viewer.height == h, string.format(
            "X-Ray Details retained %dx%d in the %dx%d viewport", viewer.width, viewer.height, w, h))
        assert(browser.menu == categories and categories.dimen.w == w and categories.dimen.h == h
            and categories.title_bar.title == category_title and #categories.paths == 1 and #browser.nav_stack == 1,
            "The category lost its placement or Back path behind Details")
        assert(categories:getPageNumber(item) == categories.page, "The category lost the page of the opened item")
        local close = tapRange(viewer.titlebar.right_button)
        assert(close.x >= 0 and close.y >= 0 and close.x + close.w <= w and close.y + close.h <= h,
            "The Details Close target escaped the viewport")
        assert(viewer.button_table.dimen.y + viewer.button_table.dimen.h <= h, "The dock escaped the viewport")
        local inner = viewer.scroll_text_w.text_widget
        local first = inner.vertical_string_list[inner.virtual_line_num]
        local last = inner.vertical_string_list[math.min(#inner.vertical_string_list,
            inner.virtual_line_num + inner.lines_per_page - 1)]
        assert(first.offset <= offset and offset <= (last.end_offset or last.offset),
            "Rotation lost the last visible reading position")
    end

    captureRotation(viewer, screen, output, "before")
    local offset = topCharacter()
    -- This broadcast models menu-driven rotation and checks geometry even against older sources
    -- where an isolated sensor event never reached the reader in the first place.
    UIManager:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    later(function()
        assert(screen:getWidth() == height and screen:getHeight() == width)
        checkViewport(offset)
        captureRotation(viewer, screen, output, "after")
        local old_scroll = viewer.scroll_text_w
        local inner = old_scroll.text_widget
        local first, last = wordAt(inner, inner.virtual_line_num + 1)
        selectText(first, last)
        local selection = assert(viewer._text_selection_popup, "Selection failed after X-Ray Details rotated")
        offset = topCharacter()
        -- Sensor rotation arrives as a normal event with the popup at the top of the stack.
        UIManager:sendEvent(Event:new("SetRotationMode", mode))
        later(function()
            assert(screen:getWidth() == width and screen:getHeight() == height, "The selection menu swallowed sensor rotation")
            checkViewport(offset)
            assert(viewer.scroll_text_w ~= old_scroll and not viewer._text_selection_popup
                and not UIManager:isWidgetShown(selection), "The old anchored selection survived rotation")
            tapBottomOf(tapRange(viewer.titlebar.right_button))
            assert(not UIManager:isWidgetShown(viewer) and UIManager:isWidgetShown(categories),
                "Close did not return to the same category after rotation")
            tap(categories.page_return_arrow)
            assert(#categories.paths == 0 and #browser.nav_stack == 0, "Back stopped returning to the root X-Ray menu")
            UIManager:close(categories)
            checkEmptyRotation(later, finish)
        end)
    end)
end
