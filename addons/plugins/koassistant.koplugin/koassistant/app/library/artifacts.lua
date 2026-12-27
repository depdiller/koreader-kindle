local _ = require("koassistant_gettext")

local function label(cache)
  local display = cache.name
  if not cache.is_pinned_group and not cache.is_section_group and not cache.is_wiki_group then
    -- Format with metadata: "X-Ray (65%, today)"
    local meta_parts = {}
    if cache.data then
      if cache.data.progress_decimal and cache.data.progress_decimal < 1.0 then
        local pct = math.floor(cache.data.progress_decimal * 100 + 0.5)
        table.insert(meta_parts, pct .. "%")
      end
      if cache.data.timestamp then
        local now = os.time()
        local today_t = os.date("*t", now)
        today_t.hour, today_t.min, today_t.sec = 0, 0, 0
        local cached_t = os.date("*t", cache.data.timestamp)
        cached_t.hour, cached_t.min, cached_t.sec = 0, 0, 0
        local days = math.floor((os.time(today_t) - os.time(cached_t)) / 86400)
        if days == 0 then
          table.insert(meta_parts, _("today"))
        elseif days < 30 then
          table.insert(meta_parts, string.format(_("%dd ago"), days))
        else
          table.insert(meta_parts, string.format(_("%dm ago"), math.floor(days / 30)))
        end
      end
    end
    if #meta_parts > 0 then
      display = display .. " (" .. table.concat(meta_parts, ", ") .. ")"
    end
  end
  return display
end

local function open(UIManager, self_ref, fb_menu, file, title, cache)
  if cache.is_section_group or cache.is_wiki_group or cache.is_pinned_group then
    local ArtifactBrowser = require("koassistant_artifact_browser")
    local selector = self_ref._cache_selector
    local close_all = function()
      UIManager:close(selector)
      if fb_menu then UIManager:close(fb_menu) end
    end
    if cache.is_section_xray_group then
      ArtifactBrowser:_showSectionXrayGroupPopup(
          cache.data, file, title, self_ref, cache._excluded_section_key, close_all)
    elseif cache.is_section_group then
      ArtifactBrowser:_showSectionGroupPopup(
          cache.data, file, title, self_ref, cache.section_type, cache._excluded_section_key, close_all)
    elseif cache.is_wiki_group then
      ArtifactBrowser:_showWikiGroupPopup(cache.data, file, self_ref, title, close_all)
    else
      ArtifactBrowser:_showPinnedGroupPopup(cache.data, file, title, close_all)
    end
  else
    UIManager:close(self_ref._cache_selector)
    -- Close file browser menu after selection
    if fb_menu then
      UIManager:close(fb_menu)
    end
    if cache.is_per_action then
      self_ref:viewCachedAction({ text = cache.name }, cache.key, cache.data, {
        file = cache.file, book_title = cache.book_title, book_author = cache.book_author,
      })
    else
      self_ref:showCacheViewer(cache)
    end
  end
end

local function selectArtifact(self_ref, file, title, caches)
  local UIManager = require("ui/uimanager")
  -- Capture file browser menu reference before showing popup
  local fb_menu = UIManager:getTopmostVisibleWidget()
  local ButtonDialog = require("ui/widget/buttondialog")
  local btn_rows = {}
  for _idx, cache in ipairs(caches) do
    table.insert(btn_rows, {{
      text = label(cache),
      callback = function()
        open(UIManager, self_ref, fb_menu, file, title, cache)
      end,
    }})
  end
  table.insert(btn_rows, {{
    text = _("Cancel"),
    callback = function()
      UIManager:close(self_ref._cache_selector)
    end,
  }})
  self_ref._cache_selector = ButtonDialog:new{
    title = _("View Artifacts"),
    buttons = btn_rows,
  }
  UIManager:show(self_ref._cache_selector)
end

return function(buttons, self, file, title, authors)
  -- View Artifacts (KOA) button - if any document cache exists for this file
  local ActionCache = require("koassistant_action_cache")
  local caches = ActionCache.getAvailableArtifactsWithPinned(file)
  -- Add book metadata for file browser context (no open book)
  for _idx, cache in ipairs(caches) do
    if not cache.is_pinned_group then
      cache.book_title = title
      cache.book_author = authors
      cache.file = file
    end
  end
  -- Refresh artifact index for this document (populates index for pre-existing artifacts)
  if #caches > 0 then
    ActionCache.refreshIndex(file)
    table.insert(buttons, {
      text = _("View Artifacts") .. " (KOA)",
      callback = function()
        selectArtifact(self, file, title, caches)
      end,
    })
  end
end
