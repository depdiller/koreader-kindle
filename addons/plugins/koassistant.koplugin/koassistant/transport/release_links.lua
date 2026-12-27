local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local _ = require("koassistant_gettext")

local link_dialog  -- Forward declaration for closures
local function showLinkDialog(link_url)
    if not link_url then return end

    local QRMessage = require("ui/widget/qrmessage")

    -- Build buttons in 2-column layout like ReaderLink
    local buttons = {}

    -- Row 1: Copy | Show QR code
    table.insert(buttons, {
        {
            text = _("Copy"),
            callback = function()
                Device.input.setClipboardText(link_url)
                UIManager:close(link_dialog)
                UIManager:show(Notification:new{
                    text = _("Link copied to clipboard"),
                })
            end,
        },
        {
            text = _("Show QR code"),
            callback = function()
                UIManager:close(link_dialog)
                UIManager:show(QRMessage:new{
                    text = link_url,
                    width = Screen:getWidth(),
                    height = Screen:getHeight(),
                })
            end,
        },
    })

    -- Row 2: Open in browser (if device supports it)
    if Device:canOpenLink() then
        table.insert(buttons, {
            {
                text = _("Open in browser"),
                callback = function()
                    UIManager:close(link_dialog)
                    Device:openLink(link_url)
                end,
            },
        })
    end

    -- Row 3: Cancel (full width)
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(link_dialog)
            end,
        },
    })

    -- Title format matches ReaderLink: "External link:\n\nURL"
    link_dialog = ButtonDialog:new{
        title = T(_("External link:\n\n%1"), BD.url(link_url)),
        buttons = buttons,
    }
    UIManager:show(link_dialog)
end

-- Handle link taps in HTML content
local function handleLinkTap(link)
    if link and link.uri then
        showLinkDialog(link.uri)
    end
end

return handleLinkTap
