local Screen = require("device").screen
local _ = require("koassistant_gettext")
local Constants = require("koassistant_constants")
local XrayParser = require("koassistant_xray_parser")

local Schema = require("koassistant.reading.parser.schema")
local Categories = {}

-- Emoji mappings for category keys (used when enable_emoji_icons is on)
local CATEGORY_EMOJIS = {
    characters = "👥", key_figures = "👥",
    locations = "🌍", core_concepts = "💡",
    themes = "💭", arguments = "⚖️",
    lexicon = "📖", terminology = "📖",
    timeline = "📅", argument_development = "📅",
    key_concepts = "💡", foundations = "📐",
    methodology = "🔬", findings = "📊",
    referenced_works = "📚", technical_terms = "📖",
    figures_data = "📈",
    reader_engagement = "📌",
    current_state = "📍", current_position = "📍",
    conclusion = "🏁",
}

--- @return table items Menu item table
function Categories:buildCategoryItems()
    local categories = XrayParser.getCategories(self.xray_data)
    local enable_emoji = self.metadata.enable_emoji
    local self_ref = self

    local items = {}

    local sources = self.metadata.sent_book_sources
    if sources and #sources > 0 then
        table.insert(items, {
            text = _("Book text sent") .. "  ›",
            separator = true,
            callback = function()
                self_ref:showBookSource(sources)
            end,
        })
    elseif sources then
        table.insert(items, {
            text = _("No book text sent"), dim = true, select_enabled = false, separator = true,
        })
    end

    for _idx, cat in ipairs(categories) do
        local count = #cat.items
        if count > 0 then
            local mandatory_text = ""
            -- Don't show count for singleton categories (always 1)
            if not Schema.singleton[cat.key] then
                mandatory_text = tostring(count)
            end

            local label = Constants.getEmojiText(CATEGORY_EMOJIS[cat.key] or "", cat.label, enable_emoji)
            local captured_cat = cat
            table.insert(items, {
                text = label,
                mandatory = mandatory_text,
                callback = function()
                    if Schema.singleton[captured_cat.key] then
                        self_ref:showItemDetail(captured_cat.items[1], captured_cat.key, captured_cat.label)
                    else
                        self_ref:showCategoryItems(captured_cat)
                    end
                end,
            })
        end
    end

    -- Separator before utility items
    if #items > 0 then
        items[#items].separator = true
    end

    -- Mentions: unified chapter-navigable text matching
    table.insert(items, {
        text = Constants.getEmojiText("📑", _("Mentions"), enable_emoji),
        callback = function()
            if self_ref.ui and self_ref.ui.document then
                self_ref:showMentions()
            else
                self_ref:_showReaderRequired()
            end
        end,
    })

    table.insert(items, {
        text = Constants.getEmojiText("🔍", _("Search X-Ray"), enable_emoji),
        callback = function()
            self_ref:showSearch()
        end,
    })

    table.insert(items, {
        text = Constants.getEmojiText("📄", _("Full View"), enable_emoji),
        callback = function()
            self_ref:showFullView()
        end,
    })

    -- Other artifacts for this book (if any)
    local artifacts = self:_getAvailableArtifacts()
    if #artifacts > 0 then
        items[#items].separator = true
        if #artifacts == 1 then
            local art = artifacts[1]
            local label = art.name
            table.insert(items, {
                text = Constants.getEmojiText("📋", label, enable_emoji),
                callback = function()
                    -- Fetch fresh in case new artifacts were created while browser is open
                    local fresh = self_ref:_getAvailableArtifacts()
                    if #fresh == 1 then
                        self_ref:_openArtifact(fresh[1])
                    elseif #fresh > 1 then
                        self_ref:_showOtherArtifacts(fresh)
                    end
                end,
            })
        else
            table.insert(items, {
                text = Constants.getEmojiText("📋", _("Other Artifacts") .. "…", enable_emoji),
                mandatory = tostring(#artifacts),
                callback = function()
                    -- Fetch fresh in case new artifacts were created while browser is open
                    local fresh = self_ref:_getAvailableArtifacts()
                    self_ref:_showOtherArtifacts(fresh)
                end,
            })
        end
    end

    return items
end

--- Show items within a category (navigates forward)
--- @param category table {key, label, items}
function Categories:showCategoryItems(category)
    local Font = require("ui/font")
    local Size = require("ui/size")
    local TextWidget = require("ui/widget/textwidget")

    local items = {}
    local self_ref = self

    -- Measure available width and font metrics for dynamic mandatory truncation.
    -- Menu uses: available_width = content_width - mandatory_w - padding
    -- We flip the priority: give name its full width, truncate mandatory to fit the rest.
    local content_width = Screen:getWidth() - 2 * (Size.padding.fullscreen or 0)
    local text_face = Font:getFace("smallinfofont", 18)
    local mandatory_face = Font:getFace("infont", 14)
    -- Measure a reference character to estimate mandatory chars per pixel
    local ref_char_w = TextWidget:new{ text = "a", face = mandatory_face }:getSize().w
    local padding = Screen:scaleBySize(10)

    -- Event-based categories: guarantee minimum mandatory (chapter label) width
    local is_event_category = category.key == "timeline" or category.key == "argument_development"

    for _idx, item in ipairs(category.items) do
        local name = XrayParser.getItemName(item, category.key)
        local secondary = XrayParser.getItemSecondary(item, category.key)

        -- Truncate mandatory (chapter label) to fit alongside the name.
        -- The Menu widget truncates `text` (name) naturally — we only control mandatory length.
        -- Event categories get a higher minimum so chapter labels aren't squashed to 2-3 chars.
        if secondary ~= "" then
            local name_w = TextWidget:new{ text = name, face = text_face }:getSize().w
            local avail_for_mandatory = content_width - name_w - padding
            local min_chars = is_event_category and 15 or 5
            local max_chars = math.max(min_chars, math.floor(avail_for_mandatory / ref_char_w))
            if #secondary > max_chars then
                secondary = secondary:sub(1, max_chars - 3) .. "..."
            end
        end

        local captured_item = item
        local captured_idx = _idx
        table.insert(items, {
            text = name,
            mandatory = secondary,
            mandatory_dim = true,
            callback = function()
                self_ref:showItemDetail(captured_item, category.key, name, nil, {
                    items = category.items,
                    index = captured_idx,
                    category_key = category.key,
                    category_label = category.label,
                })
            end,
        })
    end

    local title = category.label .. " (" .. #category.items .. ")"
    self:navigateForward(title, items)
end

return Categories
