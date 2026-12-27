local Screen = require("device").screen
local UIConstants = require("koassistant_ui.constants")

return function(ChatGPTViewer)
  -- Calculate dynamic height for translate view (Wikipedia-style sizing)
  -- Estimates content height based on text length and caps at max available height
  -- Returns height that fits content or max, whichever is smaller
  function ChatGPTViewer:calculateDynamicHeight()
    local max_height = UIConstants.CHAT_HEIGHT()  -- Maximum: Wikipedia-style full height

    -- Estimate chrome height (title bar + buttons + padding)
    -- Estimate space for the title, toolbar, and content padding.
    local chrome_height = Screen:scaleBySize(170)

    -- If no text, use a reasonable default
    if not self.text or self.text == "" then
      -- Minimum height: enough for chrome + a few lines
      return math.min(Screen:scaleBySize(300), max_height)
    end

    -- Estimate line height based on font size
    -- Default markdown font is 20, gives roughly 1.5x for line height with spacing
    local font_size = self.markdown_font_size or 20
    local estimated_line_height = Screen:scaleBySize(math.floor(font_size * 1.8))

    -- Estimate content width (width minus padding/margins)
    local content_width = self.width and (self.width - Screen:scaleBySize(40)) or (Screen:getWidth() * 0.85)

    -- Estimate characters per line (rough: ~0.5 of font size per character on average)
    local chars_per_line = math.floor(content_width / (font_size * 0.6))
    chars_per_line = math.max(chars_per_line, 20)  -- Minimum reasonable chars per line

    -- Estimate number of lines from text length
    -- Account for line breaks in text
    local text_length = #self.text
    local newline_count = select(2, self.text:gsub("\n", "\n"))
    local estimated_lines = math.ceil(text_length / chars_per_line) + newline_count

    -- Calculate estimated content height
    local content_height = estimated_lines * estimated_line_height

    -- Add chrome and some padding
    local total_height = content_height + chrome_height + Screen:scaleBySize(40)

    -- Minimum height: at least enough to show something useful
    local min_height = Screen:scaleBySize(250)

    -- Return clamped height
    return math.max(min_height, math.min(total_height, max_height))
  end
end
