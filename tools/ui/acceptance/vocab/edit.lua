local UIManager = require("ui/uimanager")

local controls, cards, layout = ...
local exec = controls.exec
local find = controls.find
local input = controls.input
local notice = controls.notice
local reject = controls.reject
local tap = controls.tap
local top = controls.top
local buttons = layout.buttons
local geometry = layout.geometry

return function(probe, parent, label)
    local card = top()
    assert(card.title == "Reader" and card.item.note ~= "")
    UIManager:forceRePaint()
    probe(cards, label .. "-details", geometry(card.frame))
    tap(card.titlebar.left_button)
    local menu = top()
    local font = assert(menu:getButtonById("font_size"))
    probe(cards, label .. "-format", geometry(font))
    tap(font)
    local size = top()
    assert(getmetatable(size) == require("ui/widget/spinwidget"))
    probe(cards, label .. "-size", tostring(size.value))
    UIManager:close(size)
    tap(find(card, "Edit definition"))
    local editor = input("Definition")
    local save = editor.button_table:getButtonById("save_definition")
    local cancel = editor.button_table:getButtonById("close")
    assert(editor:isKeyboardVisible() and editor:getInputText() == card.item.note)
    probe(cards, label .. "-keyboard", buttons(cancel, save))
    editor:setInputText("")
    tap(save)
    assert(UIManager:isWidgetShown(editor) and editor:getInputText() == "")
    probe(cards, label .. "-empty", buttons(cancel, save))
    editor:setInputText("Draft\nsecond line")
    reject("BEFORE UPDATE ON vocabulary")
    tap(save)
    exec("DROP TRIGGER reject")
    assert(editor:getInputText() == "Draft\nsecond line")
    notice(probe, cards, label .. "-error", "Unable to save the definition.")
    editor:onCloseKeyboard()
    assert(not editor:isKeyboardVisible())
    probe(cards, label .. "-draft", buttons(cancel, save))
    tap(cancel)
    assert(top() == card and not UIManager:isWidgetShown(editor))
    tap(find(card, "Edit definition"))
    editor = input("Definition")
    editor:setInputText(string.rep("An edited definition with a second line.\n", 25))
    save = editor.button_table:getButtonById("save_definition")
    cancel = editor.button_table:getButtonById("close")
    probe(cards, label .. "-multiline", buttons(cancel, save))
    local updated = editor:getInputText()
    tap(save)
    notice(probe, cards, label .. "-saved", "Definition saved to Vocabulary.")
    local previous = card.item
    card = top()
    assert(card.item.id == previous.id and card.item.note == updated
        and card.item.source == previous.source and card.item.due_time == previous.due_time)
    probe(cards, label .. "-reopened", geometry(card.frame))
    exec("UPDATE vocabulary SET note='Original definition'")
    card:onShowMenu()
    tap(find(top(), "Delete"))
    local confirm = top()
    assert(confirm.text == "Delete this Vocabulary card?")
    probe(cards, label .. "-confirm", confirm.text)
    UIManager:close(confirm)
    card:onClose()
    assert(top() == parent)
end
