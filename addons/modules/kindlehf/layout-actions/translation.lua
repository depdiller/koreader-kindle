local Device = require("device")
local _ = require("gettext")
local Windows = require("kindle_dialog_ownership")
local base = require("datastorage"):getDataDir() .. "/patches/kindlehf/lookup/"
local Source = dofile(base .. "source.lua")
local Actions = dofile(base .. "reader-actions.lua")
local Commands = dofile(base .. "translation-commands.lua")

local function reader(context)
    return Source.liveReader(context, context.reader and Actions.reader())
end

local function guard(self, actions)
    if self.context.live_range then return actions end -- TranslationView:guardCallbacks owns these.
    local context, token, text = self.context, self._selection_token, self.selected_translation
    local dock = self._layout_dock
    for _, action in ipairs(actions) do
        local run = action.callback
        action.callback = function()
            if self._layout_dock ~= dock or self.context ~= context or not Windows.isActive(self) then return end
            if token ~= self._selection_token or text ~= self.selected_translation then return end
            if context.reader and not reader(context) then return end
            return run()
        end
    end
    return actions
end

return function(api)
    function api.translationRows(self, actions, width, copy)
        self._layout_dock = {}
        if self.selected_translation then
            local context = self.context
            if not Source.vocabularySelection(context, reader(context)) then
                for i = #actions, 1, -1 do
                    if actions[i].id == "save_definition" then table.remove(actions, i) end
                end
            end
            return api.rows("clip", { actions }, self, width)
        end
        -- Build the same descriptors used by the title menu. Do not invoke
        -- onShowMenu while measuring a dock or open a temporary window.
        local context = self.context
        local index, selection = Source.noteTarget(context, reader(context))
        local menu = Commands.menu(context, {
            note = (index or selection) and function(text) self:addBookNote(text) end,
            copy = Device:hasClipboard() and copy,
            full_text = function() return self.text end,
        }, _)
        local fallback
        if actions[1] and not actions[1].id then fallback = table.remove(actions) end
        for _, item in ipairs(menu) do
            if item.callback then actions[#actions + 1] = item end
        end
        local rows = api.rows("trans", { guard(self, actions) }, self)
        if #rows == 0 and fallback then return { { fallback } } end
        return rows
    end

    function api.translationMenu(self, actions)
        local pool, start, finish = {}, {}, {}
        for _, action in ipairs(actions) do
            if action.id == "view_card" then
                start[#start + 1] = action
            elseif action.layout_id or action.id == "book_note" then
                pool[#pool + 1] = action
            else
                finish[#finish + 1] = action
            end
        end
        local _, extra = api.rows("trans", { pool }, self)
        for _, item in ipairs(extra) do start[#start + 1] = item end
        for _, item in ipairs(finish) do start[#start + 1] = item end
        return guard(self, start)
    end
end
