local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local screen = Device.screen

local function assertStockProfile()
    local loaded = require("userpatch").execution_status
    for name in pairs(loaded) do
        assert(name:find("299-ui-test.lua", 1, true), "Unexpected project patch: " .. name)
    end
    for name in pairs(package.loaded) do
        assert(not name:match("^kindle_") and not name:match("^kindlehf"), "Unexpected project module: " .. name)
    end
end

local function tap(button)
    local box = button.dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", time = time.now(),
        pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) },
    }))
    UIManager:forceRePaint()
end

local function measure(dialog, title, log)
    UIManager:forceRePaint()
    local box = dialog.movable.dimen
    local crop = dialog.cropping_widget
    local max_width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.9)
    assert(dialog.title == title and box.w <= max_width + (crop and crop:getScrollbarWidth() or 0))
    assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
        and box.y + box.h <= screen:getHeight(), "Panel overflows the viewport")
    local target = math.ceil(8.5 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local labels = {}
    local rows = dialog.buttontable.buttons_layout
    for index, row in ipairs(rows) do
        assert(#row == 1 or #row == 2, "Unexpected number of columns")
        for _, button in ipairs(row) do
            local item = button.dimen
            assert(item.w >= target and item.h >= target and button.align == "center"
                and not button.did_truncation_tweaks, "Invalid action target: " .. button.text)
            labels[#labels + 1] = button.text
            log:write(("%s\t%d\t%s\t%d\t%d\n"):format(title, index, button.text, item.w, item.h))
        end
    end
    return labels
end

local function reveal(dialog, button)
    local crop = dialog.cropping_widget
    local viewport = crop and crop.dimen or dialog.movable.dimen
    for _ = 1, #dialog.buttontable.buttons_layout do
        local box = button.dimen
        if box.y >= viewport.y and box.y + box.h <= viewport.y + viewport.h then
            return crop and crop:getScrolledOffset().y or 0
        end
        assert(crop, "Offscreen action without a scrolling viewport")
        local previous = crop:getScrolledOffset().y
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = "north", distance = math.floor(viewport.h * 0.8), time = time.now(),
            pos = Geom:new{ x = viewport.x + math.floor(viewport.w / 2), y = viewport.y + math.floor(viewport.h * 0.9) },
        }))
        UIManager:forceRePaint()
        assert(crop:getScrolledOffset().y > previous, "Cannot reach " .. button.text)
    end
    error("Action did not scroll into view: " .. button.text)
end

local function measureThreshold(record)
    local grid = require("koassistant_ui.action_grid")
    local short, long = "Short", "Detailed model name"
    local function minimum(text)
        return math.max(screen:scaleBySize(112), grid.labelWidth(text, false) + 2 * Size.margin.default)
    end
    local function specs()
        return { { id = "short", text = short }, { id = "long", text = long } }
    end
    local left, right = minimum(short), minimum(long)
    local frame = Size.line.medium + 2 * (Size.border.window + Size.padding.button)
    local threshold = left + right + frame
    local paired, width = grid.layout(specs(), threshold, 8.5)
    local wrapped = grid.layout(specs(), threshold - 1, 8.5)
    assert(left < right and width == threshold and #paired == 1 and #paired[1] == 2
        and paired[1][1].id == "short" and paired[1][2].id == "long"
        and paired[1][1].width == left and paired[1][2].width == right)
    assert(#wrapped == 2 and #wrapped[1] == 1 and #wrapped[2] == 1
        and wrapped[1][1].id == "short" and wrapped[2][1].id == "long")
    record("threshold", table.concat({ width, paired[1][1].width, paired[1][2].width, frame }, ","))
    record("threshold-rows", paired[1][1].id .. "," .. paired[1][2].id)
    record("below-threshold-rows", wrapped[1][1].id .. "|" .. wrapped[2][1].id)
end

local function run(reader)
    assertStockProfile()
    local assistant = assert(reader.koassistant, "The packaged plugin did not start in the stock reader")
    local input = assert(io.open(output .. "/standalone-input.tsv", "wb"))
    input:write("event\tvalue\n")
    local function record(event, value)
        assert(input:write(event, "\t", value, "\n"))
    end
    measureThreshold(record)
    local log = assert(io.open(output .. "/standalone-panels.tsv", "w"))
    log:write("panel\trow\tlabel\twidth\theight\n")
    assistant:onKOAssistantAISettings()
    local settings = assert(UIManager:getTopmostVisibleWidget())
    measure(settings, "Quick Settings", log)
    screen:shot(output .. "/standalone-settings-first.png")
    local provider = assert(settings.buttontable:getButtonById("provider"))
    tap(provider)
    local choices = assert(settings._assistant_submenu, "Provider tap did not open the standalone menu")
    assert(UIManager:getTopmostVisibleWidget() == choices)
    assert(choices.movable.anchor() == provider.dimen, "Provider menu is detached from its action")
    record("provider-anchor", provider.text)
    require("koassistant_ui.action_menu").close(settings)
    assert(UIManager:getTopmostVisibleWidget() == settings)
    local settings_rows = settings.buttontable.buttons_layout
    local last_settings = settings_rows[#settings_rows][#settings_rows[#settings_rows]]
    record("settings-scroll", tostring(reveal(settings, last_settings)))
    screen:shot(output .. "/standalone-settings-last.png")
    tap(last_settings)
    local next_dialog = UIManager:getTopmostVisibleWidget()
    assert(next_dialog ~= settings and next_dialog ~= reader, "Last settings command did not open a window")
    record("last-setting", last_settings.text)
    UIManager:close(next_dialog)
    if UIManager:isWidgetShown(settings) then UIManager:close(settings) end
    assert(UIManager:getTopmostVisibleWidget() == reader)

    local service = assistant.action_service
    local features = assistant.settings:readSetting("features")
    local defaults = { unpack(service:getQuickActions()) }
    for _, id in ipairs(defaults) do service:removeFromQuickActions(id) end
    for _, utility in ipairs(require("koassistant_constants").QUICK_ACTION_UTILITIES) do
        features["qa_show_" .. utility.id] = false
    end
    assistant.settings:saveSetting("features", features)
    for i = 1, 24 do
        service:addUserAction{ text = "Local action " .. i, context = "book", prompt = "Fixture request" }
        service:addToQuickActions("ui_" .. i)
    end
    -- Replace the outbound request boundary after running the real action callback.
    local dispatched
    assistant.executeBookLevelAction = function(_, id) dispatched = id end
    local function openActions()
        assistant:onKOAssistantQuickActions()
        UIManager:forceRePaint()
        return assert(UIManager:getTopmostVisibleWidget())
    end
    local actions = openActions()
    local labels = measure(actions, "Quick Actions", log)
    assert(#labels == 24, "Action list did not retain all 24 registered commands")
    for i, label in ipairs(labels) do
        assert(label == "Local action " .. i, "Quick Actions changed the saved command order: " .. label)
    end
    local rows = actions.buttontable.buttons_layout
    screen:shot(output .. "/standalone-actions-first.png")
    tap(rows[1][1])
    assert(dispatched == "ui_1" and UIManager:getTopmostVisibleWidget() == reader)
    record("first-action", dispatched)
    actions = openActions()
    rows = actions.buttontable.buttons_layout
    local last_action = rows[#rows][#rows[#rows]]
    record("actions-scroll", tostring(reveal(actions, last_action)))
    screen:shot(output .. "/standalone-actions-last.png")
    tap(last_action)
    assert(dispatched == "ui_24" and UIManager:getTopmostVisibleWidget() == reader)
    record("last-action", dispatched)
    log:close()
    assert(input:close())
    assertStockProfile()
    print("STANDALONE_ACTIONS_OK")
end

local function waitForReader(attempts)
    local reader = require("apps/reader/readerui").instance
    if attempts > 0 and (not reader or UIManager:getTopmostVisibleWidget() ~= reader) then
        UIManager:scheduleIn(0.1, function() waitForReader(attempts - 1) end)
        return
    end
    local function finish(ok, err)
        if ok then
            print("KINDLE_UI_TEST_OK")
            UIManager:quit(0)
        else
            io.stderr:write(err .. "\n")
            UIManager:quit(1)
        end
    end
    local ok, err = xpcall(function()
        assert(reader and UIManager:getTopmostVisibleWidget() == reader, "Fixture book did not open")
        run(reader)
        local scenario = os.getenv("KINDLE_STANDALONE_HISTORY_SCENARIO")
        if scenario then
            return dofile(scenario)(reader, output, finish, assertStockProfile, tap)
        end
        finish(true)
    end, debug.traceback)
    if not ok then finish(false, err) end
end

UIManager:tickAfterNext(function() waitForReader(100) end)
