local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Progress = require("koassistant.app.scope.progress")
local ButtonDialog = require("ui/widget/buttondialog")

local Lists = {}

local function deleteSection(cache, file, sec, reopen)
  local confirm
  confirm = ButtonDialog:new{
    title = T(_("Delete section '%1'?"), sec.label),
    buttons = {
      {{
        text = _("Delete"),
        callback = function()
          UIManager:close(confirm)
          cache.clear(file, sec.key)
          reopen()
        end,
      }},
      {{
        text = _("Cancel"),
        callback = function()
          UIManager:close(confirm)
        end,
      }},
    },
  }
  UIManager:show(confirm)
end

--- Show a list popup of existing sections for any action type.
--- @param action table The action definition
--- @param action_id string The action ID
function Lists.show(self, action, action_id)
  local ActionCache = require("koassistant_action_cache")

  local file = self.ui and self.ui.document and self.ui.document.file
  if not file then return end

  local prefix = ActionCache.getSectionPrefix(action_id)
  if not prefix then return end

  local sections = ActionCache.getSections(file, prefix)
  if #sections == 0 then
    UIManager:show(InfoMessage:new{ text = _("No sections found."), timeout = 2 })
    return
  end

  local doc = self.ui and self.ui.document
  local self_ref = self
  local section_dialog
  local buttons = {}
  local action_name = action.text or action_id
  for _idx, sec in ipairs(sections) do
    local page_summary = ActionCache.reconvertPageSummary(sec.data, doc)
    local detail = Progress.section(page_summary, sec.data)
    table.insert(buttons, {{
      text = sec.label .. detail,
      callback = function()
        UIManager:close(section_dialog)
        self_ref:viewCachedAction(action, action_id, sec.data, {
          section_key = sec.key,
          section_label = sec.label,
        })
      end,
      hold_callback = function()
        UIManager:close(section_dialog)
        deleteSection(ActionCache, file, sec, function()
          self_ref:_showSectionList(action, action_id)
        end)
      end,
    }})
  end

  table.insert(buttons, {{
    text = _("Cancel"),
    callback = function()
      UIManager:close(section_dialog)
    end,
  }})

  local group_name = ActionCache.getSectionGroupName(action_id) or action_name
  section_dialog = ButtonDialog:new{
    title = string.format("%s (%d)", group_name, #sections),
    buttons = buttons,
  }
  UIManager:show(section_dialog)
end

--- Show a list popup of all section X-Rays for the current book.
--- @param opts table|nil: Optional { file, book_title, book_author } for file browser context
function Lists.xrays(self, opts)
  local ActionCache = require("koassistant_action_cache")

  local file = (self.ui and self.ui.document and self.ui.document.file) or (opts and opts.file)
  if not file then return end

  local sections = ActionCache.getSectionXrays(file)
  if #sections == 0 then
    UIManager:show(InfoMessage:new{ text = _("No Section X-Rays found."), timeout = 2 })
    return
  end

  -- Reconvert XPointers to current pages if book is open (font-size independence)
  local doc = self.ui and self.ui.document

  local self_ref = self
  local section_dialog
  local buttons = {}
  for _idx, sec in ipairs(sections) do
    local page_summary = ActionCache.reconvertPageSummary(sec.data, doc)
    local detail = Progress.section(page_summary, sec.data, true)
    table.insert(buttons, {{
      text = sec.label .. detail,
      callback = function()
        UIManager:close(section_dialog)
        self_ref:showCacheViewer({
          name = T(_("Section X-Ray: %1"), sec.label),
          key = sec.key,
          data = sec.data,
          file = file,
          book_title = opts and opts.book_title,
          book_author = opts and opts.book_author,
        })
      end,
      hold_callback = function()
        UIManager:close(section_dialog)
        self_ref:_showSectionXrayOptions(sec, file, opts)
      end,
    }})
  end

  table.insert(buttons, {{
    text = _("Cancel"),
    callback = function()
      UIManager:close(section_dialog)
    end,
  }})

  section_dialog = ButtonDialog:new{
    title = T(_("View Section X-Rays (%1)"), #sections),
    buttons = buttons,
  }
  UIManager:show(section_dialog)
end

return Lists
