local controls = ...
local settings = controls.settings
local top = controls.top
local bounds = controls.bounds
local button = controls.button
local tap = controls.tap
local dismiss = controls.dismiss
local saved = controls.saved
local replace = controls.replace

return function(plugin, probe)
    local manager = require("koassistant_backup_manager"):new()
    local function mark(value)
        local f = plugin.settings:readSetting("features")
        f.backup_probe = value
        plugin.settings:saveSetting("features", f)
        plugin.settings:flush()
    end
    mark("archive")
    local date = os.date
    replace(os, "date", function(fmt, t) return date(fmt, t or 1704103200) end, function()
        replace(os, "time", function() return 1704103200 end, function()
            plugin:_performBackup(manager, { include_settings=true })
        end)
    end)
    dismiss("Backup created successfully!")
    local archive = assert(manager:listBackups()[1])
    assert(archive.manifest.contents.settings and not archive.manifest.contents.api_keys)
    mark("working")
    local function restore()
        plugin:_performRestore(manager, archive, { restore_settings=true, merge_mode=false })
        top("Restore from backup?")
    end
    restore()
    probe(settings, "restore-confirm", bounds(button("Restore")))
    tap("Cancel")
    assert(saved(plugin).features.backup_probe == "working")
    restore()
    local storage = require("koassistant_file_storage")
    local write = storage.writeTable
    local failed = false
    replace(storage, "writeTable", function(path, data, ...)
        local ok, err = write(path, data, ...)
        if path == plugin.settings_file and ok and not failed then
            failed = saved(plugin).features.backup_probe == "archive"
            error("fixture interrupted after settings write", 0)
        end
        return ok, err
    end, function() tap("Restore") end)
    top("Restore failed:\n\nRestore failed and was rolled back")
    assert(failed and saved(plugin).features.backup_probe == "working")
    assert(not require("libs/libkoreader-lfs").attributes(manager.LOCK_FILE))
    probe(settings, "restore-rollback", saved(plugin).features.backup_probe)
    dismiss("Restore failed:")
    restore()
    tap("Restore")
    top("Restore completed successfully!")
    assert(saved(plugin).features.backup_probe == "archive")
    probe(settings, "restore-complete", saved(plugin).features.backup_probe)
    tap("OK")
end
