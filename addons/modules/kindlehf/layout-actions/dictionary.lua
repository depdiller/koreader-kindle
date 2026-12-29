local Device = require("device")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local util = require("util")
local _ = require("gettext")
local base = require("datastorage"):getDataDir() .. "/patches/kindlehf/"
local Actions = dofile(base .. "lookup/reader-actions.lua")

local function copyButton(view, definition)
    if not Device:hasClipboard() then return end
    local function copy(full)
        if not Windows.isActive(view) then return end
        local article = view.results[view.dict_index]
        local text = view.word
        if full then
            if not article or article.no_result or article.dict == "" then return end
            text = article.definition
            if text and article.is_html then text = util.htmlToPlainText(text) end
        end
        if text and text:find("%S") then Actions.copy(util.trim(text)) end
    end
    return {
        id = "copy_word", text = definition and _("Copy definition") or _("Copy word"),
        callback = function() copy(definition) end,
        hold_callback = function() copy(not definition) end,
    }
end

-- Native Dictionary defers Highlight until close. Pin may retire an old
-- window after ReaderHighlight has already selected the next occurrence.
-- Save the requested range without clearing that new selection.
local function bindDeferredSave(view, snapshot)
    local highlight, reader = view.highlight, view.ui
    local selection = highlight and highlight.selected_text
    if not selection or not reader then return end
    local document, intact = reader.document, snapshot(selection)
    function view:_layout_highlight(preserve)
        if not self.save_highlight then return end
        local current = highlight.selected_text
        if self.ui ~= reader or reader.document ~= document or reader.highlight ~= highlight
                or not intact(selection) then
            self.save_highlight = false
            return
        end
        if current == selection and not preserve then return end
        self.save_highlight = false
        highlight.selected_text = selection
        local ok, err = pcall(highlight.saveHighlight, highlight)
        highlight.selected_text = current
        if not ok then error(err, 0) end
    end
end

-- KOReader's Highlight handler changes its own label via getButtonById.
-- When that label is in More or represented by a glyph, redirect only that
-- one repaint. The actual toggle and close-time save remain native.
local function bindHighlight(view, action, in_menu, native_hold)
    local run = action.callback
    if not in_menu and not action.icon then return end
    local label = action.text or _("Highlight")
    local cell = {
        setText = function(_, text)
            label = text
            if in_menu then action.text = text end
        end,
        refresh = function() end,
    }
    action.callback = function()
        local buttons = view.button_table.button_by_id
        local previous = buttons.highlight
        buttons.highlight = cell
        local ok, err = pcall(run)
        buttons.highlight = previous
        if not ok then error(err, 0) end
        if not in_menu and previous then
            previous:setIcon(view.save_highlight and "check" or action.icon, previous.width)
            previous:refresh()
        end
    end
    if action.icon and not native_hold then
        local Notification = require("ui/widget/notification")
        local UIManager = require("ui/uimanager")
        action.hold_callback = function() UIManager:show(Notification:new{ text = label }) end
    end
end

return function(api, protect, snapshot)
    function api.dictionary(view, buttons, groups, assistant, width)
        local config = package.loaded.kindle_button_layouts.get().layouts.dict
        local commands, native_hold = {}
        local unhighlight = _("Unhighlight")
        local function add(spec)
            if spec then commands[#commands + 1] = spec end
        end
        if groups.navigate then add(groups.prev_dict) end
        add(groups.vocabulary)
        for _, row in ipairs(buttons) do
            for _, item in ipairs(row) do
                if item.id == "search" or item.id == "highlight" then
                    if item.id == "highlight" then
                        native_hold = item.hold_callback
                        item.min_width = Layout.measure({ text = unhighlight, font_size = 18 }, Layout.target())
                    end
                    add(item)
                end
            end
        end
        add(copyButton(view, config.definition))
        add(assistant)
        if groups.navigate then add(groups.next_dict) end
        local rows, menu = api.rows("dict", { commands }, view, width)
        local function prepare(row, in_menu)
            for _, item in ipairs(row) do
                if item.id == "highlight" then
                    bindDeferredSave(view, snapshot)
                    bindHighlight(view, item, in_menu, native_hold)
                end
                if item.id == "vocabulary" then protect(view, item) end
                if item.id == "highlight" or item.id == "search" then
                    local run = item.callback
                    item.callback = function(...)
                        if not Windows.isActive(view) then return end
                        local session = view._pin_session
                        if session and (session.pending or session.view ~= view or session.empty) then return end
                        return run(...)
                    end
                end
            end
        end
        prepare(menu, true)
        local result = groups.rows
        for _, row in ipairs(rows) do
            prepare(row, false)
            for _, fitted in ipairs(Layout.toolbarRows(row, width)) do
                local icons = true
                for _, item in ipairs(fitted) do
                    if not item.icon then icons = false end
                end
                if icons then
                    for i, item in ipairs(fitted) do
                        item.width = Layout.equalColumnWidth(width, #fitted, i)
                    end
                end
                result[#result + 1] = fitted
            end
        end
        return result
    end
end
