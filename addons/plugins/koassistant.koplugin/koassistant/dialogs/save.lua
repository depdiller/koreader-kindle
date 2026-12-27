local Compose = require("koassistant_compose")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local function autoSaveResponse(writer, config, document_path, history)
    local path = Compose.autoPath(document_path, config.features)
    if path == false then
        logger.info("KOAssistant: Chat not saved (storage_key = __SKIP__)")
        return
    end
    local id = writer(path, config, history:getSuggestedTitle())
    if id then
        logger.info("KOAssistant: Auto-saved chat with id: " .. tostring(id))
    else
        logger.warn("KOAssistant: Failed to auto-save chat")
    end
end

local function scheduleSave(writer, config, document_path, history, valid)
    if not (config and config.features and config.features.auto_save_all_chats) then return end
    UIManager:scheduleIn(0.1, function()
        if not valid or valid() then autoSaveResponse(writer, config, document_path, history) end
    end)
end

return { auto = autoSaveResponse, schedule = scheduleSave }
