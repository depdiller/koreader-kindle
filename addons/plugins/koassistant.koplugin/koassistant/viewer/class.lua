local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")

return function()
    return InputContainer:extend {
      title = nil,
      text = nil,
      width = nil,
      height = nil,
      buttons_table = nil,
      -- See TextBoxWidget for details about these options
      -- We default to justified and auto_para_direction to adapt
      -- to any kind of text we are given (book descriptions,
      -- bookmarks' text, translation results...).
      -- When used to display more technical text (HTML, CSS,
      -- application logs...), it's best to reset them to false.
      alignment = "left",
      justified = true,
      render_markdown = true, -- Convert markdown to HTML for display
      strip_markdown_in_text_mode = true, -- Strip markdown syntax in plain text mode
      markdown_font_size = 20, -- Font size for markdown rendering
      text_align = "justify", -- Text alignment for markdown: "justify" or "left"
      lang = nil,
      para_direction_rtl = nil,
      auto_para_direction = true,
      alignment_strict = false,

      title_face = Font:getFace("smallinfofont"), -- Regular weight (default x_smalltfont is Bold)
      title_multilines = nil,         -- see TitleBar for details
      title_shrink_font_to_fit = nil, -- see TitleBar for details
      text_face = Font:getFace("x_smallinfofont"),
      fgcolor = Blitbuffer.COLOR_BLACK,
      text_padding = Size.padding.large,
      text_margin = Size.margin.small,
      button_padding = Size.padding.default,
      -- Bottom row with Close, Find buttons. Also added when no caller's buttons defined.
      add_default_buttons = nil,
      default_hold_callback = nil,   -- on each default button
      find_centered_lines_count = 5, -- line with find results to be not far from the center

      onAskQuestion = nil,
      save_callback = nil, -- New callback for saving chat
      export_callback = nil, -- New callback for exporting chat
      tag_callback = nil, -- Callback for tagging chat (receives showTagDialog function)
      pin_callback = nil, -- Callback for pinning/unpinning response as artifact
      star_callback = nil, -- Callback for starring/unstarring conversation
      get_pin_state = nil, -- Function returning (is_pinned, pin_id)
      get_star_state = nil, -- Function returning is_starred
      scroll_to_bottom = false, -- Whether to scroll to bottom on show
      scroll_to_last_question = false, -- Whether to scroll to last user question on show

      -- Recreate function for rotation handling
      -- Set by dialogs.lua to enable window recreation on screen rotation
      _recreate_func = nil,

      -- Session-only toggle for hiding highlighted text (does not persist)

      -- Session-only web search override (nil = follow global, true = force on, false = force off)
      session_web_search_override = nil,

      -- Compact view mode (used for dictionary lookups)
      compact_view = false,

      -- Dictionary view mode (full-size with dictionary buttons)
      dictionary_view = false,

      -- Minimal buttons mode (used for dictionary lookups)
      -- Frequent commands and a menu for the rest
      minimal_buttons = false,

      -- Translate view mode (special view for translations)
      -- Shows: MD/Text, Copy, Expand, Toggle Quote, Close
      translate_view = false,

      -- Session toggle for hiding original text in translate view
      translate_hide_quote = false,

      -- Original highlighted text for translate view toggle
      original_highlighted_text = nil,

      -- Simple view mode (read-only viewer for cached analyses)
      -- Shows only: MD/Text, Copy, Scroll, Close (plus Regenerate/Delete if callbacks provided)
      simple_view = false,

      -- Callbacks for simple_view regenerate/delete functionality
      -- on_regenerate: function() called when user clicks Regenerate (should close viewer and regenerate)
      -- on_delete: function() called when user clicks Delete (should close viewer and clear cache)
      -- cache_type_name: display name for confirmation dialogs (e.g., "X-Ray", "Summary", "Analysis")
      on_regenerate = nil,
      regenerate_label = nil,  -- Custom label for regenerate button (e.g., "Update" instead of "Regenerate")
      on_delete = nil,
      cache_type_name = nil,

      -- Artifact viewer context (simple_view only)
      -- _info_text: pre-built multi-line string for Info popup (model, date, source, etc.)
      -- _artifact_file: book file path for cross-navigation and Open button
      -- _artifact_key: current artifact key for excluding from "Other Artifacts" list
      -- _artifact_book_title/author: for passing to cross-navigation viewers
      -- _book_open: whether the book is currently open in the reader
      _info_text = nil,
      _artifact_file = nil,
      _artifact_key = nil,
      _artifact_book_title = nil,
      _artifact_book_author = nil,
      _book_open = false,

      -- Callbacks for notebook viewer (simple_view for notebooks)
      -- on_edit: function() called when user clicks Edit (should close viewer and open editor)
      -- on_open_reader: function() called when user clicks Open in Reader (should close viewer and open ReaderUI)
      -- on_export: function() called when user clicks Export (for non-cache content like notebooks)
      on_edit = nil,
      on_open_reader = nil,
      on_export = nil,

      -- Metadata for cache export (simple_view only)
      -- Contains: cache_type, book_title, book_author, progress_decimal, model, timestamp, used_annotations
      cache_metadata = nil,

      -- Original cache content without metadata header (simple_view only)
      -- Used by copy/export to avoid duplicating metadata already added by Export.formatCacheContent()
      _cache_content = nil,

      -- Selection position data for "Save to Note" feature
      -- Contains pos0, pos1, sboxes, pboxes for recreating highlight
      selection_data = nil,

      -- Configuration passed from dialogs.lua (must be in defaults to ensure proper option merging)
      configuration = nil,
    }
end
