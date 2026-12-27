local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local ButtonDialog = require("ui/widget/buttondialog")

-- The saved-card preview has the same margins from Words and Dictionary.
return function(owner, words, comparison)
    local width = math.min(Screen:getWidth() - Screen:scaleBySize(44), Screen:scaleBySize(620))
    local anchor = owner
    if comparison and getmetatable(owner) == ButtonDialog then
        anchor = owner._kindle_dialog_owner
    end
    local vocab_frame = anchor and anchor._vocab_frame
    local parent_frame = vocab_frame or (anchor and (anchor.dict_frame or (comparison and anchor.frame)))
    local owner_frame = parent_frame and parent_frame.dimen
        or anchor and anchor.getContentSize and anchor:getContentSize()
    local frame_gap = Screen:scaleBySize(18)
    local gap = parent_frame and frame_gap or Size.padding.large
    local fixed_preview = not comparison and (words ~= nil or (owner and owner.dict_frame ~= nil))
    if not owner_frame or owner_frame.w <= 0 or owner_frame.h <= 0 then
        owner_frame = nil
    end
    if fixed_preview then
        -- Use the standard Dictionary margins for both saved-card entry points.
        local dictionary_width = Screen:getWidth() - Screen:scaleBySize(80)
        width = math.min(width, dictionary_width - 2 * (frame_gap + Size.border.window))
    elseif owner_frame then
        width = math.min(width, owner_frame.w - 2 * (gap + Size.border.window))
    end
    local margin = Screen:scaleBySize(24)
    local fixed_top = margin
    if owner_frame then
        fixed_top = vocab_frame and (owner_frame.y + gap)
            or math.max(0, math.min(owner_frame.y + margin, 2 * margin))
    end
    local max_frame_height = Screen:getHeight() - fixed_top - margin
    if fixed_preview then
        fixed_top = nil
        max_frame_height = math.min(Screen:getHeight() - 2 * margin, Screen:scaleBySize(420))
    elseif comparison then
        fixed_top = nil
        max_frame_height = Screen:getHeight() - 2 * margin
    end
    if vocab_frame and owner_frame and not fixed_preview then
        max_frame_height = math.min(max_frame_height, owner_frame.h - 2 * gap)
    end
    local probe = TitleBar:new{
        width = width, align = "left", with_bottom_line = true,
        left_icon = "appbar.menu", close_callback = function() end,
    }
    local title_height = probe:getHeight()
    probe:free()
    return {
        width = width, title_height = title_height,
        max_frame_height = max_frame_height, owner_frame = owner_frame,
        fixed_top = fixed_top, fixed_preview = fixed_preview,
        center_in_owner = comparison ~= nil or words ~= nil,
        comparison_margin = comparison and margin,
    }
end
