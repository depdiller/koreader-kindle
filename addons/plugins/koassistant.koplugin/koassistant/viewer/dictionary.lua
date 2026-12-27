local Device = require("device")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local ViewerActions = require("koassistant_ui.viewer_actions")
local _ = require("koassistant_gettext")
local showContentPicker = require("koassistant.viewer.picker").content

return function(self)
    -- Compact dictionary toolbar and optional actions
    local dictionary_actions, dictionary_buttons = ViewerActions.dictionary(self, showContentPicker)

    -- Save the AI response to the original book selection.
    table.insert(dictionary_actions, {
      text = _("Book note"),
      id = "save_to_note",
      enabled = not self._language_control and self.selection_data ~= nil,
      callback = function()
        self:saveToNote()
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = self.selection_data
            and _("Save AI response as note on highlighted word")
            or _("No selection data available (word position not captured)"),
          timeout = 2,
        })
      end,
    })

    -- Wikipedia lookup
    table.insert(dictionary_actions, {
      text = _("Wikipedia"),
      enabled = self.original_highlighted_text ~= nil and self.original_highlighted_text ~= "",
      id = "lookup_wikipedia",
      callback = function()
        local word = self.original_highlighted_text
        if word and word ~= "" then
          local ReaderUI = require("apps/reader/readerui")
          local reader_ui = ReaderUI.instance
          if reader_ui and reader_ui.wikipedia then
            reader_ui.wikipedia:onLookupWikipedia(word, true, nil, false, nil)
          else
            UIManager:show(Notification:new{
              text = _("Wikipedia not available"),
              timeout = 2,
            })
          end
        else
          UIManager:show(Notification:new{
            text = _("No word to look up"),
            timeout = 2,
          })
        end
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = _("Look up word in Wikipedia"),
          timeout = 2,
        })
      end,
    })

    if self:isDefinitionView() then
      table.insert(dictionary_buttons, self:getVocabularyAction())
    end

    if self.compact_view then
      table.insert(dictionary_actions, {
        text = _("Expand"),
        id = "expand_view",
        enabled = true,
        callback = function() self:expandToDictionaryView() end,
      })
    end
    table.insert(dictionary_buttons, {
      text = _("Open in Chat"),
      id = "open_in_chat",
      font_bold = true,
      callback = function() self:expandToFullView() end,
    })

    local has_rerun = self.configuration._rerun_action
    table.insert(dictionary_actions, self:getRegenerateAction())
    if self._show_sent_book_text and not Device:isTouchDevice() then
      table.insert(dictionary_actions, self:getSentBookTextAction())
    end

    -- Action switcher (re-run with another dictionary action)
    -- Get current action and other dictionary popup actions
    local current_action = self.configuration and self.configuration._rerun_action
    local other_actions = {}
    if has_rerun and self.configuration._rerun_plugin then
      local action_service = self.configuration._rerun_plugin.action_service
      if action_service then
        local all_dict_actions = action_service:getDictionaryPopupActionObjects(true)
        for _i, action in ipairs(all_dict_actions) do
          if (not current_action or action.id ~= current_action.id)
              and not action.exclude_from_compact then
            table.insert(other_actions, action)
          end
        end
      end
    end

    table.insert(dictionary_actions, {
      text = #other_actions == 1 and require("action_service").getActionDisplayText(
          other_actions[1], self.configuration.features) or _("Switch action…"),
      id = "switch_action",
      enabled = has_rerun and #other_actions > 0,
      opens_submenu = #other_actions > 1,
      callback = function(anchor, parent)
        if not has_rerun or #other_actions == 0 then return end

        -- If only one other action, switch directly
        if #other_actions == 1 then
          self:rerunAction(other_actions[1])
          return
        end

        -- Show popup with other actions
        local action_buttons = {}
        for _i, action in ipairs(other_actions) do
          table.insert(action_buttons, {
            text = require("action_service").getActionDisplayText(action, self.configuration.features),
            callback = function()
              self:rerunAction(action)
            end,
          })
        end
        self:showShortMenu(anchor, _("Switch action"), action_buttons, false, parent)
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = #other_actions > 0
            and _("Switch to a different dictionary action")
            or _("No other dictionary actions available"),
          timeout = 2,
        })
      end,
    })
    return dictionary_actions, dictionary_buttons
end
