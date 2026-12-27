-- One session owns the set of available plugins. Saved choices can change
-- between building a menu, tapping an item and confirming a restart.
return function(Library, ports)
    local installed = { standard = true }
    local service = { sameView = Library.sameView }

    function service.restoreBrowser()
        local change = Library.restoreBrowser(ports.stockPreference())
        if change then ports.restoreBrowser(change) end
    end

    local function scan(loader)
        local entries = ports.discover(loader)
        local digests = {}
        for i = #entries, 1, -1 do
            if entries[i].name == "projecttitle.koplugin" then
                digests[i] = ports.digest(entries[i].path)
            end
        end
        local result = Library.scan(entries, digests)
        installed.simpleui = result.simpleui
        for _, index in ipairs(result.remove) do table.remove(entries, index) end
        return entries, result.manual
    end

    function service.discover(loader)
        local entries, manual = scan(loader)
        if not manual then return entries end
        local migrated = ports.manualMigrated()
        local migration = Library.manualMigration(migrated, not migrated and ports.browserDisabled())
        if migration then
            -- The previous release asked users to disable CoverBrowser manually.
            if migration.enable_browser then
                ports.enableBrowser()
                entries = scan(loader)
            end
            ports.finishMigration()
        end
        return entries
    end

    function service.available(key)
        return installed[key]
    end

    function service.selected()
        return Library.selected(installed.simpleui, ports.preference())
    end

    function service.status(active, key)
        return Library.status(active, service.selected(), key)
    end

    function service.choose(active, key, update)
        if not installed[key] then return end
        local change = Library.choose(service.selected(), key)
        if change then
            ports.saveChoice(change)
            ports.invalidatePlugins()
            update()
        end
        -- Re-selecting a pending mode offers restart again without a second write.
        return active ~= key
    end

    return service
end
