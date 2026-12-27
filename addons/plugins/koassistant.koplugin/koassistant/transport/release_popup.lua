local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local ButtonDialog = require("ui/widget/buttondialog")
local NetworkMgr = require("ui/network/manager")
local T = require("ffi/util").template
local _ = require("koassistant_gettext")
local Languages = require("koassistant_languages")
local MarkdownViewer = require("koassistant.transport.release_viewer")
local Translation = require("koassistant.transport.release_translation")

local function releaseButtons(update_info, close, canInstallUpdate, performUpdate)
    local buttons = {}

    -- Row 1: Later | Visit Release Page
    table.insert(buttons, {
        {
            text = _("Later"),
            callback = function()
                close()
            end,
        },
        {
            text = _("Visit Release Page"),
            callback = function()
                close()
                if Device:canOpenLink() then
                    Device:openLink(update_info.download_url)
                else
                    UIManager:show(InfoMessage:new{
                        text = _("Please visit:") .. "\n" .. update_info.download_url,
                        timeout = 10
                    })
                end
            end,
        },
    })

    -- Row 2: Update Now for standalone ZIP installations
    if canInstallUpdate(update_info) then
        table.insert(buttons, {
            {
                text = _("Update Now"),
                callback = function()
                    close()
                    performUpdate(update_info)
                end,
            },
        })
    end
    return buttons
end

local function chooseLanguage(languages, translate)
    if #languages == 1 then
        translate(languages[1])
        return
    end
    local picker_dialog
    local picker_buttons = {}
    for _, lang_id in ipairs(languages) do
        table.insert(picker_buttons, {{
            text = Languages.getDisplay(lang_id),
            callback = function()
                UIManager:close(picker_dialog)
                translate(lang_id)
            end,
        }})
    end
    table.insert(picker_buttons, {{
        text = _("Cancel"),
        id = "close",
        callback = function()
            UIManager:close(picker_dialog)
        end,
    }})
    picker_dialog = ButtonDialog:new{
        title = _("Translate to"),
        buttons = picker_buttons,
    }
    UIManager:show(picker_dialog)
end

local function showTranslated(update_info, title, answer, target_language, canInstallUpdate, performUpdate, showOriginal)
    local translated_viewer
    local function close()
        UIManager:close(translated_viewer)
    end
    local buttons = releaseButtons(update_info, close, canInstallUpdate, performUpdate)
    table.insert(buttons, {
        {
            text = _("Original"),
            callback = function()
                close()
                showOriginal()
            end,
        },
    })

    -- Show translated content in MarkdownViewer
    -- Use text mode with RTL direction for RTL languages
    translated_viewer = MarkdownViewer:new{
        title = T(_("%1 (Translated)"), title),
        markdown_text = answer,
        width = math.floor(Screen:getWidth() * 0.85),
        height = math.floor(Screen:getHeight() * 0.85),
        buttons_table = buttons,
        is_rtl = Languages.isRTL(target_language),
    }
    UIManager:show(translated_viewer)
    -- Force full UI refresh to properly render the new viewer
    UIManager:setDirty(nil, "ui")
end

local function showUpdatePopup(update_info, meta, canInstallUpdate, performUpdate)
    local update_viewer  -- Forward declaration for closures

    -- Format as markdown with version info header
    local markdown_content = string.format(
        "**New %sversion available!**\n\n**Current:** %s  \n**Latest:** %s\n\n---\n\n%s",
        update_info.is_prerelease and "pre-release " or "",
        update_info.current_version,
        update_info.latest_version,
        update_info.release_notes
    )

    if meta.project_managed then
        markdown_content = _("Install KOAssistant updates from the Kindle project ZIP.") .. "\n\n" .. markdown_content
    end

    -- Get non-English interaction languages for translate button
    local translate_languages = Translation.languages()
    local show_translate = #translate_languages > 0

    -- Build buttons
    local function close()
        UIManager:close(update_viewer)
    end
    local function showOriginal()
        showUpdatePopup(update_info, meta, canInstallUpdate, performUpdate)
    end
    local buttons = releaseButtons(update_info, close, canInstallUpdate, performUpdate)
    -- Row 3: Translate (only if non-English interaction languages exist)
    if show_translate then
        table.insert(buttons, {
            {
                text = _("Translate"),
                callback = function()
                    close()
                    NetworkMgr:runWhenOnline(function()
                        local title = update_info.is_prerelease and "KOAssistant Pre-release Update" or "KOAssistant Update Available"
                        chooseLanguage(translate_languages, function(language)
                            Translation.translate(markdown_content, language, function(answer)
                                showTranslated(update_info, title, answer, language,
                                    canInstallUpdate, performUpdate, showOriginal)
                            end)
                        end)
                    end)
                end,
            },
        })
    end

    update_viewer = MarkdownViewer:new{
        title = update_info.is_prerelease and "KOAssistant Pre-release Update" or "KOAssistant Update Available",
        markdown_text = markdown_content,
        width = math.floor(Screen:getWidth() * 0.85),
        height = math.floor(Screen:getHeight() * 0.85),
        buttons_table = buttons,
    }
    -- Dismiss any on-screen keyboard before showing the update dialog
    UIManager:broadcastEvent(require("ui/event"):new("CloseKeyboard"))
    UIManager:show(update_viewer)
    UIManager:setDirty(nil, "ui")
end

return showUpdatePopup
