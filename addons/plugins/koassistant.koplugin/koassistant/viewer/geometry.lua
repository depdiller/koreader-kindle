local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Screen = require("device").screen
local UIConstants = require("koassistant_ui.constants")

return function(self)
    -- Use passed configuration, or load from disk as fallback
    if not self.configuration then
      self.configuration = {}
      local ok, loaded_config = pcall(dofile, require("datastorage"):getSettingsDir() .. "/koassistant.koplugin/configuration.lua")
      if ok and loaded_config then
        self.configuration = loaded_config
      end
    end

    local features = self.configuration.features
    if features then
      self.compact_view = self.compact_view or features.compact_view
      self.dictionary_view = self.dictionary_view or features.dictionary_view
    end

    -- calculate window dimension using shared constants
    -- Uses Wikipedia-style dimensions: near-100% with tiny margin
    self.align = "center"
    self.region = Geom:new {
      x = 0, y = 0,
      w = Screen:getWidth(),
      h = Screen:getHeight(),
    }
    self.width = self.width or UIConstants.CHAT_WIDTH()

    -- Height calculation depends on view mode:
    -- - compact_view: fixed compact height (60%)
    -- - translate_view: dynamic height based on content, capped at max
    -- - standard: full Wikipedia-style height
    if self.compact_view then
      self.height = self.height or UIConstants.COMPACT_DIALOG_HEIGHT()
    elseif self.dictionary_view then
      self.height = self.height or UIConstants.CHAT_HEIGHT()
    elseif self.simple_view or self.translate_view or (self.configuration and self.configuration.features and self.configuration.features.translate_view) then
      -- Dynamic height for simple/translate view (like Wikipedia)
      -- Calculate based on content length, capped at max available height
      self.height = self.height or self:calculateDynamicHeight()
    else
      self.height = self.height or UIConstants.CHAT_HEIGHT()
    end

    self._find_next = false
    self._find_next_button = false
    self._old_virtual_line_num = 1

    if Device:hasKeys() then
      self.key_events.Close = { { Device.input.group.Back } }
    end

    if Device:isTouchDevice() then
      local range = Geom:new {
        x = 0, y = 0,
        w = Screen:getWidth(),
        h = Screen:getHeight(),
      }
      self.ges_events = {
        TapClose = {
          GestureRange:new {
            ges = "tap",
            range = range,
          },
        },
        Swipe = {
          GestureRange:new {
            ges = "swipe",
            range = range,
          },
        },
        MultiSwipe = {
          GestureRange:new {
            ges = "multiswipe",
            range = range,
          },
        },
        -- Allow selection of one or more words (see textboxwidget.lua):
        HoldStartText = {
          GestureRange:new {
            ges = "hold",
            range = range,
          },
        },
        HoldPanText = {
          GestureRange:new {
            ges = "hold_pan",
            range = range,
            rate = Screen.low_pan_rate and 5.0 or 30.0,
          },
        },
        HoldReleaseText = {
          GestureRange:new {
            ges = "hold_release",
            range = range,
          },
          -- callback function when HoldReleaseText is handled as args
          args = function(text, hold_duration, start_idx, end_idx, to_source_index_func)
            self:handleTextSelection(text, hold_duration, start_idx, end_idx, to_source_index_func)
          end
        },
        -- These will be forwarded to MovableContainer after some checks
        ForwardingTouch = { GestureRange:new { ges = "touch", range = range, }, },
        ForwardingPan = { GestureRange:new { ges = "pan", range = range, }, },
        ForwardingPanRelease = { GestureRange:new { ges = "pan_release", range = range, }, },
      }
    end
end
