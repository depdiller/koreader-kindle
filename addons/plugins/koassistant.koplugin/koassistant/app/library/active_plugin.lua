local FileManager = require("apps/filemanager/filemanager")

local function activeFileDialogPlugin()
  local manager = FileManager.instance
  if manager then return manager.koassistant end
  local reader = package.loaded["apps/reader/readerui"]
  return reader and reader.instance and reader.instance.koassistant
end

return activeFileDialogPlugin
