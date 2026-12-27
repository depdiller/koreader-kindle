local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local fixture = ...
local output = fixture.output
local screen = fixture.screen
local shot = fixture.shot

local function wordPosition(reader)
    for y = 8, math.min(300, screen:getHeight() / 3), 8 do
        for x = 8, math.min(300, screen:getWidth() / 2), 8 do
            local pos = Geom:new{ x = x, y = y }
            local page = reader.view:screenToPageTransform(pos)
            local word = page and reader.document:getWordFromPosition(page, true)
            if word and word.word == "Reader" then return pos end
        end
    end
    error("Could not find the fixture word")
end

local function stock(reader)
    shot("reading")
    reader.menu:onShowMenu(1)
    shot("reading-top-navigation")
    local menu = reader.menu.menu_container[1]
    for tab = 2, #menu.tab_item_table do
        if not menu.tab_item_table[tab].callback then
            menu:switchMenuTab(tab)
            shot("reading-top-tab-" .. tab)
        end
    end
    reader.menu:onCloseReaderMenu()
    reader.config:onShowConfigMenu()
    local config = assert(reader.config.config_dialog)
    shot("reading-bottom")
    for tab = 2, #config.config_options do
        config:onShowConfigPanel(tab)
        shot("reading-bottom-tab-" .. tab)
    end
    reader.config:onCloseConfigMenu()
    reader:handleEvent(Event:new("ShowSkimtoDialog"))
    local skim = UIManager:getTopmostVisibleWidget()
    assert(skim ~= reader)
    shot("reading-skim")
    UIManager:close(skim)
    reader.bookmark:onToggleBookmark()
    reader.bookmark:onShowBookmark()
    local bookmarks = UIManager:getTopmostVisibleWidget()
    assert(bookmarks ~= reader)
    shot("bookmarks")
    UIManager:close(bookmarks)
    local highlight = reader.highlight
    highlight:onHold(nil, { pos = wordPosition(reader) })
    highlight:onHoldRelease()
    assert(highlight.highlight_dialog)
    shot("highlight")
    local layout = assert(io.open(output .. "/geometry.tsv", "w"))
    layout:write("surface\trow\tcolumn\tx\ty\tw\th\n")
    for row, buttons in ipairs(highlight.highlight_dialog.buttontable.buttons_layout) do
        for column, button in ipairs(buttons) do
            local d = button.dimen
            layout:write(string.format("selection\t%d\t%d\t%d\t%d\t%d\t%d\n", row, column, d.x, d.y, d.w, d.h))
        end
    end
    layout:close()
    highlight:onClose()
    reader.dictionary:showDict("Choice", {{
        dict = "Fixture dictionary",
        word = "Choice",
        definition = "The act of choosing between two or more possibilities.",
    }}, {})
    assert(UIManager:getTopmostVisibleWidget() == reader.dictionary.dict_window)
    shot("dictionary")
end

return wordPosition, stock
