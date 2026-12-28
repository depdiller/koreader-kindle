local util = require("util")
local copy, index = util.tableDeepCopy, util.arrayContains
local base = require("datastorage"):getDataDir() .. "/patches/kindlehf/"
-- Use the persisted layout semantics, including unordered icon choices.
local equal = dofile(base .. "layouts/model.lua").equal
local Draft = {}
Draft.__index = Draft

-- The legacy clearTap field stays in storage, outside editing, Reset and Undo.
local fields = { "showPin", "channels", "switchStyle" }
local groups = { "a", "b", "m" }

local function locate(layout, id)
    for _, group in ipairs(groups) do
        local position = index(layout[group], id)
        if position then return group, position end
    end
end

local function snapshot(owner, config)
    local result = { layout = copy(config.layouts[owner]) }
    if owner == "dict" or owner == "trans" then
        for _, name in ipairs(fields) do result[name] = config[name] end
    end
    return result
end

function Draft.new(owner, api, previous)
    local initial = snapshot(owner, api.get())
    local self = setmetatable({
        owner = owner, api = api, previous = previous, original = initial,
        current = copy(initial), defaults = snapshot(owner, api.defaults()),
        items = api.catalog(owner), commands = {}, history = {},
        selection = owner == "book" or owner == "article",
        pinned = owner == "dict" or owner == "trans",
    }, Draft)
    for _, item in ipairs(self.items) do self.commands[item.id] = item end
    return self
end

function Draft:dirty()
    return not equal(self.original, self.current)
end

function Draft:canReset()
    return not equal(self.defaults, self.current)
end

function Draft:previousApply()
    local prior = self.previous[self.owner]
    if prior and not equal(prior, self.original) then return prior end
end

function Draft:change(edit)
    local candidate = copy(self.current)
    edit(candidate, candidate.layout)
    if equal(candidate, self.current) then return end
    table.insert(self.history, self.current)
    if #self.history > 24 then table.remove(self.history, 1) end
    self.current = candidate
end

function Draft:restore(source)
    self:change(function(candidate)
        for k, v in pairs(source) do candidate[k] = copy(v) end
    end)
end

function Draft:undo()
    self.current = table.remove(self.history) or self.current
end

function Draft:apply()
    if not self:dirty() then return true end
    if self.api ~= package.loaded.kindle_button_layouts then
        return nil, "Settings changed. Reopen this layout."
    end
    local config = self.api.get()
    if not equal(snapshot(self.owner, config), self.original) then
        return nil, "Settings changed. Reopen this layout."
    end
    config.layouts[self.owner] = copy(self.current.layout)
    if self.pinned then
        for _, key in ipairs(fields) do config[key] = self.current[key] end
    end
    local ok, reason = self.api.apply(config)
    if not ok then return nil, reason end
    self.previous[self.owner] = copy(self.original)
    -- Undo apply in the other window must retain later changes to shared fields.
    local other = self.owner == "dict" and "trans" or "dict"
    if self.pinned and self.previous[other] then
        for _, key in ipairs(fields) do
            if self.current[key] ~= self.original[key] then
                self.previous[other][key] = self.current[key]
            end
        end
    end
    return true
end

function Draft:location(id)
    return locate(self.current.layout, id)
end

function Draft:canMove(id, target)
    local item = self.commands[id]
    local group = self:location(id)
    if not item or target == group then return false end
    if not target then return not locate(self.defaults.layout, id) end
    if target == "b" and (self.owner == "clip" or self.owner == "trans") then return false end
    if target == "a" then return not self.selection or not not item.icon end
    if id == "lookup" or id == "translation" then return false end
    local layout = self.current.layout
    if self.owner == "dict" and target == "b" and group ~= "b" then
        return #layout.a + #layout.m > (group and 1 or 0)
    end
    return target == "b" or target == "m"
end

function Draft:move(id, target)
    if not self:canMove(id, target) then return end
    local group, position = self:location(id)
    self:change(function(_, layout)
        if group then table.remove(layout[group], position) end
        if target then
            table.insert(layout[target], id)
            if not group and self.owner == "dict" and self.commands[id].icon then
                table.insert(layout.icons, id)
            end
        else
            local icon = index(layout.icons, id)
            if icon then table.remove(layout.icons, icon) end
            if id == "word" then layout.definition = false end
            if #layout.a == 0 and #layout.m == 0 then layout.a, layout.b = layout.b, {} end
        end
    end)
end

function Draft:step(id, delta)
    local group, position = self:location(id)
    if not group or not self.current.layout[group][position + delta] then return end
    self:change(function(_, layout)
        table.remove(layout[group], position)
        table.insert(layout[group], position + delta, id)
    end)
end

function Draft:toggleIcon(id)
    if self.selection or not self.commands[id].icon then return end
    self:change(function(_, layout)
        local at = index(layout.icons, id)
        if at then
            table.remove(layout.icons, at)
        else
            table.insert(layout.icons, id)
        end
    end)
end

function Draft:label(id, layout)
    if id == "word" then return layout.definition and "Copy definition" or "Copy word" end
    return self.commands[id].text
end

function Draft:icon(id, layout, group)
    if group == "m" then return end
    if self.selection then
        if group == "a" then return self.commands[id].icon end
    elseif index(layout.icons, id) then
        return self.commands[id].icon
    end
end

return Draft
