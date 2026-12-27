local _ = require("koassistant_gettext")
local FileManager = require("apps/filemanager/filemanager")
local logger = require("logger")
local ActionService = require("action_service")

return function(AskGPT)
  local addArtifacts = require("koassistant.app.library.artifacts")

  -- Split flat button list into rows of max N, equally distributed
  -- Example: 5 buttons, max 4 -> rows of 3+2; 7 buttons -> 4+3; 8 -> 4+4
  local function splitIntoRows(buttons, max_per_row)
    if #buttons == 0 then return nil end
    if #buttons <= max_per_row then return { buttons } end
    local num_rows = math.ceil(#buttons / max_per_row)
    local base = math.floor(#buttons / num_rows)
    local extra = #buttons % num_rows  -- first 'extra' rows get base+1 items
    local rows = {}
    local idx = 1
    for r = 1, num_rows do
      local row_size = base + (r <= extra and 1 or 0)
      local row = {}
      for _j = 1, row_size do
        table.insert(row, buttons[idx])
        idx = idx + 1
      end
      table.insert(rows, row)
    end
    return rows
  end

  local function closeDialog()
    local UIManager = require("ui/uimanager")
    local current_dialog = UIManager:getTopmostVisibleWidget()
    if current_dialog and current_dialog.close then
      UIManager:close(current_dialog)
    end
  end

  local function bookTitle(book_props, file)
    -- Title fallback: book_props → DocSettings (display_title/title) → filename
    local title = book_props and book_props.title or nil
    if not title or title == "" then
      local DocSettings = require("docsettings")
      local doc_settings = DocSettings:open(file)
      local doc_props = doc_settings:readSetting("doc_props")
      title = doc_props and (doc_props.display_title or doc_props.title) or nil
    end
    if not title or title == "" then
      title = file:match("([^/]+)%.[^%.]+$") or file:match("([^/]+)$")
    end
    return title
  end

  -- Button generator for all KOA file dialog buttons (utilities + main)
  -- Returns array of rows (max 4 buttons per row, equally distributed)
  function AskGPT:generateFileDialogRows(file, is_file, book_props)
    logger.info("KOAssistant: generateFileDialogRows called with file=" .. tostring(file))

    -- Only show buttons for document files
    if not is_file or not self:isDocumentFile(file) then
      return nil
    end

    -- Get features for settings (read fresh from settings, not stale CONFIG)
    local features = self.settings:readSetting("features") or {}

    -- Check notebook and chat status
    local Notebook = require("koassistant_notebook")
    local has_notebook = Notebook.exists(file)
    local has_chats = self:documentHasChats(file)

    local buttons = {}

    -- Main Chat/Action button (always first - primary entry point)
    local title = bookTitle(book_props, file)
    local authors = book_props and book_props.authors or ""
    local self_ref_main = self
    table.insert(buttons, {
      text = _("Chat/Action") .. " (KOA)",
      callback = function()
        closeDialog()
        self_ref_main:showKOAssistantDialogForFile(file, title, authors, book_props)
      end,
    })

    -- Notebook (KOA) button - respects settings
    local show_notebook = features.show_notebook_in_file_browser ~= false  -- default true
    local require_existing = features.notebook_button_require_existing ~= false  -- default true
    if show_notebook and (has_notebook or not require_existing) then
      table.insert(buttons, {
        text = _("Notebook") .. " (KOA)",
        callback = function()
          closeDialog()
          self:openNotebookForFile(file)  -- view mode
        end,
        hold_callback = function()
          closeDialog()
          self:openNotebookForFile(file, true)  -- edit mode
        end,
      })
    end

    -- Chat History (KOA) button - only if chats exist
    if has_chats then
      table.insert(buttons, {
        text = _("Chat History") .. " (KOA)",
        callback = function()
          closeDialog()
          self:showChatHistoryForFile(file)
        end,
      })
    end

    addArtifacts(buttons, self, file, title, authors)

    -- Pinned file browser actions (user-selected via Action Manager hold menu)
    local fb_actions = self.action_service and self.action_service:getFileBrowserActions() or {}
    if #fb_actions > 0 then
      local self_ref = self
      for _idx, fb_action in ipairs(fb_actions) do
        local full_action = self.action_service and self.action_service:getAction("book", fb_action.id)
        table.insert(buttons, {
          text = ActionService.getActionDisplayText(full_action or fb_action, features) .. " (KOA)",
          callback = function()
            closeDialog()
            self_ref:executeFileBrowserAction(file, title, authors, book_props, fb_action.id)
          end,
        })
      end
    end

    -- Split into rows of max 4, equally distributed
    logger.info("KOAssistant: Returning " .. #buttons .. " button(s) in rows")
    return splitIntoRows(buttons, 4)
  end

  -- Button generator for multiple file selection
  function AskGPT:generateMultiSelectButtons(file, is_file, book_props)
    -- Check if we have multiple files selected
    if FileManager.instance and FileManager.instance.selected_files and
       next(FileManager.instance.selected_files) then
      logger.info("KOAssistant: Multiple files selected")
      return {
        {
          text = _("Compare with KOAssistant"),
          callback = function()
            closeDialog()
            self:compareSelectedBooks(FileManager.instance.selected_files)
          end,
        },
      }
    end
  end
end
