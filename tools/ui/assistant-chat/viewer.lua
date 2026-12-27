local controls = ...
local Device = controls.Device
local dbg = controls.dbg
local Event = controls.Event
local Geom = controls.Geom
local UIManager = controls.UIManager
local time = controls.time
local observe = controls.observe
local tap = controls.tap
local tapButton = controls.tapButton
local dir = controls.dir

local checkLanguageOptions = dofile(dir .. "language-and-options.lua")
local checkToolbar = dofile(dir .. "toolbar-and-copy.lua")
local checkMoreMenu = dofile(dir .. "more-menu.lua")
local checkReply = dofile(dir .. "reply.lua")
local checkFormattedAnswer = dofile(dir .. "formatted-answer.lua")
local checkRTL = dofile(dir .. "rtl.lua")
local checkComposer = dofile(dir .. "composer.lua")
local checkQuickPanels = dofile(dir .. "quick-panels.lua")
local checkLanguages = dofile(dir .. "languages.lua")

return function(reader, point, output, Viewer, language, translate)
    local screen = Device.screen
    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local actions = {}
    local notebook_store = require("koassistant_notebook")
    if not notebook_store.exists(reader.document.file) then assert(notebook_store.create(reader.document.file)) end
    local viewer = Viewer:new{
        _plugin = reader.koassistant,
        title = "Chat", text = ("A reply that can be read on a Kindle.\n\n"):rep(100),
        original_highlighted_text = "A book quote.", selection_data = {},
        configuration = {
            document_path = reader.document.file,
            features = { enable_web_search = true },
        },
        onAskQuestion = function(_, draft) actions.submitted = draft end,
        save_callback = function() actions.saved = true end,
        pin_callback = function() actions.pinned = true end,
    }
    local function swipeUp(box)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = "north", distance = math.floor(box.h * 0.8),
            pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h * 0.9) },
            time = time.now(),
        }))
        UIManager:forceRePaint()
    end
    local geometry = assert(io.open(output .. "/chat-geometry.tsv", "w"))
    geometry:write("id\tx\ty\tw\th\n")
    local function check(id, button, min_height)
        local box = assert(button, id).dimen
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= screen:getHeight(), "Offscreen action: " .. id)
        assert(box.w >= minimum and box.h >= (min_height or minimum), "Small action: " .. id)
        assert(not button.did_truncation_tweaks, "Reduced or wrapped label: " .. id)
        geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", id, box.x, box.y, box.w, box.h))
    end

    local function checkMenu(id, menu, trigger, below)
        local box = menu.movable.dimen
        local anchor = trigger.dimen
        local above_gap = anchor.y - box.y - box.h
        local below_gap = box.y - anchor.y - anchor.h
        local gap = below and below_gap or above_gap
        if below == "either" then gap = math.max(above_gap, below_gap) end
        assert(gap >= 0 and gap <= screen:scaleBySize(16), id .. " is separated from its trigger: " .. gap)
        assert(box.x < anchor.x + anchor.w and anchor.x < box.x + box.w, id .. " misses the trigger horizontally")
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= screen:getHeight(), "Offscreen menu: " .. id)
        geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", id, box.x, box.y, box.w, box.h))
    end

    local function checkFrameGap(id, box, frame)
        local gap = require("kindle_action_layout").frameClearance()
        local outside = math.max(frame.x - box.x - box.w, box.x - frame.x - frame.w,
            frame.y - box.y - box.h, box.y - frame.y - frame.h) >= gap
        local inside = box.x >= frame.x + gap and box.x + box.w <= frame.x + frame.w - gap
            and box.y >= frame.y + gap and box.y + box.h <= frame.y + frame.h - gap
        assert(inside or outside, ("%s crosses a window border: %s vs %s"):format(id, box, frame))
    end

    local function checkTitleMenu(id, menu, titlebar, bottom)
        local icon, box = titlebar.left_button.image.dimen, menu:getContentSize()
        if icon.y + icon.h + box.h <= bottom then
            assert(box.y == icon.y + icon.h, "The menu should attach below its icon")
        elseif icon.y >= box.h then
            assert(box.y + box.h == icon.y, "The menu should attach above its icon")
        end
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= bottom, "Offscreen title menu: " .. id)
        geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", id, box.x, box.y, box.w, box.h))
    end

    local function checkAttached(id, menu, trigger, parent, frame)
        local box = menu:getContentSize()
        local anchor = trigger.dimen
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= screen:getHeight(), "Offscreen menu: " .. id)
        assert(box:notIntersectWith(anchor), ("%s covers its trigger: %s vs %s"):format(id, box, anchor))
        if frame then checkFrameGap(id, box, frame) end
        if parent then
            assert(UIManager:isWidgetShown(parent), id .. " replaced its parent")
            if parent.getContentSize then checkFrameGap(id, box, parent:getContentSize()) end
        end
        geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", id, box.x, box.y, box.w, box.h))
    end

    local function showMore()
        tapButton(viewer.button_table:getButtonById("chat_actions"))
        return assert(viewer._actions_menu)
    end
    local function checkPositionAfterRecreation()
        local state = viewer:captureState()
        local bar = viewer.scroll_text_w.v_scroll_bar
        local low, high = bar.low, bar.high
        assert(low > 0 and state.scroll_ratio > low and state.scroll_ratio < high)
        local restored = Viewer:new{
            title = state.title, text = state.text, configuration = state.configuration,
            width = viewer.width - screen:scaleBySize(40),
            session_web_search_override = state.session_web_search_override,
            hide_highlighted_text = state.hide_highlighted_text,
        }
        UIManager:show(restored)
        restored:restoreScrollPosition(state.scroll_ratio)
        UIManager:forceRePaint()
        assert(restored.session_web_search_override == false and restored.hide_highlighted_text == true)
        local restored_bar = restored.scroll_text_w.v_scroll_bar
        assert(restored_bar.low <= state.scroll_ratio and restored_bar.high >= state.scroll_ratio
            and restored_bar.low > 0, "Restored chat lost its reading position")
        UIManager:close(restored)
        UIManager:forceRePaint()
    end

    local session = {
        Device = Device,
        dbg = dbg,
        Event = Event,
        Geom = Geom,
        UIManager = UIManager,
        time = time,
        tap = tap,
        tapButton = tapButton,
        observe = observe,
        reader = reader,
        point = point,
        output = output,
        Viewer = Viewer,
        language = language,
        translate = translate,
        screen = screen,
        actions = actions,
        viewer = viewer,
        swipeUp = swipeUp,
        geometry = geometry,
        check = check,
        checkMenu = checkMenu,
        checkTitleMenu = checkTitleMenu,
        checkAttached = checkAttached,
        showMore = showMore,
        checkPositionAfterRecreation = checkPositionAfterRecreation,
    }

    checkLanguageOptions(session)
    local toolbar, reply, history, raw_answer = checkToolbar(session)
    checkMoreMenu(session, toolbar, history)
    checkReply(session, toolbar, reply)

    local assistant = reader.koassistant
    local passage = ("A long selected line in two scripts: «слово». "):rep(80)
        .. "Last selected words."
    checkFormattedAnswer(session, history, raw_answer, passage)
    checkRTL(session)
    checkComposer(session, assistant, passage)
    checkQuickPanels(session, assistant)
    checkLanguages(session)
    geometry:close()
end
