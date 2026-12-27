local DocSettings = require("docsettings")
local FileStorage = require("koassistant_file_storage")

local Reference = {}

function Reference.open(document_path)
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local reader = ReaderUI and ReaderUI.instance
    if reader and reader.document and reader.document.file == document_path and reader.doc_settings then
        return reader.doc_settings
    end
    return DocSettings:open(document_path)
end

function Reference.save(settings, filename)
    local data = {}
    for key, value in pairs(settings.data) do data[key] = value end
    local reference = filename and { filename = filename, created = os.time() }
    data.koassistant_notebook_ref = reference
    local location, err = FileStorage.writeDocumentSettings(settings, data)
    if not location then return nil, err end
    settings:saveSetting("koassistant_notebook_ref", reference)
    return true
end

return Reference
