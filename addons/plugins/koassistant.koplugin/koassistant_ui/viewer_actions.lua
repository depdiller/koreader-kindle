local Device = require("device")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local _ = require("koassistant_gettext")

local Actions = {}

local function notify(text)
  UIManager:show(Notification:new{ text = text, timeout = 2 })
end

-- Skipped chats can still be saved manually after expansion.
function Actions.autosaves(features)
  return features and not features.expanded_from_skip and features.storage_key ~= "__SKIP__"
    and (features.auto_save_all_chats or (features.auto_save_chats ~= false and features.chat_saved))
end

local function webSearchEnabled(viewer)
  if viewer.session_web_search_override ~= nil then
    return viewer.session_web_search_override
  end
  local features = viewer.configuration and viewer.configuration.features
  return features and features.enable_web_search
end

local function copyButton(viewer, showContentPicker, dictionary)
  local button = {
    icon = "hl.copy",
    id = "copy_chat",
    hold_callback = function() notify(_("Copy")) end,
    callback = function()
      local history = viewer._message_history or viewer.original_history
      if not history then
        notify(dictionary and _("No response to copy") or _("No chat to copy"))
        return
      end
      if viewer._language_control then
        viewer:copyResponse()
        return
      end

      local features = viewer.configuration and viewer.configuration.features or {}
      local content = features.copy_content or "full"
      if dictionary then
        local choice = features.dictionary_copy_content or "response"
        if choice ~= "global" then content = choice end
      end
      local style = features.export_style or "markdown"
      local function copy(selected_content)
        local Export = require("koassistant_export")
        local books = features.is_multi_book_context and features.books_info or nil
        local data = Export.fromHistory(history, viewer.original_highlighted_text, features.book_metadata, books)
        local text = Export.format(data, selected_content, style)
        Device.input.setClipboardText(text)
        notify(_("Copied"))
      end

      if content == "ask" then
        showContentPicker(viewer, "copy_chat", _("Copy Content"), false, copy)
      else
        copy(content)
      end
    end,
  }
  if not dictionary then button.enabled = Device:hasClipboard() end
  return button
end

local function markdownButton(viewer, enabled)
  return {
    id = "toggle_markdown",
    enabled = enabled,
    text_func = function()
      return viewer.render_markdown and _("View as plain text") or _("View formatted")
    end,
    callback = function() viewer:toggleMarkdown() end,
    hold_callback = function() notify(_("Toggle between markdown and plain text display")) end,
  }
end

function Actions.dictionary(viewer, showContentPicker)
  return { markdownButton(viewer, true) }, { copyButton(viewer, showContentPicker, true) }
end

-- The viewer replaces its scroll widget when switching between Markdown and plain text.
local function navigation(viewer)
  return {{
    text = _("Top"),
    id = "top",
    callback = function()
      local scroll = viewer.scroll_text_w
      if viewer.render_markdown then
        local box = scroll.htmlbox_widget
        if box and box.page_number ~= 1 then scroll:scrollToRatio(0) end
      else
        scroll:scrollToTop()
      end
    end,
    hold_callback = viewer.default_hold_callback,
    allow_hold_when_disabled = true,
  }, {
    text = _("Bottom"),
    id = "bottom",
    callback = function()
      local scroll = viewer.scroll_text_w
      if viewer.render_markdown then
        scroll:scrollToRatio(1)
      else
        scroll:scrollToBottom()
      end
    end,
    hold_callback = viewer.default_hold_callback,
    allow_hold_when_disabled = true,
  }}
end

function Actions.chat(viewer, showContentPicker)
  local toolbar = {{
    text = viewer.title == _("Explain") and _("Reply in Chat…") or _("Reply…"),
    id = "ask_another_question",
    font_bold = true,
    callback = function() viewer:askAnotherQuestion() end,
  }, {
    id = "save_chat",
    text_func = function()
      local features = viewer.configuration and viewer.configuration.features
      return Actions.autosaves(features) and _("Autosaved") or _("Save")
    end,
    callback = function()
      if viewer.save_callback then
        viewer.save_callback(viewer)
      else
        notify(_("Save function not available"))
      end
    end,
    hold_callback = viewer.default_hold_callback,
  }, copyButton(viewer, showContentPicker)}

  local notebook = viewer:getNotebookAction()
  notebook.enabled = notebook.enabled and not viewer._language_control
  local rows = {
    {{
      text = _("Book note"),
      id = "save_to_note",
      enabled = not viewer._language_control and viewer.selection_data ~= nil,
      opens_submenu = true,
      callback = function(anchor, parent) viewer:saveToNote(anchor, parent) end,
      hold_callback = function() notify(_("Save response as note on highlighted text")) end,
    }, notebook},
    {{
      text = _("Tags"),
      id = "tag_chat",
      callback = function()
        if viewer.tag_callback then
          viewer.tag_callback(viewer)
        else
          notify(_("Tag function not available"))
        end
      end,
      hold_callback = function() notify(_("Add or manage tags for this chat")) end,
    }, {
      text = _("Pin") .. " / " .. _("Star"),
      id = "pin_star",
      opens_submenu = true,
      callback = function(anchor, parent) viewer:showPinStarDialog(anchor, parent) end,
    }},
    {{
      text = _("Export"),
      id = "export_chat",
      opens_submenu = true,
      callback = function(anchor, parent) viewer:showExportDialog(anchor, parent) end,
      hold_callback = function() notify(_("Save chat to file")) end,
    }, markdownButton(viewer)},
    {{
      id = "toggle_web_search",
      text_func = function()
        return _("Web Search") .. " · " .. (webSearchEnabled(viewer) and _("ON") or _("OFF"))
      end,
      callback = function() viewer.session_web_search_override = not webSearchEnabled(viewer) end,
      hold_callback = function() notify(_("Toggle web search for this session (Anthropic, Gemini)")) end,
    }, {
      id = "toggle_highlight",
      text_func = function()
        return viewer.hide_highlighted_text and _("Show Quote") or _("Hide Quote")
      end,
      enabled_func = function()
        return viewer.original_highlighted_text and viewer.original_highlighted_text ~= ""
          and not viewer.configuration.features._assistant_passage_preview
      end,
      callback = function() viewer:toggleHighlightVisibility() end,
      hold_callback = function() notify(_("Toggle highlighted text display in chat")) end,
    }},
    navigation(viewer),
  }
  return toolbar, rows
end

return Actions
