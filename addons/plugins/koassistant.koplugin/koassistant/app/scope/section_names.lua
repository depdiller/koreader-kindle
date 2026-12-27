local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Chapters = require("koassistant.app.scope.chapters")
local confirmReplace = require("koassistant.app.scope.confirm_replace")

local Names = {}

local function ask(InputDialog, entry, fields, on_name)
  local input_dialog
  input_dialog = InputDialog:new{
    title = fields.title,
    description = fields.description,
    input = Chapters.suggestName(entry),
    input_hint = fields.hint,
    buttons = {{
      {
        text = _("Cancel"),
        id = "close",
        callback = function()
          UIManager:close(input_dialog)
        end,
      },
      {
        text = fields.submit,
        is_enter_default = true,
        callback = function()
          local label = input_dialog:getInputText()
          if not label or label == "" then
            UIManager:show(InfoMessage:new{ text = _("Please enter a name."), timeout = 2 })
            return
          end
          if #label > 80 then label = label:sub(1, 80) end
          UIManager:close(input_dialog)
          on_name(label, (label:gsub(":", "-")))
        end,
      },
    }},
  }
  UIManager:show(input_dialog)
  input_dialog:onShowKeyboard()
end

--- Show name input for a Section X-Ray, then trigger generation.
--- @param action table: The base xray action definition
--- @param entry table: TOC entry { title, start_page, end_page, depth }
function Names.xray(self, action, entry)
  local InputDialog = require("ui/widget/inputdialog")
  local cache = require("koassistant_action_cache")
  require("prompts/actions")
  ask(InputDialog, entry, {
    title = _("Section X-Ray Name"),
    description = T(_("Pages %1–%2"),
        self.ui.document.getPageNumberInFlow and self.ui.document:getPageNumberInFlow(entry.start_page) or entry.start_page,
        self.ui.document.getPageNumberInFlow and self.ui.document:getPageNumberInFlow(entry.end_page) or entry.end_page),
    hint = _("Enter a name for this Section X-Ray"),
    submit = _("Generate"),
  }, function(label, cache_label)
    local function generate()
      self:_generateSectionXray(action, entry, label, cache_label)
    end
    local file = self.ui and self.ui.document and self.ui.document.file
    local cache_key = cache.SECTION_XRAY_PREFIX .. cache_label
    if file and cache.get(file, cache_key) then
      confirmReplace(T(_("A Section X-Ray named '%1' already exists. Replace it?"), label), generate)
    else
      generate()
    end
  end)
end

local function checkDuplicate(cache, file, doc, prefix, entry, name, label, cache_label, done)
  local key = prefix .. cache_label
  if file and cache.get(file, key) then
    confirmReplace(T(_("A section '%1' already exists for %2. Replace it?"), label, name), done)
    return
  end

  -- A differently named section over the same range also needs confirmation.
  local match = file and doc and entry.start_page and entry.end_page
      and cache.findBestSectionForScope(file, doc, prefix, entry.start_page, entry.end_page)
  if match and match.key ~= key then
    confirmReplace(T(_("A %1 for this page range already exists: \"%2\". Replace it?"), name, match.label), function()
      cache.clear(file, match.key)
      done()
    end)
  else
    done()
  end
end

--- Show name input for a section action, with duplicate check, then execute or confirm.
--- @param action table The action definition
--- @param action_id string The action ID
--- @param entry table TOC entry { title, start_page, end_page }
--- @param opts table|nil { source_mode = string, action_label = string, on_confirm = function(label) }
---   When on_confirm is provided, calls it with the confirmed name instead of executing.
function Names.section(self, action, action_id, entry, opts)
  local InputDialog = require("ui/widget/inputdialog")
  local cache = require("koassistant_action_cache")
  local action_label = (opts and opts.action_label) or action.text or action_id
  local on_confirm = opts and opts.on_confirm

  ask(InputDialog, entry, {
    title = _("Name this section"),
    description = T(_("%1 · Pages %2–%3"), action_label,
        self.ui.document.getPageNumberInFlow and self.ui.document:getPageNumberInFlow(entry.start_page) or entry.start_page,
        self.ui.document.getPageNumberInFlow and self.ui.document:getPageNumberInFlow(entry.end_page) or entry.end_page),
    hint = _("Enter a name for this section"),
    submit = on_confirm and _("Confirm") or _("Generate"),
  }, function(label, cache_label)
    local prefix = cache.getSectionPrefix(action_id)
    if not prefix then return end
    local doc = self.ui and self.ui.document
    local file = doc and doc.file
    checkDuplicate(cache, file, doc, prefix, entry, action_label, label, cache_label, function()
      if on_confirm then
        on_confirm(label)
      else
        self:_executeSectionAction(action, action_id, entry, label, opts)
      end
    end)
  end)
end

return Names
