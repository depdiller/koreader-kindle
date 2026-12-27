local UIManager = require("ui/uimanager")
local SQ3 = require("lua-ljsqlite3/init")
local DataStorage = require("datastorage")

local session = ...
local dismiss = session.gestures.dismiss
local shot = session.gestures.shot
local top = session.gestures.top
local notes = session.notes
local output = session.output

-- Reopen SQLite after the failure. A cached viewer alone cannot prove rollback.
local function rejectWrite(dialog, operation, button)
    local path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
    local function snapshot()
        local conn = SQ3.open(path, "ro")
        local rows = {}
        for _, name in ipairs({ "vocabulary", "title" }) do
            local statement = conn:prepare("SELECT * FROM " .. name .. " ORDER BY id")
            local count = conn:rowexec("SELECT count(*) FROM pragma_table_info('" .. name .. "')")
            while true do
                local row = statement:step()
                if not row then break end
                for i = 1, tonumber(count) do
                    local value = tostring(row[i])
                    rows[#rows + 1] = type(row[i]) .. #value .. ":" .. value
                end
            end
            statement:close()
        end
        conn:close()
        return table.concat(rows)
    end
    local before, owner, id = snapshot(), dialog._kindle_dialog_owner, dialog.item.id
    local db = SQ3.open(path)
    db:execsql("CREATE TRIGGER reject_definition BEFORE " .. operation ..
        " ON vocabulary BEGIN SELECT RAISE(ABORT, 'reject_definition'); END")
    db:close()
    local ok, err = pcall(button.callback)
    db = SQ3.open(path)
    db:exec("DROP TRIGGER reject_definition")
    db:close()
    assert(ok, err)
    dismiss("Unable to save the definition.")
    assert(top() == dialog and dialog.item.id == id and dialog._kindle_dialog_owner == owner
        and UIManager:isWidgetShown(owner), "Failed save lost its comparison or parent")
    assert(snapshot() == before, "Failed save changed a card or book group")
    shot(output, "rollback-" .. operation)
end

local function acceptNewCard()
    local card = top()
    assert(card.comparison, "The existing word should open the save choice")
    card.button_table:getButtonById("add_new_card").callback()
end

local function openNewDefinition(comparison)
    comparison:onShowMenu()
    local menu = top()
    assert(menu ~= comparison)
    assert(menu:getButtonById("open_new_definition")).callback()
    assert(top() ~= comparison)
    return top()
end

local function onlyCard(word)
    local cards = assert(notes.getCards(word))
    assert(#cards == 1, "Expected one card for " .. word)
    return cards[1]
end

return {
    rejectWrite = rejectWrite,
    acceptNewCard = acceptNewCard,
    openNewDefinition = openNewDefinition,
    onlyCard = onlyCard,
}
