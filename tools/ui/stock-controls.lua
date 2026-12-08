local Bidi = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Event = require("ui/event")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local gettext = require("gettext")
local time = require("ui/time")

local Control = {}
local screen = Device.screen

local function gesture(kind, box, x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = kind, pos = Geom:new{ x = box.x + x, y = box.y + (y or math.floor(box.h / 2)) }, time = time.now(),
    }))
end

local function saveRect(log, kind, id, box)
    log:write(("%s\t%s\t%d\t%d\t%d\t%d\n"):format(kind, id, box.x, box.y, box.w, box.h))
end

local function shot(output, name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

local function nativeFixture(calls, captions)
    local function spec(id, text, enabled)
        return {
            id = id, text = text, enabled = enabled ~= false,
            callback = function() calls[#calls + 1] = "tap:" .. id end,
            hold_callback = function() calls[#calls + 1] = "hold:" .. id end,
        }
    end
    local width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.8)
    local short = spec("start", captions and captions.short or "Start aligned")
    short.align, short.width = captions and "center" or "left", math.floor(width / 2)
    local button = Button:new(short)
    local long = captions and captions.long or "A reasonably long native button label"
    local wrapped = spec("wrap", long)
    wrapped.width = math.floor(width / 3)
    local grid = ButtonTable:new{
        width = width, zero_sep = true,
        sep_width = captions and 3 or nil,
        buttons = {
            { spec("disabled", captions and captions.next or "Disabled", false),
                spec("enabled", captions and captions.short or "Enabled") },
            { wrapped, spec("neighbor", captions and captions.next or "Next") },
        },
    }
    local content = VerticalGroup:new{ align = "center", button }
    local buttons = { { id = "start", widget = button } }
    if captions then
        local direct = spec("direct-wrap", long)
        direct.width = wrapped.width
        local multiline = Button:new(direct)
        content[#content + 1] = VerticalSpan:new{ width = Size.span.vertical_default }
        content[#content + 1] = multiline
        buttons[#buttons + 1] = { id = "direct-wrap", widget = multiline }
    end
    content[#content + 1] = grid
    local scene = FrameContainer:new{
        padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE, covers_fullscreen = true,
        CenterContainer:new{
            dimen = Geom:new{ w = screen:getWidth(), h = screen:getHeight() },
            content,
        },
    }
    UIManager:show(scene)
    for _, id in ipairs({ "disabled", "enabled", "wrap", "neighbor" }) do
        buttons[#buttons + 1] = { id = id, widget = assert(grid:getButtonById(id)) }
    end
    local label = grid:getButtonById("wrap").label_widget
    assert(label.getAllLineCount and label:getAllLineCount() > 1, "Native wrapping fixture is no longer multiline")
    return scene, buttons
end

local function native(output, name, mutation, captions)
    local calls = {}
    local scene, buttons = nativeFixture(calls, captions)
    local log = assert(io.open(output .. "/" .. name .. ".tsv", "w"))
    local renders, restore = {}, {}
    for _, entry in ipairs(buttons) do
        local label = entry.widget.label_widget
        local paint, own_paint = label.paintTo, rawget(label, "paintTo")
        label.paintTo = function(self, bb, x, y)
            if mutation and entry.id == "start" then x = x + 2 end
            local size = self:getSize()
            renders[entry.id] = { x = x, y = y, w = size.w, h = size.h }
            return paint(self, bb, x, y)
        end
        restore[#restore + 1] = function() label.paintTo = own_paint end
    end
    local ok, err = xpcall(function()
        shot(output, name)
        for _, entry in ipairs(buttons) do
            local button = entry.widget
            saveRect(log, "cell", entry.id, button.dimen)
            saveRect(log, "paint", entry.id, assert(renders[entry.id], entry.id))
            if captions then
                local label = button.label_widget
                local lines = label.getAllLineCount and label:getAllLineCount() or 1
                local visible = label.getVisLineCount and label:getVisLineCount() or 1
                local height = label.getLineHeight and label:getLineHeight() or renders[entry.id].h
                log:write(("lines\t%s\t%d\t%d\t%d\n"):format(entry.id, lines, visible, height))
            end
        end
    end, debug.traceback)
    for _, reset in ipairs(restore) do reset() end
    log:close()
    assert(ok, err)

    local input = assert(io.open(output .. "/" .. name .. "-input.tsv", "w"))
    for _, entry in ipairs(buttons) do
        local box = entry.widget.dimen
        local cx, cy = math.floor(box.w / 2), math.floor(box.h / 2)
        for _, kind in ipairs({ "tap", "hold" }) do
            local points = captions and { { cx, cy }, { 0, cy }, { box.w - 1, cy }, { cx, 0 }, { cx, box.h - 1 } }
                or { { kind == "tap" and box.w - 1 or 0, cy } }
            for _, point in ipairs(points) do
                local x, y = unpack(point)
                local before = #calls
                gesture(kind, box, x, y)
                local seen = table.concat(calls, ",", before + 1)
                local expected = entry.id ~= "disabled" and kind .. ":" .. entry.id or ""
                input:write(("%s\t%s\t%d\t%d\t%s\n"):format(kind, entry.id, box.x + x, box.y + y, seen))
                assert(seen == expected, "Native button input mismatch: " .. kind .. " " .. entry.id .. " → " .. seen)
            end
        end
    end
    input:close()
    UIManager:close(scene)
end

function Control.native(output, mutation)
    native(output, "native-controls" .. (mutation and "-shift" or ""), mutation)
end

function Control.captions(output)
    local language = gettext.current_lang
    local ok, err = xpcall(function()
        Bidi.setup("en")
        assert(not Bidi.mirroredUILayout() and not Bidi.rtlUIText())
        native(output, "native-captions-ltr", false, {
            short = "Open", next = "Return", long = "A reasonably long button label",
        })
        Bidi.setup("ar")
        assert(Bidi.mirroredUILayout() and Bidi.rtlUIText())
        native(output, "native-captions-rtl", false, {
            short = "فتح", next = "رجوع", long = "تعديل تعريف الكلمة في قاموس القراءة",
        })
    end, debug.traceback)
    Bidi.setup(language)
    assert(ok, err)
end


function Control.dividers(output)
    local log = assert(io.open(output .. "/native-dividers.tsv", "w"))
    for _, variant in ipairs({ "full", "hidden-with-gap", "no-gap" }) do
        local grid = ButtonTable:new{
            width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.8),
            sep_width = variant == "no-gap" and 0 or Size.line.medium,
            buttons = { {
                { id = "left", text = "Previous", no_vertical_sep = variant == "hidden-with-gap" },
                { id = "right", text = "Next" },
            } },
        }
        local scene = FrameContainer:new{
            padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE, covers_fullscreen = true,
            CenterContainer:new{
                dimen = Geom:new{ w = screen:getWidth(), h = screen:getHeight() },
                grid,
            },
        }
        UIManager:show(scene)
        shot(output, "native-divider-" .. variant)
        for _, name in ipairs({ "left", "right" }) do
            saveRect(log, variant, name, grid:getButtonById(name).dimen)
        end
        UIManager:close(scene)
    end
    log:close()
end

function Control.wikipedia(reader, output, mode, done)
    local wikipedia = require("ui/wikipedia")
    local network = require("ui/network/manager")
    local windows = require("ui/widget/dictquicklookup").window_list
    local initial_windows = #windows
    local lookup = assert(reader.wikipedia)
    local vocabulary_settings = assert(G_reader_settings:readSetting("vocabulary_builder"))
    local saved_enabled = vocabulary_settings.enabled
    local saved_history, saved_languages = lookup.disable_history, lookup.wiki_languages
    local saved_images = G_reader_settings:readSetting("wikipedia_show_image")
    local load_page, rerun = wikipedia.loadPage, network.willRerunWhenOnline
    local requests, observations = {}, {}
    local query, title = "harbour", "Fixture Harbour"
    local intro
    local function restore()
        lookup.disable_history, lookup.wiki_languages = saved_history, saved_languages
        vocabulary_settings.enabled = saved_enabled
        wikipedia.loadPage, network.willRerunWhenOnline = load_page, rerun
        G_reader_settings:saveSetting("wikipedia_show_image", saved_images)
    end
    local function protected(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then
            restore()
            done(err)
        end
    end
    local function capture(name, lookup_window, buttons)
        local label = lookup_window.lookup_word_text
        local paint, own_paint = label.paintTo, rawget(label, "paintTo")
        local label_box
        label.paintTo = function(self, bb, x, y)
            local size = self:getSize()
            label_box = { x = x, y = y, w = size.w, h = size.h }
            return paint(self, bb, x, y)
        end
        UIManager:setDirty(lookup_window)
        local ok, err = pcall(UIManager.forceRePaint, UIManager)
        label.paintTo = own_paint
        assert(ok, err)
        local box = lookup_window.dict_frame.dimen
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= screen:getHeight(), "Wikipedia frame is outside of the viewport")
        assert(lookup_window.dict_title.title_widget.text == "Wikipedia EN", "Wrong Wikipedia title")
        assert(lookup_window.lookupword == title and lookup_window.is_wiki)
        local rows, ids = {}, {}
        for id, button in pairs(lookup_window.button_table.button_by_id) do ids[button] = id end
        for _, row in ipairs(lookup_window.button_table.buttons_layout) do
            for _, button in ipairs(row) do rows[#rows + 1] = assert(ids[button], "Unidentified Wikipedia control") end
        end
        assert(table.concat(rows, ",") == buttons, "Wrong Wikipedia control order: " .. table.concat(rows, ","))
        local log = assert(io.open(output .. "/native-wikipedia-" .. name .. ".tsv", "w"))
        log:write("part\tid\tx\ty\tw\th\n")
        saveRect(log, name, "frame", box)
        saveRect(log, name, "title", lookup_window.dict_title.dimen)
        saveRect(log, name, "lookup", assert(label_box, "Wikipedia term was not painted"))
        saveRect(log, name, "body", lookup_window.definition_widget.dimen)
        for _, id in ipairs(rows) do
            saveRect(log, name, id, assert(lookup_window.button_table:getButtonById(id)).dimen)
        end
        log:close()
        local image = Blitbuffer.new(box.w, box.h, screen.bb:getType())
        image:blitFrom(screen.bb, 0, 0, box.x, box.y, box.w, box.h)
        image:writePNG(output .. "/native-wikipedia-" .. name .. ".png")
        image:free()
    end
    lookup.disable_history = true
    lookup.wiki_languages = { "en" }
    G_reader_settings:saveSetting("wikipedia_show_image", false)
    network.willRerunWhenOnline = function() return false end
    wikipedia.loadPage = function(_, text, lang, page_type, plain)
        assert(lang == "en" and plain and (page_type == 1 or page_type == 2))
        assert(text == (page_type == 1 and query or title))
        requests[#requests + 1] = page_type
        local page = { title = title, extract = ("Offline full article fixture.\n"):rep(48) }
        if page_type == 1 then
            page.extract, page.index, page.length = "Offline introduction fixture.", 0, 2048
        end
        return { query = { pages = { page } } }
    end
    local function openIntro()
        reader:handleEvent(Event:new("LookupWikipedia", query, true, nil, false, "en"))
        local window = assert(lookup.dict_window)
        assert(UIManager:getTopmostVisibleWidget() == window and #windows == initial_windows + 1)
        assert(window.is_wiki and not window.is_wiki_fullpage
            and window.results[1].definition:find("Offline introduction fixture.", 1, true))
        return window
    end
    local function tapControl(window, id)
        UIManager:forceRePaint()
        local box = assert(window.button_table:getButtonById(id)).dimen
        gesture("tap", box, math.floor(box.w / 2))
    end
    local function finish()
        local full = assert(lookup.dict_window)
        assert(full ~= intro and full.is_wiki_fullpage
            and UIManager:getTopmostVisibleWidget() == full and #windows == initial_windows + 2)
        assert(full.results[1].definition:find("Offline full article fixture.", 1, true))
        capture("full", full, "save,close")
        assert(full.dict_frame.dimen.w > intro.dict_frame.dimen.w)
        tapControl(full, "close")
        assert(UIManager:getTopmostVisibleWidget() == intro and #windows == initial_windows + 1)
        tapControl(intro, "close")
        assert(UIManager:getTopmostVisibleWidget() == reader and #windows == initial_windows)
        assert(table.concat(requests, ",") == "1,1,2", "Wrong Wikipedia request sequence")
        observations[#observations + 1] = "open-intro\nfull-by-tap\nclose-to-intro\nclose-to-reader\n"
        local log = assert(io.open(output .. "/native-wikipedia-input.tsv", "w"))
        log:write(table.concat(observations))
        log:close()
        restore()
        done()
    end
    protected(function()
        vocabulary_settings.enabled = false
        local configured = openIntro()
        local with_vocabulary = configured.button_table:getButtonById("vocabulary") ~= nil
        assert(with_vocabulary == (mode == "stock"), "Unexpected Vocabulary action in default Wikipedia intro")
        observations[#observations + 1] = "default-vocabulary\t" .. tostring(with_vocabulary) .. "\n"
        tapControl(configured, "close")
        assert(UIManager:getTopmostVisibleWidget() == reader and #windows == initial_windows)
        -- Compare the native controls with the same supported automatic Vocabulary setting.
        vocabulary_settings.enabled = true
        intro = openIntro()
        capture("intro", intro, "prev_dict,highlight,next_dict,wikipedia,search,close")
        tapControl(intro, "wikipedia")
        UIManager:scheduleIn(0.2, function() protected(finish) end)
    end)
end

local function assistantSpecs(labels, calls)
    local specs = {}
    for i, label in ipairs(labels) do
        specs[i] = { id = tostring(i), text = label, callback = function() calls[#calls + 1] = i end }
    end
    return specs
end

local function checkAssistantGrid(grid, font_size)
    local labels = { "Short", "Detailed model name" }
    local function minimum(label)
        return math.max(screen:scaleBySize(112), grid.labelWidth(label, false, nil, font_size) + 2 * Size.margin.default)
    end
    local frame = 2 * (Size.border.window + Size.padding.button)
    local left, right = minimum(labels[1]), minimum(labels[2])
    assert(right > left, "Assistant comparison requires asymmetric labels")
    local threshold = left + right + Size.line.medium + frame
    local rows, width = grid.layout(assistantSpecs(labels, {}), threshold, 8.5, font_size)
    assert(#rows == 1 and #rows[1] == 2 and rows[1][1].id == "1" and rows[1][2].id == "2")
    assert(width == threshold and rows[1][1].width == left and rows[1][2].width == right,
        "Asymmetric grid did not use both measured column widths")
    local wrapped = grid.layout(assistantSpecs(labels, {}), threshold - 1, 8.5, font_size)
    assert(#wrapped == 2 and #wrapped[1] == 1 and #wrapped[2] == 1
        and wrapped[1][1].id == "1" and wrapped[2][1].id == "2", "Grid did not wrap just below its threshold")
    return threshold
end

local function checkAssistantPanel(output, grid, menus, panel, font_size, log)
    local threshold = checkAssistantGrid(grid, font_size)
    local labels, calls = { "Short", "Detailed model name" }, {}
    for i = 3, 32 do labels[i] = "Command " .. i end
    local max_width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.9)
    local rows, width = grid.layout(assistantSpecs(labels, calls), max_width, 8.5, font_size)
    local dialog = ButtonDialog:new{ title = panel, buttons = rows, width = width, rows_per_page = 4 }
    UIManager:show(dialog)
    local slug = panel:lower():gsub(" ", "-")
    shot(output, "standalone-" .. slug .. "-first")
    local paging = assert(dialog.cropping_widget, "The standalone panel no longer scrolls")
    local dpi = Device.display_dpi or screen:getDPI()
    local minimum = math.ceil(8.5 * dpi / 25.4)
    local ordered = 0
    for _, row in ipairs(rows) do
        for _, item in ipairs(row) do
            ordered = ordered + 1
            local button = assert(dialog:getButtonById(item.id))
            assert(item.id == tostring(ordered) and button.text == labels[ordered], "Assistant command order changed")
            assert(button.dimen.h >= minimum and button.dimen.w >= minimum and not button.did_truncation_tweaks,
                "Standalone command is clipped or too small: " .. button.text)
        end
    end
    local first = assert(dialog:getButtonById("1"))
    local viewport = paging.dimen
    -- ScrollableContainer excludes its own border from point intersection.
    local left = math.max(first.dimen.x, viewport.x + 1)
    assert(left < first.dimen.x + first.dimen.w, "The first standalone command lost its hit area")
    gesture("tap", first.dimen, left - first.dimen.x)
    assert(#calls == 1 and calls[1] == 1, "The first standalone command was not reachable: " .. table.concat(calls, ","))
    local menu = ButtonDialog:new{ buttons = { { { text = "Local menu item", callback = function() end } } } }
    menus.show(dialog, menu, first.dimen, { prefer_down = true })
    shot(output, "standalone-" .. slug .. "-submenu")
    assert(dialog._assistant_submenu == menu and UIManager:getTopmostVisibleWidget() == menu
        and menu.movable.anchor() == first.dimen, "Standalone anchor did not follow its trigger")
    menus.close(dialog)
    assert(not dialog._assistant_submenu and UIManager:getTopmostVisibleWidget() == dialog,
        "Standalone submenu did not release its owner slot")
    local last = assert(dialog:getButtonById(tostring(#labels)))
    for _ = 1, #rows do
        if last.dimen.y >= viewport.y and last.dimen.y + last.dimen.h <= viewport.y + viewport.h then break end
        local before_y = paging:getScrolledOffset().y
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = "north", distance = math.floor(viewport.h * 0.8), time = time.now(),
            pos = Geom:new{ x = viewport.x + math.floor(viewport.w / 2), y = viewport.y + math.floor(viewport.h * 0.9) },
        }))
        UIManager:forceRePaint()
        assert(paging:getScrolledOffset().y > before_y, "Cannot scroll to the last standalone command")
    end
    shot(output, "standalone-" .. slug .. "-last")
    assert(last.dimen.y >= viewport.y and last.dimen.y + last.dimen.h <= viewport.y + viewport.h,
        "The last standalone command is hidden")
    local right = math.min(last.dimen.x + last.dimen.w, viewport.x + viewport.w - paging:getScrollbarWidth())
    assert(right > last.dimen.x, "The last standalone command lost its hit area")
    gesture("tap", last.dimen, right - last.dimen.x - 1)
    assert(#calls == 2 and calls[1] == 1 and calls[2] == #labels,
        "Standalone panel edge taps went to the wrong commands: " .. table.concat(calls, ","))
    log:write(("%s\t%d\t%d\t%d\t%d\t%d\n"):format(panel, threshold, threshold - 1, #rows, calls[1], calls[2]))
    UIManager:close(dialog)
end

function Control.standalone(output, modules)
    assert(not package.loaded.kindle_action_layout and not package.loaded.kindle_dialog_ownership,
        "The standalone fixture loaded KindleHF shared modules")
    local grid = dofile(modules .. "/action_grid.lua")
    local menus = dofile(modules .. "/action_menu.lua")
    local log = assert(io.open(output .. "/standalone-assistant.tsv", "w"))
    log:write("panel\tpair-fits\twraps-at\trows\tfirst-tap\tlast-tap\n")
    checkAssistantPanel(output, grid, menus, "Quick Settings", 18, log)
    checkAssistantPanel(output, grid, menus, "Quick Actions", 16, log)
    log:close()
    assert(not package.loaded.kindle_action_layout and not package.loaded.kindle_dialog_ownership,
        "The standalone fixture loaded KindleHF shared modules while running")
end

return Control
