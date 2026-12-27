--- Text selection handler matching ChatGPTViewer behavior:
--- 1 word → auto dictionary, 2+ words → selection popup
--- @param text string Selected text
--- @param opts table Options: ui, plugin, viewer (TextViewer for highlight clearing)
local function handleTextSelection(text, opts)
    local ui = opts.ui

    -- Count words: 1 word → auto dictionary, 2+ → popup
    local word_count = 0
    if text then
        for _w in text:gmatch("%S+") do
            word_count = word_count + 1
            if word_count > 1 then break end
        end
    end

    local function clear_highlight()
        local viewer = opts.viewer
        if viewer and viewer.scroll_text_w and viewer.scroll_text_w.text_widget then
            local tw = viewer.scroll_text_w.text_widget
            if tw.clearHighlight and tw:clearHighlight() then
                tw:redrawHighlight()
            end
        end
    end

    if word_count == 1 then
        -- Single word: auto dictionary lookup (fast path)
        if ui and ui.dictionary then
            ui.dictionary:onLookupWord(text)
            clear_highlight()
            return
        end
    end

    -- 2+ words or no dictionary: show selection popup via shared builder
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local viewer = opts.viewer
    local titlebar = viewer.titlebar
    local protected = { titlebar.dimen, viewer.button_table.dimen, titlebar.right_button.dimen }
    if titlebar.left_button then protected[#protected + 1] = titlebar.left_button.dimen end
    ChatGPTViewer.buildTextSelectionPopup(text, {
        owner = viewer,
        ui = ui,
        plugin = opts.plugin,
        configuration = opts.plugin and opts.plugin.configuration,
        clear_highlight = clear_highlight,
        protected = protected,
    })
end

return handleTextSelection
