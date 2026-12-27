-- Resolve every target and stage all affected files before writing the first batch.
local function classify(all_chats, exists, targets, missing)
    for path, data in pairs(all_chats) do
        assert(type(path) == "string" and type(data) == "table" and type(data.chats) == "table",
            "Invalid chat data for " .. tostring(path))
        if path == "__GENERAL_CHATS__" or path == "__MULTI_BOOK_CHATS__"
            or exists(path) then
            targets[#targets + 1] = path
        else
            missing[#missing + 1] = path
        end
    end
    table.sort(targets)
    table.sort(missing)
end

return function(chat_manager, all_chats, merge_mode, settings, files)
    local targets, missing, snapshot, seen, reset_open_settings = {}, {}, {}, {}, {}
    local old_index = settings:readSetting("koassistant_chat_index")
    local saved_index
    if old_index then
        saved_index = {}
        for path, entry in pairs(old_index) do saved_index[path] = entry end
    end
    local suffix = files.suffix()
    local writing = false
    local function stage(path)
        if not seen[path] then
            snapshot[#snapshot + 1] = files.stage(path, suffix)
            seen[path] = true
        end
    end
    local ok, restore_err = pcall(function()
        classify(all_chats, files.exists, targets, missing)
        for _, path in ipairs(targets) do
            local paths, reset = chat_manager:chatRestorePaths(path)
            for _, affected in ipairs(paths) do stage(affected) end
            if reset then reset_open_settings[#reset_open_settings + 1] = reset end
        end
        if #reset_open_settings > 0 and settings.file then
            stage(settings.file)
            stage(settings.file .. ".old")
        end
        writing = true
        for _, path in ipairs(targets) do
            assert(chat_manager:restoreChats(path, all_chats[path].chats, merge_mode))
        end
    end)

    local recovery = files.finish(snapshot, ok or not writing)
    if not ok and writing then
        for _, reset in ipairs(reset_open_settings) do reset() end
        settings:saveSetting("koassistant_chat_index", saved_index)
    end
    return ok, restore_err, missing, recovery
end
