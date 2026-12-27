local controls = ...
local ui = controls.ui
local behaviors = controls.behaviors
local domains = controls.domains
local top = controls.top
local bounds = controls.bounds
local press = controls.press
local button = controls.button
local tap = controls.tap
local dismiss = controls.dismiss
local row = controls.row
local saved = controls.saved

return function(plugin, probe)
    local f = plugin.settings:readSetting("features")
    f.custom_behaviors = {{ id="custom_1", name="Brief notes", text="Use short sentences." }}
    f.custom_domains = {{ id="custom_1", name="Harbour", context="Use nautical terms." }}
    plugin.settings:saveSetting("features", f)
    plugin.settings:flush()
    local function details(kind, name)
        local menu = top("Manage " .. kind .. "s")
        press(row(menu, function(i) return i.text:find(name, 1, true) end), "hold")
        local info = top(kind .. " Details")
        assert(info.text:find(name, 1, true))
        return info
    end
    local function delete(name)
        tap("Delete")
        top("Delete '" .. name .. "'?")
        tap("OK")
        coroutine.yield()
    end
    plugin:onKOAssistantManageBehaviors()
    local info = details("Behavior", "Brief notes")
    probe(behaviors, "behavior-details", info.text:gsub("\n", " "))
    tap("Edit")
    local name = top("Edit Behavior - Name")
    assert(name:getInputText() == "Brief notes")
    name:setInputText("Plain notes")
    tap("Next")
    local body = top("Edit Behavior - Content")
    assert(body:getInputText() == "Use short sentences.")
    body:setInputText("Prefer concrete examples.")
    probe(behaviors, "behavior-rewrite", bounds(body._input_widget))
    tap("Save")
    dismiss("Updated: Plain notes")
    coroutine.yield()
    local changed = saved(plugin).features.custom_behaviors[1]
    assert(changed.id == "custom_1" and changed.name == "Plain notes" and changed.text == "Prefer concrete examples.")
    assert(details("Behavior", changed.name).text:find(changed.text, 1, true))
    delete(changed.name)
    local count = #saved(plugin).features.custom_behaviors
    assert(count == 0)
    probe(behaviors, "behavior-deleted", tostring(count))
    ui:close(top("Manage Behaviors"))

    plugin:onKOAssistantManageDomains()
    press(row(top("Manage Domains"), function(i) return i.text == "+ Create New Domain" end))
    tap("Use Template...")
    tap("Harbour")
    local form = top("New Domain - Name")
    assert(form:getInputText() == "Harbour (custom)")
    form:setInputText("Channel")
    tap("Next")
    local context = top("New Domain - Context")
    assert(context:getInputText() == "Use nautical terms.")
    probe(domains, "domain-template", context:getInputText())
    context:setInputText("Use navigation terms.")
    tap("Save")
    dismiss("Created: Channel")
    coroutine.yield()
    ui:close(top("Manage Domains"))
    local list = saved(plugin).features.custom_domains
    assert(#list == 2 and list[2].context == "Use navigation terms." and list[1].context == "Use nautical terms.")
    for _, domain in ipairs(list) do
        plugin:onKOAssistantChangeDomain()
        tap(domain.name)
        assert(saved(plugin).features.selected_domain == domain.id)
        plugin:onKOAssistantChangeDomain()
        local selected = button("✓ " .. domain.name)
        probe(domains, "selected-" .. domain.name:lower(), selected.text)
        tap("Close")
    end
    plugin:onKOAssistantManageDomains()
    details("Domain", "Channel")
    delete("Channel")
    local remaining = saved(plugin).features
    assert(not remaining.selected_domain and #remaining.custom_domains == 1 and remaining.custom_domains[1].id == list[1].id)
    probe(domains, "domain-deleted", remaining.custom_domains[1].name)
    ui:close(top("Manage Domains"))
end
