local ConfirmBox = require("ui/widget/confirmbox")
local TextViewer = require("ui/widget/textviewer")
local Size = require("ui/size")
local Device = require("device")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local bookPassage = require("kindle_book_passage")

local Details = {}

function Details.removeCallback()
    local details = UIManager:getTopmostVisibleWidget()
    if not details or details.text_type ~= "bookmark" then return end
    local remove_text = _("Remove bookmark")
    local remove_note = _("Remove note…")
    for _, row in ipairs(details.buttons_table or {}) do
        for _, button in ipairs(row) do
            if (button.text == remove_text or button.text == remove_note) and button.enabled then
                return button.callback
            end
        end
    end
end

local function trackRemoval(remove, window)
    local open = remove.callback
    remove.callback = function()
        open()
        local confirmation = UIManager:getTopmostVisibleWidget()
        if getmetatable(confirmation) ~= ConfirmBox then return end
        local confirm = confirmation.ok_callback
        confirmation.ok_callback = function()
            -- Native confirmation closes itself after removing the annotation and its Details.
            Windows.detach(confirmation)
            return confirm()
        end
        Windows.track(window.details, confirmation)
    end
end

local function markerRemoval(remove, window, delete)
    local function removeNote()
        if not Windows.isActive(window.details) then return end
        UIManager:close(window.details)
        delete()
    end
    remove.text = _("Remove note…")
    remove.callback = function(confirmed)
        if confirmed == true then return removeNote() end
        bookPassage.confirm(window.details, {
            text = _("Remove this note?"),
            ok_text = _("Remove"),
            ok_callback = removeNote,
        })
    end
end

local function styleButtons(buttons, note)
    if note then
        local go_to_bookmark = buttons[4][1]
        local go = go_to_bookmark.callback
        go_to_bookmark.callback = function()
            go()
            note:onClose()
        end
    end
    local height = Layout.target() - 2 * Size.padding.buttontable
    for _, row in ipairs(buttons) do
        for _, button in ipairs(row) do
            button.height = height
            button.font_bold = false
        end
    end
end

local function configureNote(opts, window, actions)
    local item = window.item
    opts.book_title = (window.ui.doc_props or {}).display_title
    opts.book_passage = item.text_orig or item.text
    opts.text = item.note or ""
    opts.show_menu = false
    opts.passage_replaces_close = true
    opts.alignment = "left"
    opts.auto_para_direction = true
    actions[2].font_bold = true
    local width = opts.width or Screen:getWidth() - Screen:scaleBySize(30)
    local remove = actions[1]
    if item.note and item.drawer == "none" and remove.enabled then
        markerRemoval(remove, window, window.prepareDelete())
    elseif item.note then
        remove.text = _("Remove annotation…")
    end
    Layout.fit(actions, width - 2 * TextViewer.button_padding)
end

function Details.construct(window, new, cls, opts)
    styleButtons(opts.buttons_table, window.note)
    local actions = opts.buttons_table[3]
    trackRemoval(actions[1], window)
    local item = window.item
    if item and (item.drawer or item.note) then
        configureNote(opts, window, actions)
        cls = bookPassage.viewer
    end
    window.details = new(cls, opts)
    return window.details
end

function Details.track(window)
    if not window.details then return end
    window.details.note_editor_owner = true
    Windows.track(window.note or window.ui, window.details)
end

return Details
