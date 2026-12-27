local DocSettings = require("docsettings")
local Export = require("koassistant_export")

local context = ...
local app_directory = context.app_directory
local attributes = context.attributes
local book = context.book
local doc_directory = context.doc_directory
local doc_settings = context.doc_settings
local metadata_file = context.metadata_file
local read = context.read
local util = context.util

-- A failed custom cover copy must leave the source and previously published copy intact.
local ffiutil = require("ffi/util")
local alternate_cover = app_directory .. "/cover.png"
local active_cover = doc_directory .. "/cover.png"
assert(Export.saveToFile("Custom cover", alternate_cover))
assert(Export.saveToFile("Existing cover", active_cover))
function doc_settings:getCustomCoverFile(reset)
    if not reset and attributes(alternate_cover) then return alternate_cover end
end
function util.splitFilePathName(path) return path:match("(.*/)([^/]+)") end
ffiutil.copyFile = function(source, target, sync)
    assert(source == alternate_cover and target == active_cover .. ".copy-tmp" and sync)
    assert(Export.saveToFile("Partial copy", target))
    return "disk full"
end
assert(require("koassistant_file_storage").writeDocumentSettings(doc_settings, doc_settings.data))
assert(read(alternate_cover) == "Custom cover" and read(active_cover) == "Existing cover")
assert(not attributes(active_cover .. ".copy-tmp"))
ffiutil.copyFile = function(source, target)
    assert(Export.saveToFile(read(source), target))
end
local sync_dir = ffiutil.fsyncDirectory
ffiutil.fsyncDirectory = function(path)
    if path == active_cover then return false, "Cannot sync destination directory" end
    return sync_dir(path)
end
assert(require("koassistant_file_storage").writeDocumentSettings(doc_settings, doc_settings.data))
assert(read(alternate_cover) == "Custom cover")
ffiutil.fsyncDirectory = sync_dir
assert(require("koassistant_file_storage").writeDocumentSettings(doc_settings, doc_settings.data))
assert(not attributes(alternate_cover) and read(active_cover) == "Custom cover")

local active_metadata = doc_directory .. "/custom_metadata.lua"
assert(Export.saveToFile("Custom metadata", active_metadata))
function DocSettings:open(path)
    assert(path == book)
    return doc_settings
end
function DocSettings:hasSidecarFile() return true end
function DocSettings:findCustomCoverFile() return active_cover end
function DocSettings:findCustomMetadataFile() return active_metadata end
function doc_settings:flush(_, no_custom_metadata)
    assert(no_custom_metadata)
    return doc_directory
end
function doc_settings:purge(keep, parts)
    assert(keep == metadata_file and parts.doc_settings)
    assert(not parts.custom_cover_file and not parts.custom_metadata_file)
end
ffiutil.copyFile = function() error("Copied a sidecar onto itself") end
DocSettings.updateLocation(book, book)
assert(read(active_cover) == "Custom cover" and read(active_metadata) == "Custom metadata")
