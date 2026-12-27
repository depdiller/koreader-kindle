local controls = ...
local UI = controls.UI
local top = controls.top
local tap = controls.tap
local button = controls.button
local bounds = controls.bounds
local book = controls.book
local clear = controls.clear
local fixedCallback = controls.fixedCallback

return function(reader, probe, repair)
    local state = "assistant.notebook-and-metadata/save-target-title-and-notebook-editor"
    local Notebook = require("koassistant_notebook")
    local Manager = require("koassistant_notebook_manager")
    local docs = {}
    local index = {}
    for i, name in ipairs({"Oak", "Pine"}) do
        local path = book(name)
        docs[i] = path
        assert(Notebook.append(Notebook.getPath(path), "# " .. name .. "\n\n## First entry\n\n"
            .. ("A sheltered forest beside the river. "):rep(16) .. "\n\n## Second entry\n\nEnd."))
        index[path] = {modified = 1700000010-i}
    end
    G_reader_settings:saveSetting("koassistant_notebook_index", index)
    Manager:showNotebookBrowser()
    local menu = top()
    assert(#menu.item_table == 2 and menu.item_table[1].text == "Oak")
    probe(state, "notebook-list", menu.item_table[1].text)
    local options = tap(menu.item_group[1])
    probe(state, "notebook-options", bounds(button(options, "View")))
    local viewer = tap(button(options, "View"))
    assert(viewer.simple_view and viewer.text:find("Second entry"))
    viewer:showViewerSettings()
    local settings = top()
    local font = assert(settings:getButtonById("font_size"))
    probe(state, "notebook-settings", bounds(font))
    tap(font)
    for size = 12, 32 do
        if size ~= 12 then viewer:showFontSizeSpinner() end
        local spinner = top()
        assert(spinner.value_min == 12 and spinner.value_max == 32 and spinner.value_step == 1)
        spinner:update(size)
        UI:forceRePaint()
        if size == 12 then probe(state, "notebook-font-picker", bounds(spinner)) end
        local row = spinner.layout[#spinner.layout]
        assert(row[#row].text == "Set")
        tap(row[#row])
        clear(viewer)
        assert(viewer.markdown_font_size == size and viewer.configuration.features.markdown_font_size == size)
        probe(state, "notebook-size-" .. size, size .. "/" .. bounds(viewer.scroll_text_w))
    end
    for _, alignment in ipairs({"right", "left", "justify"}) do
        viewer:showViewerSettings()
        local panel = top()
        local changed = fixedCallback("koassistant_chatgptviewer.lua:5612", "table", function()
            tap(panel:getButtonById("alignment"))
        end, repair, "align-" .. alignment)
        if changed then
            assert(UI:isWidgetShown(panel) and panel:getButtonById("alignment").text:find("Alignment: "))
            assert(viewer.configuration.features.text_align == alignment)
            repair("align-" .. alignment, viewer.text_align)
        end
        clear(viewer)
        assert(viewer.text_align == alignment, tostring(viewer.text_align))
        probe(state, "notebook-" .. alignment, viewer.text_align)
    end
    viewer:onClose()
    assert(top() == menu)
    for _, choice in ipairs({"Cancel","Delete"}) do
        options = tap(menu.item_group[1])
        local confirm = tap(button(options, "Delete Notebook"))
        assert(getmetatable(confirm) == require("ui/widget/confirmbox"))
        local action = button(confirm.movable[1][1][3], choice)
        probe(state, "notebook-" .. choice:lower(), bounds(action))
        tap(action)
        assert(Notebook.exists(docs[1]) == (choice == "Cancel") and Notebook.exists(docs[2]))
    end
    local remaining = top()
    assert(#remaining.item_table == 1 and remaining.item_table[1].text == "Pine")
    probe(state, "notebook-remaining", remaining.item_table[1].text)
end
