local Blitbuffer = require("ffi/blitbuffer")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Size = require("ui/size")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local TextWidget = require("ui/widget/textwidget")
local IconWidget = require("ui/widget/iconwidget")
local Layout = require("kindle_action_layout")
local _ = require("gettext")
local T = require("ffi/util").template

local Heading = {}

function Heading.adjustEditButton(self, spec)
    if self.is_wiki or self.is_wiki_fullpage or not Device:isTouchDevice() then return end
    local target = Layout.target()
    local outer_inset = Size.padding.small
    local extra_width = math.max(0, target - spec.width)
    -- Account for the count's trailing whitespace when balancing the two visible gaps.
    spec.padding_left = math.max(spec.padding, Layout.dictionaryEditInset(spec.width))
    spec.padding_right = math.max(spec.padding, extra_width - spec.padding_left)
    spec.padding_bottom = math.max(spec.padding, target - spec.height)
    local close = self.dict_title.right_button
    -- TitleBar allows Close to extend below its painted row. Gesture ranges include the far edge.
    local clearance = close and close:getSize().h - self.dict_title:getHeight() + 1
    -- Use the outer margin for the touch target while keeping the word aligned with the definition.
    return clearance, outer_inset, math.max(1, Size.padding.large - math.floor(spec.padding_bottom / 2))
end

function Heading.update(self, count)
    count = count or 0
    self._vocabulary_saved = count > 0
    local word, status = self.lookup_word_text, self._vocabulary_status
    if not word or not status then return end
    local changed = count ~= self._vocabulary_badge_count
    self._vocabulary_badge_count = count
    self._vocabulary_badge_visible = count > 0
    status:setText(count > 1 and T(_("%1 in Vocabulary"), count) or _("In Vocabulary"))
    local reserve = status:getSize().w + self._vocabulary_status_gap
        + self._vocabulary_chevron.width + Size.padding.small
    word:setMaxWidth(count > 0 and math.max(1, self._vocabulary_word_width - reserve) or self._vocabulary_word_width)
    if count == 0 then self._vocabulary_status_hit = nil end
    if changed and UIManager:isWidgetShown(self) then UIManager:setDirty(self, "ui", self.dict_frame[1][3].dimen) end
end

local function paintBadge(self, widget, bb, x, y, chevron_bottom)
    local status, chevron = self._vocabulary_status, self._vocabulary_chevron
    local status_gap = self._vocabulary_status_gap
    local mirrored = BD.mirroredUILayout()
    local status_size = status:getSize()
    local chevron_span = chevron.width + Size.padding.small
    local badge_width = status_size.w + chevron_span
    local badge_x = mirrored and x - badge_width - status_gap or x + widget:getSize().w + status_gap
    local status_x = mirrored and badge_x + chevron_span or badge_x
    local chevron_x = mirrored and badge_x or status_x + status_size.w + Size.padding.small
    local baseline = y + widget:getBaseline()
    status:paintTo(bb, status_x, baseline - status:getBaseline())
    chevron:paintTo(bb, chevron_x, baseline - chevron_bottom)
    local heading = self.dict_frame[1][3].dimen
    local hit_width = math.max(badge_width, Layout.target())
    self._vocabulary_status_hit = Geom:new{
        x = mirrored and badge_x or badge_x + badge_width - hit_width,
        y = heading.y, w = hit_width, h = heading.h,
    }
end

function Heading.install(self)
    local word = self.lookup_word_text
    local status = TextWidget:new{
        text = _("In Vocabulary"), face = Font:getFace("cfont", 15), fgcolor = Blitbuffer.COLOR_GRAY_6,
    }
    local icon_size = status.face.size
    -- The stock left and right chevrons end at y=40 in a 48-unit viewBox.
    local chevron_bottom = math.floor(icon_size * 40 / 48 + 0.5)
    local chevron = IconWidget:new{
        icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right",
        width = icon_size, height = icon_size, alpha = true,
    }
    self._vocabulary_status = status
    self._vocabulary_chevron = chevron
    local status_gap = Screen:scaleByDPI(11)
    self._vocabulary_status_gap = status_gap
    self._vocabulary_word_width = word.max_width
    local paintWord = word.paintTo
    word.paintTo = function(widget, bb, x, y)
        paintWord(widget, bb, x, y)
        if self._vocabulary_badge_visible then
            paintBadge(self, widget, bb, x, y, chevron_bottom)
        end
    end
    self:updateVocabularyStatus(self._vocabulary_card_count)
end

function Heading.free(self)
    if self._vocabulary_status then self._vocabulary_status:free() end
    if self._vocabulary_chevron then self._vocabulary_chevron:free() end
end

return Heading
