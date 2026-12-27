local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local LuaSettings = require("luasettings")
local DataStorage = require("datastorage")
local T = require("ffi/util").template
local _ = require("koassistant_gettext")

--- Get non-English interaction languages for the translate picker
--- @return table: Array of language IDs (filtered, no English)
local function getNonEnglishInteractionLanguages()
    local settings_file = DataStorage:getSettingsDir() .. "/koassistant_settings.lua"
    local settings = LuaSettings:open(settings_file)
    local features = settings:readSetting("features") or {}

    -- Support both new array format and old comma-separated string
    local langs = features.interaction_languages or features.user_languages
    local all_languages = {}
    if type(langs) == "table" then
        for _, lang in ipairs(langs) do
            if lang and lang ~= "" then table.insert(all_languages, lang) end
        end
    elseif type(langs) == "string" and langs ~= "" then
        for lang in langs:gmatch("([^,]+)") do
            local trimmed = lang:match("^%s*(.-)%s*$")
            if trimmed ~= "" then table.insert(all_languages, trimmed) end
        end
    end

    local result = {}
    for _, lang in ipairs(all_languages) do
        if not lang:match("^English") then
            table.insert(result, lang)
        end
    end
    return result
end

local function translate(markdown_content, target_language, onTranslated)
    -- Load settings and configuration
    local settings_file = DataStorage:getSettingsDir() .. "/koassistant_settings.lua"
    local settings = LuaSettings:open(settings_file)
    local saved_features = settings:readSetting("features") or {}

    -- Build configuration for translation - respect user's streaming setting
    local configuration = {
        provider = settings:readSetting("provider") or "anthropic",
        model = settings:readSetting("model"),
        features = {
            enable_streaming = saved_features.enable_streaming ~= false,  -- Respect user setting (default true)
            large_stream_dialog = true,  -- Use larger dialog for better readability
            markdown_font_size = saved_features.markdown_font_size or 20,
            stream_poll_interval = saved_features.stream_poll_interval or 125,
            stream_display_interval = saved_features.stream_display_interval or 250,
            -- Custom loading message for non-streaming mode
            loading_message = T(_("Translating to %1..."), target_language),
        },
    }

    -- Get API key
    local apikeys = {}
    pcall(function() apikeys = require("apikeys") end)
    configuration.api_key = apikeys[configuration.provider]

    -- Build translation prompt
    local prompt = T(_("Translate the following release notes to %1. Preserve markdown formatting:\n\n%2"), target_language, markdown_content)

    -- Create simple message for query
    local messages = {
        { role = "user", content = prompt }
    }

    -- Execute query - StreamHandler shows its own dialog when streaming
    -- Non-streaming mode uses handleNonStreamingBackground with loading_message
    local GptQuery = require("koassistant_gpt_query")
    GptQuery.query(messages, configuration, function(success, answer, err)
        if success and answer and answer ~= "" then
            onTranslated(answer)
        else
            UIManager:show(InfoMessage:new{
                text = T(_("Translation failed: %1"), err or _("Unknown error")),
                timeout = 3,
            })
        end
    end, settings)
end

return {
    languages = getNonEnglishInteractionLanguages,
    translate = translate,
}
