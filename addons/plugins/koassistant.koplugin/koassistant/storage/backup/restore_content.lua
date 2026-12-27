local lfs = require("libs/libkoreader-lfs")

local function restoreDirectory(manager, temp_dir, name, merge)
    local source = temp_dir .. "/" .. name
    if lfs.attributes(source, "mode") ~= "directory" then return end
    local dest = manager.PLUGIN_DIR .. "/" .. name
    if not merge and lfs.attributes(dest, "mode") == "directory" then
        local safe_path = manager:_sanitizePath(dest)
        if safe_path then
            os.execute(string.format('rm -rf "%s"', safe_path))
        end
    end
    assert(manager:_copyDirectory(source, dest))
end

return function(self, temp_dir, options, manifest, restore_api_keys)
    -- Restore config files
    if options.restore_configs ~= false and manifest.contents.config_files then
        -- Restore apikeys.lua if included and requested
        if restore_api_keys then
            local backup_apikeys = temp_dir .. "/configs/apikeys.lua"
            if lfs.attributes(backup_apikeys, "mode") == "file" then
                local dest_apikeys = self.PLUGIN_DIR .. "/apikeys.lua"
                assert(self:_copyFile(backup_apikeys, dest_apikeys))
            end
        end

        -- Restore configuration.lua if exists
        local backup_config = temp_dir .. "/configs/configuration.lua"
        if lfs.attributes(backup_config, "mode") == "file" then
            local dest_config = self.PLUGIN_DIR .. "/configuration.lua"
            assert(self:_copyFile(backup_config, dest_config))
        end

        -- Restore custom_actions.lua if exists
        local backup_actions = temp_dir .. "/configs/custom_actions.lua"
        if lfs.attributes(backup_actions, "mode") == "file" then
            local dest_actions = self.PLUGIN_DIR .. "/custom_actions.lua"
            assert(self:_copyFile(backup_actions, dest_actions))
        end
    end

    if options.restore_content ~= false and (manifest.contents.domains or manifest.contents.behaviors) then
        restoreDirectory(self, temp_dir, "domains", options.merge_mode)
        restoreDirectory(self, temp_dir, "behaviors", options.merge_mode)
    end
end
