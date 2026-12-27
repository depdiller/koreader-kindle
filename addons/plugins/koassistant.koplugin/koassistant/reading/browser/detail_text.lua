local _ = require("koassistant_gettext")
local XrayParser = require("koassistant_xray_parser")

local Occurrences = require("koassistant.reading.parser.occurrences")
local Sharing = require("koassistant.reading.context.sharing")

local function format(self, item, category_key)
    local detail_text = XrayParser.formatItemDetail(item, category_key)

    -- For current state/position: prepend reading progress for clarity
    if (category_key == "current_state" or category_key == "current_position") and self.metadata.progress then
        detail_text = _("As of") .. " " .. self.metadata.progress .. "\n\n" .. detail_text
    end

    -- Append matching highlights for searchable categories
    if not Occurrences.excluded[category_key] and self.ui then
        local config_features = (self.metadata.configuration or {}).features or {}
        local allowed = Sharing.permissions(config_features, Sharing.trusted(config_features))
        local annotation = allowed.highlights and self.ui.annotation
        local highlights = Occurrences.highlights(item, annotation and annotation.annotations)
        if #highlights > 0 then
            detail_text = detail_text .. "\n\n" .. _("Your highlights:") .. "\n"
            for _idx, hl in ipairs(highlights) do
                -- Truncate very long highlights
                local display_hl = hl
                if #display_hl > 200 then
                    display_hl = display_hl:sub(1, 200) .. "..."
                end
                detail_text = detail_text .. "\n> " .. display_hl
            end
        end
    end
    return detail_text
end

return format
