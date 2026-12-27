local NetworkMgr = require("ui/network/manager")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local T = require("ffi/util").template
local Dialogs = require("koassistant_dialogs")
local formatRelativeTime = require("koassistant.app.cache.relative_time")

return function(AskGPT, configuration, buildBookMetadata, getRawDocProps)
  local function chooseArtifact(self, action, action_id, file, title, authors, execute)
    -- Cache + source_selection: View/New popup (file browser — no scope available)
    local ActionCache = require("koassistant_action_cache")
    local cached = ActionCache.get(file, action_id)
    if not cached or not cached.result then
      if action.cache_as_summary then
        cached = ActionCache.getSummaryCache(file)
      elseif action.cache_as_analyze then
        cached = ActionCache.getAnalyzeCache(file)
      end
    end
    if cached and cached.result then
      local action_name = action.text or action_id
      local view_detail = ""
      if cached.timestamp then
        local rel_time = formatRelativeTime(cached.timestamp)
        if rel_time ~= "" then
          view_detail = " (" .. rel_time .. ")"
        end
      end
      local ButtonDialog = require("ui/widget/buttondialog")
      local self_ref = self
      local fb_dialog
      local fb_buttons = {}
      table.insert(fb_buttons, {{
        text = T(_("View %1"), action_name .. view_detail),
        callback = function()
          UIManager:close(fb_dialog)
          self_ref:viewCachedAction(action, action_id, cached, {
            skip_stale_popup = true,
            file = file,
            book_title = title,
            book_author = authors,
          })
        end,
      }})
      table.insert(fb_buttons, {{
        text = T(_("New %1…"), action_name),
        callback = function()
          UIManager:close(fb_dialog)
          execute()
        end,
      }})
      table.insert(fb_buttons, {{
        text = _("Cancel"),
        callback = function()
          UIManager:close(fb_dialog)
        end,
      }})
      fb_dialog = ButtonDialog:new{
        title = action_name,
        buttons = fb_buttons,
      }
      UIManager:show(fb_dialog)
    else
      execute()
    end
  end


  --- Execute an action from the file browser long-press menu (pinned action)
  --- Sets up book metadata context and calls executeDirectAction without requiring an open document.
  --- @param file string: Path to the book file
  --- @param title string: Book title
  --- @param authors string: Book authors
  --- @param book_props table: Book properties from file manager
  --- @param action_id string: The action ID to execute
  function AskGPT:executeFileBrowserAction(file, title, authors, book_props, action_id)
    -- Normalize multi-author strings (KOReader stores as newline-separated)
    if authors and authors:find("\n") then
      authors = authors:gsub("\n", ", ")
    end
    -- Set context flags (same pattern as showKOAssistantDialogForFile)
    configuration.features = configuration.features or {}
    configuration.features.is_general_context = nil
    configuration.features.is_book_context = true
    configuration.features.is_multi_book_context = nil
    configuration.features.book_metadata = buildBookMetadata(title, authors, file, getRawDocProps(file) or book_props)

    -- Build book context string for display at top of chat viewer
    local book_context = string.format("Title: %s.", title)
    if authors and authors ~= "" then
      book_context = book_context .. string.format(" Author: %s.", authors)
    end
    if book_props then
      if book_props.language then
        book_context = book_context .. string.format(" Language: %s.", book_props.language)
      end
    end
    configuration.features.book_context = book_context

    NetworkMgr:runWhenOnline(function()
      self:ensureInitialized()
      self:updateConfigFromSettings()

      local action = self.action_service:getAction("book", action_id)
      if not action then
        UIManager:show(InfoMessage:new{
          icon = "notice-warning",
          text = T(_("Action '%1' not found"), action_id),
        })
        return
      end

      -- Config copy pattern (same as executeBookLevelAction)
      local config_copy = {}
      for k, v in pairs(configuration or {}) do
        config_copy[k] = v
      end
      config_copy.features = {}
      for k, v in pairs((configuration or {}).features or {}) do
        config_copy.features[k] = v
      end

      -- Signal synthetic book metadata (same as _executeBookLevelActionDirect)
      config_copy.features._is_book_level_action = true

      if self:_checkRequirements(action) then return end

      local function execute()
        Dialogs.executeDirectAction(self.ui, action, book_context, config_copy, self)
      end
      if action.use_response_caching and not action.source_selection then
        self:showCacheActionPopup(action, action_id, execute, { file = file, book_title = title, book_author = authors })
      elseif action.use_response_caching and action.source_selection then
        chooseArtifact(self, action, action_id, file, title, authors, execute)
      else
        execute()
      end
    end)
  end
end
