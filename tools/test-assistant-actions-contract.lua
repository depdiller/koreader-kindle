-- Run from the repository root with luajit tools/test-assistant-actions-contract.lua.
package.path = "addons/plugins/koassistant.koplugin/?.lua;" .. package.path
local copied, notice, pending, dirty = nil, nil, nil, {}
package.loaded.device = {
    hasClipboard = function() return false end,
    screen = { scaleBySize = function(_, n) return n end },
    input = { setClipboardText = function(text) copied = text end },
}
package.loaded.koassistant_gettext = function(text) return text end
package.loaded["ui/size"] = { margin = { default = 5 } }
package.loaded["ui/widget/notification"] = { new = function(_, spec) return spec end }
package.loaded["ui/uimanager"] = {
    show = function(_, spec) assert(spec.timeout == 2) notice = spec.text end,
    isWidgetShown = function(_, viewer) return viewer.visible end,
    setDirty = function(_, viewer, mode, rect)
        assert(viewer.visible and mode == "ui")
        dirty[#dirty + 1] = rect
    end,
}
for _, name in ipairs({
    "ui/widget/buttondialog", "ui/widget/textwidget", "ffi/util",
    "koassistant_ui.action_menu", "koassistant_ui.action_grid",
}) do package.loaded[name] = {} end

local Actions = require("koassistant_ui.viewer_actions")
local Commands = require("koassistant_ui.viewer_commands")
local features = { enable_web_search = true, chat_saved = true }
local viewer = {
    configuration = { features = features }, frame = { dimen = { w = 350 } },
    getNotebookAction = function() return { enabled = true } end,
    original_highlighted_text = "quote",
}
local function picker(owner, id, label, translation, callback)
    assert(owner == viewer and id == "copy_chat" and label == "Copy Content" and not translation)
    pending = callback
end
local toolbar, rows = Actions.chat(viewer, picker)
local save, copy = toolbar[2], toolbar[3]
assert(save.text_func() == "Autosaved")
features.storage_key = "__SKIP__"
assert(save.text_func() == "Save")
features.storage_key, features.expanded_from_skip = nil, true
assert(save.text_func() == "Save")
features.expanded_from_skip, features.auto_save_chats = false, false
assert(save.text_func() == "Save")
features.auto_save_all_chats = true
assert(save.text_func() == "Autosaved")
save.callback()
assert(notice == "Save function not available")
viewer.save_callback = function(owner) assert(owner == viewer) notice = "saved" end
save.callback()
assert(notice == "saved")

local dictionary, buttons = Actions.dictionary(viewer, picker)
assert(dictionary[1].enabled and copy.enabled == false and buttons[1].enabled == nil)
buttons[1].callback()
assert(notice == "No response to copy")
package.loaded.koassistant_export = {
    fromHistory = function(history, selection, metadata, books)
        assert(selection == "quote" and metadata == "book" and books == "books")
        return history
    end,
    format = function(data, content, style) return data .. "/" .. content .. "/" .. style end,
}
features.book_metadata, features.books_info, features.is_multi_book_context = "book", "books", true
viewer.original_history = "original"
buttons[1].callback()
assert(copied == "original/response/markdown" and notice == "Copied")
features.dictionary_copy_content, features.copy_content = "global", "ask"
viewer._message_history = "current"
buttons[1].callback()
viewer._message_history, features.export_style = "next", "text"
pending("full")
assert(copied == "current/full/markdown")
features.copy_content = "response"
copy.callback()
assert(copied == "next/response/text")

local menu
function viewer:showActionsMenu(trigger, actions, width)
    assert(trigger == "chat_actions" and width == 340)
    menu = actions
end
Commands.chat(viewer, toolbar, rows, "quote", false)
toolbar[4].callback()
local web, quote = menu[4][1], menu[4][2]
assert(web.text_func() == "Web Search · ON" and quote.enabled_func())
web.callback()
features._assistant_passage_preview = true
assert(web.text_func() == "Web Search · OFF" and not quote.enabled_func())
web.callback()
features.enable_web_search = false
assert(web.text_func() == "Web Search · ON")

-- Explain moves the same navigation actions out of More and binds them to the live scrollbar.
viewer.title, viewer._language_control, viewer.render_markdown = "Explain", true, true
function viewer:getRegenerateAction() return {} end
local explain, more = Actions.chat(viewer, picker)
local nav = Commands.chat(viewer, explain, more, "quote", true)
local top, bottom = nav[1], nav[2]
assert(explain[1].text == "Reply in Chat…" and #more == 4 and not top.enabled and not bottom.enabled)
local scrolls = {}
local bar = { low = 0, high = 0.4, set = function(self, low, high) self.low, self.high = low, high end }
viewer.scroll_text_w = {
    v_scroll_bar = bar,
    scrollToRatio = function(_, ratio) scrolls[#scrolls + 1] = ratio end,
}
top.callback()
viewer.scroll_text_w.htmlbox_widget = { page_number = 1 }
top.callback()
assert(#scrolls == 0)
bottom.callback()
viewer.scroll_text_w.htmlbox_widget.page_number = 2
top.callback()
assert(#scrolls == 2 and scrolls[1] == 1 and scrolls[2] == 0)
viewer.render_markdown = false
viewer.scroll_text_w = {
    v_scroll_bar = bar,
    scrollToTop = function() scrolls[#scrolls + 1] = "first" end,
    scrollToBottom = function() scrolls[#scrolls + 1] = "last" end,
}
top.callback()
bottom.callback()
assert(scrolls[3] == "first" and scrolls[4] == "last" and dictionary[1].text_func() == "View formatted")

require("koassistant_ui.viewer_menu")(viewer)
function viewer:isExplainResult() return true end
viewer.button_table = { getButtonById = function(_, id) return id == "top" and top or bottom end }
for _, button in ipairs(nav) do
    button.dimen = button.id
    function button:enable() self.enabled = true end
    function button:disable() self.enabled = false end
end
viewer:bindAnswerNavigation()
assert(not top.enabled and bottom.enabled and #dirty == 0)
viewer.visible = true
bar:set(0.6, 1)
bar:set(0.6, 1)
assert(top.enabled and not bottom.enabled and table.concat(dirty, ",") == "top,bottom")
bar:set(0, 1)
assert(not top.enabled and not bottom.enabled and table.concat(dirty, ",") == "top,bottom,top")
print("Assistant viewer actions OK")
