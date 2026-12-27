local Blitbuffer = require("ffi/blitbuffer")
local Menu = require("ui/widget/menu")

local SectionMenu = Menu:extend{
    line_color = Blitbuffer.COLOR_LIGHT_GRAY,
    section_line_color = Blitbuffer.COLOR_DARK_GRAY,
}

function SectionMenu:updateItems(...)
    Menu.updateItems(self, ...)
    for i = 1, #self.item_group - 1 do
        local row = self.item_group[i]
        if row.entry.separator then
            row.line_color = self.section_line_color
            if row._underline_container.color ~= Blitbuffer.COLOR_BLACK then
                row:onUnfocus()
            end
        end
    end
end

local ChapterPicker = SectionMenu:extend{
    line_color = Blitbuffer.COLOR_WHITE,
    section_line_color = Blitbuffer.COLOR_GRAY,
}

return { section = SectionMenu, chapters = ChapterPicker }
