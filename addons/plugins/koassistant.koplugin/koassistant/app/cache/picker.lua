local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")

local Presentation = require("koassistant.app.cache.presentation")

local function grouped(cache)
  return cache.is_section_group or cache.is_wiki_group or cache.is_pinned_group
end

local function openGroup(self, browser, cache, file, parent_dialog)
  local props = self.ui and self.ui.doc_props
  local book_title = props and (props.display_title or props.title)
  local selector = self._cache_selector
  local close_all = function()
    UIManager:close(selector)
    if parent_dialog then UIManager:close(parent_dialog) end
  end
  if cache.is_section_xray_group then
    browser:_showSectionXrayGroupPopup(
        cache.data, file, book_title, self, cache._excluded_section_key, close_all)
  elseif cache.is_section_group then
    browser:_showSectionGroupPopup(
        cache.data, file, book_title, self, cache.section_type, cache._excluded_section_key, close_all)
  elseif cache.is_wiki_group then
    browser:_showWikiGroupPopup(cache.data, file, self, book_title, close_all)
  else
    browser:_showPinnedGroupPopup(cache.data, file, book_title, close_all)
  end
end

local function openArtifact(self, cache, parent_dialog)
  UIManager:close(self._cache_selector)
  -- Close parent dialog (e.g., QA panel) only when user picks an artifact
  if parent_dialog then UIManager:close(parent_dialog) end
  if cache.is_per_action then
    self:viewCachedAction({ text = cache.name }, cache.key, cache.data)
  else
    self:showCacheViewer(cache)
  end
end

--- Show available cached content for the current document.
return function(self, parent_dialog)
  if not self.ui or not self.ui.document or not self.ui.document.file then
    UIManager:show(InfoMessage:new{
      text = _("No book open"),
    })
    return
  end

  local ActionCache = require("koassistant_action_cache")
  local ArtifactBrowser = require("koassistant_artifact_browser")
  local file = self.ui.document.file

  local caches = ActionCache.getAvailableArtifactsWithPinned(file, nil, self.ui.document)

  -- Refresh artifact index for this document (populates index for pre-existing artifacts)
  ActionCache.refreshIndex(file)

  if #caches == 0 then
    UIManager:show(InfoMessage:new{
      text = _("No cached content found for this document.\n\nRun X-Ray, Recap, X-Ray (Simple), Document Summary, or Document Analysis to create reusable caches."),
    })
    return
  end

  -- Always show popup selector with metadata (even for single artifact)
  local buttons = {}
  for _idx, cache in ipairs(caches) do
    -- Format with metadata: "X-Ray (65%, today)" or pinned indicator
    local display = cache.name
    if not grouped(cache) and cache.data then
      local detail = Presentation.detail(cache.data.progress_decimal, cache.data.timestamp)
      if detail ~= "" then display = display .. detail end
    end
    table.insert(buttons, {{
      text = display,
      callback = function()
        if grouped(cache) then
          openGroup(self, ArtifactBrowser, cache, file, parent_dialog)
        else
          openArtifact(self, cache, parent_dialog)
        end
      end,
    }})
  end
  table.insert(buttons, {{
    text = _("Cancel"),
    callback = function()
      UIManager:close(self._cache_selector)
    end,
  }})

  self._cache_selector = ArtifactBrowser:newPicker(_("View Artifacts"), buttons)
  UIManager:show(self._cache_selector)
end
