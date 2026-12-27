local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local function bookFolder(book_path)
    if book_path and book_path ~= "" and book_path ~= "__GENERAL_CHATS__" and book_path ~= "__MULTI_BOOK_CHATS__" then
        local dir = book_path:match("(.*/)")
        if not dir then
            dir = book_path:match("(.*\\)")  -- Windows path
        end
        return dir
    end
    return nil
end

local function ensureDir(path)
    local attr = lfs.attributes(path)
    if not attr then
        local ok, err = lfs.mkdir(path)
        if not ok then
            return false, err
        end
    elseif attr.mode ~= "directory" then
        return false, "Path exists but is not a directory"
    end
    return true
end

--- Get the export directory based on settings
-- @param settings table Features settings table
-- @param book_path string|nil Path to the current book (for "book_folder" option)
-- @param chat_type string|nil "book" | "general" | "multi_book" (default: "book")
-- @return string|nil Directory path, or nil if "ask" mode
-- @return string|nil Error message if path is invalid
-- @return boolean skip_book_title Whether to omit book title from filename (true when saving alongside book)
return function(settings, book_path, chat_type)
    settings = settings or {}
    chat_type = chat_type or "book"
    local dir_option = settings.export_save_directory or "exports_folder"

    -- Migrate old settings on the fly
    if dir_option == "book_folder" or dir_option == "book_folder_custom" then
        -- Treat old book_folder options as exports_folder + book checkbox
        dir_option = "exports_folder"
        -- Note: We check export_book_to_book_folder below, which should be true for migrated users
    end

    if dir_option == "ask" then
        -- Caller should show PathChooser
        return nil, nil, false
    end

    local target_dir
    local skip_book_title = false
    local custom_path = settings.export_custom_path

    -- Check if book chats should go alongside books
    if chat_type == "book" and settings.export_book_to_book_folder then
        local book_folder = bookFolder(book_path)
        if book_folder then
            target_dir = book_folder .. "chats"
            skip_book_title = true  -- Book title implied by location
            -- Ensure directory exists
            local attr = lfs.attributes(target_dir)
            if not attr then
                local ok, err = lfs.mkdir(target_dir)
                if not ok then
                    logger.warn("Export: Failed to create book chats directory:", target_dir, err)
                    -- Fall through to central location
                else
                    return target_dir, nil, skip_book_title
                end
            else
                return target_dir, nil, skip_book_title
            end
        end
        -- Fall through to central location if book path unavailable or mkdir failed
    end

    -- Determine base directory
    local base_dir
    if dir_option == "exports_folder" then
        base_dir = DataStorage:getDataDir() .. "/koassistant_exports"
    elseif dir_option == "custom" then
        base_dir = custom_path
        if not base_dir or base_dir == "" then
            return nil, "Custom path not set", false
        end
    else
        -- Default fallback
        base_dir = DataStorage:getDataDir() .. "/koassistant_exports"
    end

    -- Add subfolder based on chat type
    local subfolder_map = {
        book = "book_chats",
        general = "general_chats",
        multi_book = "multi_book_chats",
    }
    target_dir = base_dir .. "/" .. (subfolder_map[chat_type] or "book_chats")

    local ok, err = ensureDir(base_dir)
    if not ok then
        logger.warn("Export: Failed to create base directory:", base_dir, err)
        return nil, "Failed to create directory: " .. (err or "unknown error"), false
    end

    ok, err = ensureDir(target_dir)
    if not ok then
        logger.warn("Export: Failed to create subfolder:", target_dir, err)
        return nil, "Failed to create directory: " .. (err or "unknown error"), false
    end

    return target_dir, nil, false
end
