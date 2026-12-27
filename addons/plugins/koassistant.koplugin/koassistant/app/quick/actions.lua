local ActionService = require("action_service")
local Constants = require("koassistant_constants")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local Gear = require("koassistant.app.quick.gear")
local Panel = require("koassistant.app.quick.panel")

local QUICK_ACTIONS_FONT_SIZE = 16
local UTILITY_ICONS = {
  -- translate_page intentionally omitted (action-like, first utility)
  new_book_chat = "\u{1F4AC}",       -- 💬
  continue_last_chat = "\u{21A9}\u{FE0F}", -- ↩️
  general_chat = "\u{1F5E8}\u{FE0F}", -- 🗨️
  chat_history = "\u{1F4DC}",        -- 📜
  notebook = "\u{1F4D3}",            -- 📓
  view_caches = "\u{1F4E6}",         -- 📦
  ai_quick_settings = "\u{2699}\u{FE0F}", -- ⚙️
}

local function addBookActions(plugin, features, addButton, close)
  for _, action_id in ipairs(plugin.action_service:getQuickActions()) do
    local action = plugin.action_service:getAction("book", action_id)
    if action and action.enabled ~= false then
      addButton({
        text = ActionService.getActionDisplayText(action, features),
        callback = function()
          close()
          plugin:executeBookLevelAction(action_id)
        end,
      })
    end
  end
end

local function utilityLabel(id, emoji_enabled)
  local label = Constants.getQuickActionUtilityText(id, _)
  local emoji = UTILITY_ICONS[id]
  if emoji then
    label = Constants.getEmojiText(emoji, label, emoji_enabled)
  end
  return label
end

local function addUtilities(plugin, features, addButton, close, viewCache)
  local ActionCache = require("koassistant_action_cache")
  local file = plugin.ui.document.file
  local icons = features.enable_emoji_panel_icons == true
  local utilities = {}
  for _, utility in ipairs(Constants.QUICK_ACTION_UTILITIES) do
    utilities[utility.id] = utility
  end

  for _idx, id in ipairs(plugin.action_service:getQaUtilitiesOrder()) do
    local utility = utilities[id]
    if utility then
      local enabled = features["qa_show_" .. id]
      if enabled == nil then enabled = utility.default end

      if enabled and id == "view_caches" then
        if #ActionCache.getAvailableArtifactsWithPinned(file) > 0 then
          addButton({
            text = Constants.getEmojiText(UTILITY_ICONS[id], _("View Artifacts"), icons),
            callback = viewCache,
          })
        end
      elseif enabled then
        addButton({
          text = utilityLabel(id, icons),
          callback = function()
            close()
            plugin[utility.callback](plugin)
          end,
        })
      end
    end
  end
end

-- Actions belong to the book currently open in ReaderUI.
return function(self, Dialog)
  -- Only available in reader mode
  if not self.ui or not self.ui.document then
    UIManager:show(InfoMessage:new{
      icon = "notice-warning",
      text = _("Quick Actions is only available while reading a book."),
    })
    return true
  end

  local dialog
  local buttons = {}
  local features = self.settings:readSetting("features") or {}

  local function addButton(button)
    if features.qa_left_align == true then button.align = "left" end
    buttons[#buttons + 1] = button
  end

  local function close()
    UIManager:close(dialog)
  end
  addBookActions(self, features, addButton, close)
  addUtilities(self, features, addButton, close, function()
    -- Keep this panel until the user actually chooses an artifact.
    self:viewCache(dialog)
  end)

  dialog = Panel.new(Dialog, buttons, QUICK_ACTIONS_FONT_SIZE, {
    title = _("Quick Actions"),
    left_icon_tap_callback = function()
      Gear.actions(self, features, dialog)
    end,
  })
  UIManager:show(dialog)
  return true
end
