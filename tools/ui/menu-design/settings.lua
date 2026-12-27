local UIManager = require("ui/uimanager")

local fixture = ...
local baseline = fixture.baseline
local choose = fixture.choose
local label = fixture.label
local output = fixture.output
local shot = fixture.shot
local tap = fixture.tap

return function(reader)
    local function captureSection(menu, file, first, second, layout)
        local from, to
        for position, item in ipairs(menu.item_table) do
            if first and label(item):find(first, 1, true) then from = position end
            if label(item):find(second, 1, true) then to = position end
        end
        if not first and to then
            from = to - 1
            if not menu.item_table[from].callback then from = from - 1 end
        end
        assert(from and to and from < to)
        if not baseline then
            assert(to == from + 1 and menu.item_table[from].separator == true, "Missing section boundary in " .. file)
        end
        local page = math.ceil(from / menu.perpage)
        menu:onGotoPage(page)
        layout:write(string.format("%s\t%d\t%d\t%d\t%d\t%s\n", file,
            #menu.item_table, from, to, menu.perpage, tostring(menu.item_table[from].separator == true)))
        shot(file)
        if page < math.ceil(#menu.item_table / menu.perpage) then
            menu:onNextPage()
            shot(file .. "-continued")
        end
    end

    reader.menu:onShowMenu(4)
    local menu = reader.menu.menu_container[1]
    choose(menu, "KOAssistant")
    shot("assistant-settings")
    choose(menu, "Privacy & Data")
    shot("privacy-data")
    menu:backToUpperMenu()
    local layout = assert(io.open(output .. "/sections.tsv", "w"))
    layout:write("section\titems\tbefore\tafter\tper_page\tnative_separator\n")
    choose(menu, "Display Settings")
    choose(menu, "Rendering")
    captureSection(menu, "rendering", "Plain Text Options", "Text Mode for Dictionary", layout)
    menu:backToUpperMenu()
    menu:backToUpperMenu()
    choose(menu, "KOReader Integration")
    captureSection(menu, "integration", "Show in Gesture Menu", "Recap Reminder", layout)
    menu:backToUpperMenu()
    choose(menu, "Provider:")
    captureSection(menu, "provider", nil, "Quick setup: Local provider", layout)
    choose(menu, "Quick setup: Local provider")
    local presets = assert(UIManager:getTopmostVisibleWidget())
    assert(presets.title == "Select local provider")
    shot("local-provider-picker")
    if not baseline then
        local hint = assert(presets._added_widgets and presets._added_widgets[1], "Missing URL guidance")
        assert(hint.text:find("localhost", 1, true))
        local target = require("kindle_action_layout").target()
        for _, row in ipairs(presets.buttontable.buttons_layout) do
            assert(row[1].dimen.h >= target, "Local provider preset has a small touch target")
        end
    end
    tap(presets.buttontable.buttons_layout[1][1])
    local form
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title == "Add: LM Studio" then form = widget break end
    end
    assert(form and form:getFields()[2] == "http://localhost:1234/v1/chat/completions",
        "The local preset did not open its prefilled URL")
    shot("local-provider-form")
    UIManager:close(form)
    menu:backToUpperMenu()
    choose(menu, "Model:")
    captureSection(menu, "model", nil, "Add custom model", layout)
    layout:close()
    reader.menu:onCloseReaderMenu()
end
