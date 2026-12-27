local BD = require("ui/bidi")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local _ = require("gettext")
local directory = assert(os.getenv("KINDLE_VOCABULARY_SCENARIO"):match("^(.+)/[^/]+$"))
local Geometry = dofile(directory .. "/action-geometry.lua")

local function tap(box, offset)
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{
        x = box.x + offset, y = box.y + math.floor(box.h / 2),
    }, time = time.now() }))
    UIManager:forceRePaint()
end

local function checkRows(popup, scene, output, log)
    local toolbar = popup.button_table
    local rtl = BD.mirroredUILayout()
    local previous = assert(toolbar:getButtonById("prev_dict"))
    local next_button = assert(toolbar:getButtonById("next_dict"))
    local left, right = previous, next_button
    if rtl then left, right = next_button, previous end
    assert(left.icon == "chevron.left" and right.icon == "chevron.right")
    assert(left.dimen.x < right.dimen.x and left.dimen.w == right.dimen.w)
    assert(right.dimen.x + right.dimen.w - left.dimen.x == toolbar.width)
    assert(popup.dict_index == 1 and not previous.enabled and next_button.enabled)
    tap(next_button.dimen, rtl and next_button.dimen.w - 1 or 0)
    assert(popup.dict_index == 2 and previous.enabled and not next_button.enabled)
    log:write(scene, "\tadvance\t", popup.dict_index, "\n")
    tap(previous.dimen, rtl and 0 or previous.dimen.w - 1)
    assert(popup.dict_index == 1 and not previous.enabled and next_button.enabled)
    log:write(scene, "\treturn\t", popup.dict_index, "\n")
    local vocabulary = assert(toolbar:getButtonById("vocabulary"))
    assert(vocabulary.text == _("Add to Vocabulary") and not vocabulary.label_widget:isTruncated())
    log:write(scene, "\tlabel\t", vocabulary.text, "\n")
    log:write(scene, "\trows\t", #toolbar.buttons, "\n")
    for row_index, specs in ipairs(toolbar.buttons) do
        local grouping = toolbar.container[#toolbar.container - 1 - 4 * (#toolbar.buttons - row_index)]
        local row, ids = {}, {}
        for i = 1, #grouping do row[i] = grouping[rtl and #grouping - i + 1 or i] end
        for i = 1, #specs do ids[i] = specs[rtl and #specs - i + 1 or i].id end
        for i, id in ipairs(ids) do
            local button = row[2 * i - 1]
            assert(button == toolbar:getButtonById(id))
            log:write(scene, "\tcell\t", row_index, "\t", id, "\t", button.icon or "-", "\n")
        end
        Geometry.check(output, scene .. "-" .. row_index, row, ids, 0)
    end
end

return function(reader, _, output, finish)
    local gettext = require("gettext")
    local settings = assert(reader.koassistant).settings
    local initial_language = gettext.current_lang
    local log = assert(io.open(output .. "/dictionary-navigation.tsv", "w"))
    local variants = {
        { "ltr", { "dictionary", "wiki", "quick_define", "dictionary_deep" } },
        { "direct", { "dictionary" } },
        { "russian", { "dictionary", "wiki", "quick_define", "dictionary_deep" } },
        { "rtl", { "dictionary", "wiki", "quick_define", "dictionary_deep" } },
    }

    local function done(ok, error)
        BD.setup(initial_language)
        gettext.changeLang(initial_language)
        log:close()
        finish(ok, error)
    end

    local function run(i, old_popup)
        if i > #variants then return done(true) end
        local scene, actions = unpack(variants[i])
        settings:saveSetting("dictionary_popup_actions", actions)
        if scene == "russian" then
            assert(gettext.changeLang("ru"))
            gettext.translation["Add to Vocabulary"] = "Добавить это новое слово в Словарь изучения"
            gettext.translation["AI…"] = "ИИ…"
        elseif scene == "rtl" then
            gettext.changeLang(initial_language)
            BD.setup("ar")
            assert(BD.mirroredUILayout() and BD.rtlUIText())
        end
        reader.dictionary:onLookupWord("Choice", true)
        local deadline = time.now() + time.s(5)
        local function observe()
            local popup = reader.dictionary.dict_window
            if popup and popup ~= old_popup and UIManager:isWidgetShown(popup) then
                local ok, err = xpcall(function()
                    assert(#popup.results == 2, "Fixture must have exactly two native dictionary articles")
                    UIManager:forceRePaint()
                    checkRows(popup, scene, output, log)
                    popup:onClose()
                    UIManager:nextTick(function() run(i + 1, popup) end)
                end, debug.traceback)
                if not ok then done(false, err) end
            elseif time.now() >= deadline then
                done(false, "Native dictionary did not show")
            else
                UIManager:scheduleIn(0.05, observe)
            end
        end
        observe()
    end
    run(1)
end
