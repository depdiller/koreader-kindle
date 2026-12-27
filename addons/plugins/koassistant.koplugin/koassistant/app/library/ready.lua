local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local FileManager = require("apps/filemanager/filemanager")
local logger = require("logger")
local util = require("util")

return function(AskGPT)
  -- Event handlers for registering buttons with different FileManager views
  function AskGPT:onFileManagerReady(filemanager)
    logger.info("KOAssistant: onFileManagerReady event received")

    -- Register immediately since FileManager should be ready
    self:addFileDialogButtons()

    -- Also register with a delay as a fallback
    UIManager:scheduleIn(0.1, function()
      logger.info("KOAssistant: Late registration of file dialog buttons (onFileManagerReady)")
      self:addFileDialogButtons()
    end)
  end

  -- Patch FileManager to add our multi-select button
  function AskGPT:patchFileManagerForMultiSelect()
    if not FileManager or not ButtonDialog then
      logger.warn("KOAssistant: Could not load required modules for multi-select patching")
      return
    end

    -- Patch ButtonDialog.new to inject our button into multi-select dialogs
    if not ButtonDialog._orig_new_koassistant then
      ButtonDialog._orig_new_koassistant = ButtonDialog.new

      ButtonDialog.new = function(self, o)
        -- Check if this is a FileManager multi-select dialog
        if o and o.buttons and o.title and type(o.title) == "string" and
           (o.title:find("file.*selected") or o.title:find("No files selected")) and
           FileManager.instance and FileManager.instance.selected_files then

          local fm = FileManager.instance
          local select_count = util.tableSize(fm.selected_files)
          local actions_enabled = select_count > 0

          local koassistant_plugin = fm.koassistant
          if actions_enabled and koassistant_plugin then
            -- Create the close callback
            local close_callback = function()
              -- The dialog will be assigned to the variable after construction
              UIManager:scheduleIn(0, function()
                local dialog = UIManager:getTopmostVisibleWidget()
                if dialog then
                  UIManager:close(dialog)
                end
                fm:onToggleSelectMode(true)
              end)
            end

            -- Add KOAssistant button
            local koassistant_button = koassistant_plugin:genMultipleKOAssistantButton(
              close_callback,
              not actions_enabled,
              fm.selected_files
            )

            if koassistant_button then
              -- Append at the very end
              table.insert(o.buttons, koassistant_button)
              logger.info("KOAssistant: Added multi-select button to dialog at end position " .. #o.buttons)
            end
          end
        end

        -- Call original constructor
        return ButtonDialog._orig_new_koassistant(self, o)
      end

      logger.info("KOAssistant: Patched ButtonDialog.new for multi-select support")
    end
  end
end
