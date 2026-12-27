local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Validation = {}

-- Validate backup file (optimized to extract only manifest.json)
function Validation:validateBackup(backup_path)
    -- Check if file exists
    if not lfs.attributes(backup_path, "mode") then
        return { valid = false, errors = { "Backup file does not exist" } }
    end

    -- Create temp directory for extraction (with random suffix to avoid collisions)
    local random_suffix = tostring(os.time()) .. "_" .. tostring(math.random(100000, 999999))
    local temp_dir = self.BACKUP_DIR .. "/.temp_validate_" .. random_suffix

    -- OPTIMIZATION: Extract only manifest.json, not entire archive
    local success, err_msg = self:_extractArchive(backup_path, temp_dir, "manifest.json")

    if not success then
        return { valid = false, errors = { err_msg } }
    end

    -- Read and parse manifest
    local manifest_file = io.open(temp_dir .. "/manifest.json", "r")
    if not manifest_file then
        -- Clean up and return error
        local safe_temp, _ = self:_sanitizePath(temp_dir)
        if safe_temp then
            os.execute(string.format('rm -rf "%s"', safe_temp))
        end
        return { valid = false, errors = { "Manifest file not found in backup" } }
    end

    local manifest_text = manifest_file:read("*a")
    manifest_file:close()

    local manifest, parse_err = self:_parseManifest(manifest_text)
    if not manifest then
        -- Clean up and return error
        local safe_temp, _ = self:_sanitizePath(temp_dir)
        if safe_temp then
            os.execute(string.format('rm -rf "%s"', safe_temp))
        end
        return { valid = false, errors = { parse_err } }
    end

    -- Clean up temp directory
    local safe_temp, _ = self:_sanitizePath(temp_dir)
    if safe_temp then
        os.execute(string.format('rm -rf "%s"', safe_temp))
    end

    -- Check version compatibility
    local warnings = {}
    if manifest.plugin_version then
        -- Get current plugin version
        local current_version = "unknown"
        local pcall_ok, meta = pcall(dofile, self.PLUGIN_DIR .. "/_meta.lua")
        if pcall_ok and meta and meta.version then
            current_version = meta.version
        end

        -- Simple version comparison (would need more sophisticated logic for production)
        -- For now, just warn if versions differ
        if manifest.plugin_version ~= current_version then
            table.insert(warnings, "Backup was created with a different plugin version (" .. manifest.plugin_version .. ")")
        end
    end

    return {
        valid = true,
        manifest = manifest,
        warnings = warnings,
        errors = {},
    }
end

-- Validate action overrides against current actions
function Validation:_validateActionOverrides(overrides)
    if not overrides or type(overrides) ~= "table" then
        return {}, {}
    end

    local valid_overrides = {}
    local warnings = {}

    -- Load actions module to check if actions exist
    local success, Actions = pcall(require, "prompts.actions")
    if not success then
        logger.warn("BackupManager: Could not load actions module for validation")
        -- If we can't load actions, keep all overrides
        return overrides, {}
    end

    for action_id, override_config in pairs(overrides) do
        -- Action IDs in overrides can have context prefixes like "highlight:action_name"
        -- Strip the context prefix to check if the base action exists
        local base_action_id = action_id:match("^[^:]+:(.+)$") or action_id

        -- Search for the action in nested context tables
        local base_action = nil

        -- Define context tables to search (actions are nested under these)
        local context_tables = {
            Actions.highlight,
            Actions.book,
            Actions.multi_book,
            Actions.general,
            Actions.special,
        }

        -- First try: check by table key in each context
        for _idx, context_table in ipairs(context_tables) do
            if type(context_table) == "table" and context_table[base_action_id] then
                base_action = context_table[base_action_id]
                break
            end
        end

        -- Second try: check by ID field in each context
        if not base_action then
            for _idx, context_table in ipairs(context_tables) do
                if type(context_table) == "table" then
                    for _key, action in pairs(context_table) do
                        if type(action) == "table" and action.id == base_action_id then
                            base_action = action
                            break
                        end
                    end
                    if base_action then
                        break
                    end
                end
            end
        end

        if base_action then
            -- Action exists, keep the override
            valid_overrides[action_id] = override_config
        else
            -- Action no longer exists, skip and warn
            table.insert(warnings, string.format("Skipped override for missing action: %s", action_id))
            logger.warn("BackupManager: Skipped override for missing action:", action_id)
        end
    end

    return valid_overrides, warnings
end

-- Validate custom actions
function Validation:_validateCustomActions(custom_actions)
    if not custom_actions or type(custom_actions) ~= "table" then
        return {}, {}
    end

    local valid_actions = {}
    local warnings = {}

    for action_id, action_config in pairs(custom_actions) do
        -- Basic validation: check required fields
        -- Custom actions can have either:
        -- - text + prompt (standard custom actions)
        -- - text + template (legacy format, if any exist)
        if type(action_config) == "table" and action_config.text and (action_config.prompt or action_config.template) then
            valid_actions[action_id] = action_config
        else
            table.insert(warnings, string.format("Skipped invalid custom action: %s", action_id))
            logger.warn("BackupManager: Skipped invalid custom action:", action_id)
        end
    end

    return valid_actions, warnings
end

return Validation
