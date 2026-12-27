local DOIResolver = require("doi_resolver")

--- Get raw doc_props (with identifiers) from DocSettings for a file.
--- Raw props include the identifiers field that extendProps() filters out.
--- @param file string Document file path
--- @return table|nil Raw document properties, or nil
local function getRawDocProps(file)
    if not file then return nil end
    local DocSettings = require("docsettings")
    local ok, doc_settings = pcall(DocSettings.open, DocSettings, file)
    if ok and doc_settings then
        return doc_settings:readSetting("doc_props")
    end
    return nil
end

local function buildBookMetadata(title, authors, file, doc_props, document, doc_settings)
    return DOIResolver.buildBookMetadata(title, authors, file, doc_props, document, doc_settings)
end

return {
  build = buildBookMetadata,
  rawProps = getRawDocProps,
}
