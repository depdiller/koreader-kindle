local Choices = require("koassistant.actions.choices")
local Preferences = require("koassistant.actions.preferences")

local function actionsFor(service, spec)
    local function defaults()
        return Choices.defaults(service.Actions, spec.context, spec.flag)
    end
    local saved = service.settings:readSetting(spec.settings_key)
    if not saved then return defaults() end
    local dismissed = service.settings:readSetting(spec.dismissed_key) or {}
    local function resolve(id) return service:getAction(spec.context, id) end
    local ids = Choices.restore(saved, dismissed, resolve, defaults, spec.flag)
    service.settings:saveSetting(spec.settings_key, ids)
    return ids
end

local function highlightObjects(self, action_ids, has_open_book, document_path)
    local result = {}
    local metadata = { has_open_book = has_open_book }
    for _, id in ipairs(action_ids) do
        local action = self:getAction("highlight", id)
        if action and action.enabled and self.Actions.checkRequirements(action, metadata) then
            local include = true
            if action.requires_xray_cache and document_path then
                local ActionCache = require("koassistant_action_cache")
                if not ActionCache.hasAnyXray(document_path) then
                    include = false
                end
            end
            if include then
                table.insert(result, action)
            end
        end
    end
    return result
end

-- Bind only menu metadata. The service and settings always come from
-- the current caller, including when a plugin has been recreated.
local function bind(spec)
    local menu = {}
    function menu.list(self)
        return actionsFor(self, spec)
    end

    function menu.contains(self, id)
        local actions = self[spec.list](self)
        for _, entry in ipairs(actions) do
            if entry == id then return true end
        end
        return false
    end

    function menu.add(self, id)
        local actions = self[spec.list](self)
        if not self[spec.contains](self, id) then
            Preferences.append(self.settings, spec, actions, id)
        end
    end

    function menu.remove(self, id)
        local actions = self[spec.list](self)
        Preferences.remove(self.settings, spec, actions, id)
    end

    function menu.move(self, id, direction)
        local actions = self[spec.list](self)
        Preferences.move(self.settings, spec, actions, id, direction)
    end

    function menu.toggle(self, id)
        if self[spec.contains](self, id) then
            self[spec.remove](self, id)
            return false
        end
        self[spec.add](self, id)
        return true
    end

    function menu.rows(self)
        local actions = self:getAllActions(spec.context, true)
        local ids = self[spec.list](self)
        return Choices.rows(actions, ids, spec.member, spec.position, spec.fold_case)
    end
    return menu
end

local Highlight = bind{
    context = "highlight", flag = "in_highlight_menu",
    settings_key = "highlight_menu_actions", dismissed_key = "_dismissed_highlight_menu_actions",
    member = "in_menu", position = "menu_position",
    list = "getHighlightMenuActions", contains = "isInHighlightMenu",
    add = "addToHighlightMenu", remove = "removeFromHighlightMenu",
}

function Highlight.objects(self, has_open_book, document_path)
    return highlightObjects(self, self:getHighlightMenuActions(), has_open_book, document_path)
end

local Dictionary = bind{
    context = "highlight", flag = "in_dictionary_popup",
    settings_key = "dictionary_popup_actions", dismissed_key = "_dismissed_dictionary_popup_actions",
    member = "in_popup", position = "popup_position",
    list = "getDictionaryPopupActions", contains = "isInDictionaryPopup",
    add = "addToDictionaryPopup", remove = "removeFromDictionaryPopup",
}

function Dictionary.objects(self, has_open_book, document_path)
    return highlightObjects(self, self:getDictionaryPopupActions(), has_open_book, document_path)
end

local General = bind{
    context = "general", flag = "in_general_menu",
    settings_key = "general_menu_actions", dismissed_key = "_dismissed_general_menu_actions",
    member = "in_menu", position = "menu_position", fold_case = true,
    list = "getGeneralMenuActions", contains = "isInGeneralMenu",
    add = "addToGeneralMenu", remove = "removeFromGeneralMenu",
}

function General.objects(self)
    local action_ids = self:getGeneralMenuActions()
    local result = {}
    for _, id in ipairs(action_ids) do
        local action = self:getAction("general", id)
        if action and action.enabled then
            table.insert(result, action)
        end
    end
    return result
end

local Quick = bind{
    context = "book", flag = "in_quick_actions",
    settings_key = "quick_actions_list", dismissed_key = "_dismissed_quick_actions",
    member = "in_quick_actions", position = "quick_actions_position",
    list = "getQuickActions", contains = "isInQuickActions",
    add = "addToQuickActions", remove = "removeFromQuickActions",
}

return { highlight = Highlight, dictionary = Dictionary, general = General, quick = Quick }
