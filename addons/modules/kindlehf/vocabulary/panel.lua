local UIManager = require("ui/uimanager")
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local CenterContainer = require("ui/widget/container/centercontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Layout = require("kindle_action_layout")
local empty_sub_face = Font:getFace("xx_smallinfofont")
local touchTarget = Layout.target

-- Shared content area and action strip for Words, Review and their status screens.
return function(vbw, Strip)
    function vbw:_clearReviewWidgets()
        self.review_quote_widget = nil
        self.review_answer_widget = nil
    end

    function vbw:_clearContent(mode)
        self.main_content:clear()
        if self._main_group then self._main_group:resetLayout() end
        self.layout = {}
        if mode == "list" then self.title_bar:setLeftIcon("appbar.menu") end
    end

    function vbw:_showOverlayFooter(visible)
        if not self._overlay_footer then return end
        if visible then
            self._overlay_footer.paintTo = self._overlay_footer_paintTo
        else
            self._overlay_footer.paintTo = function() end
        end
    end

    function vbw:_appendButtons(specs, height, rule_below)
        local group, buttons = Strip.row(self.item_width, height, specs)
        local rule = Strip.rule(self.item_width)
        local panel = VerticalGroup:new{ align = "center" }
        if not rule_below then table.insert(panel, rule) end
        table.insert(panel, group)
        if rule_below then table.insert(panel, rule) end
        table.insert(self.layout, buttons)
        table.insert(self.main_content, CenterContainer:new{
            dimen = Geom:new{ w = self._float_w, h = panel:getSize().h }, panel,
        })
    end

    function vbw:_showState(title, text, buttons)
        self:_clearReviewWidgets()
        self:_clearContent()
        self:_showOverlayFooter(false)
        self.title_bar:setTitle(title, true)
        local usable_h = self._float_h - self._title_height - touchTarget() - Strip.rule_height
            - 2 * Size.padding.default
        local body = text and text ~= "" and ScrollTextWidget:new{
            text = text, face = empty_sub_face, auto_para_direction = true, dialog = self,
            width = self.item_width, height = usable_h,
        } or VerticalSpan:new{ width = usable_h }
        table.insert(self.main_content, CenterContainer:new{
            dimen = Geom:new{ w = self._float_w, h = usable_h },
            body,
        })
        table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
        if #buttons == 1 then buttons[1][3] = true end
        self:_appendButtons(buttons, touchTarget())
        table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
        UIManager:setDirty(self, function() return "ui", self.dimen end)
    end
end
