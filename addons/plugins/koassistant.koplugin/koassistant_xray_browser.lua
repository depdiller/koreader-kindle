--[[--
X-Ray Browser for KOAssistant

Browsable menu UI for structured X-Ray data.
Presents categories (Cast, World, Ideas, etc.) with item counts,
drill-down into category items, detail views, chapter character tracking,
and search.

Uses a single Menu instance with switchItemTable() for navigation,
maintaining a stack for back-arrow support.

@module koassistant_xray_browser
]]

-- Keep KOReader dependency initialization in its original order across the UI adapters.
require("koassistant_ui.action_grid")
require("koassistant_ui.action_menu")
require("ui/bidi")
require("ffi/blitbuffer")
require("ui/widget/buttondialog")
require("device")
require("ui/event")
require("ui/widget/eventlistener")
local InfoMessage = require("ui/widget/infomessage")
require("ui/widget/inputdialog")
require("ui/widget/menu")
require("ui/widget/notification")
require("ui/widget/overlapgroup")
require("ui/widget/container/scrollablecontainer")
require("ui/size")
require("ui/widget/titlebar")
require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
require("ffi/util")

require("koassistant_constants")
require("koassistant_xray_parser")

local XrayBrowser = {}
local Viewport = require("koassistant_ui.xray_viewport")
require("koassistant_ui.xray_connections")
XrayBrowser._watchViewport = Viewport.watch

local Overlay = require("koassistant.reading.browser.overlay")
local Windows = require("koassistant.reading.browser.chapter_windows")
local prepare = require("koassistant.reading.browser.setup")
local openMenu = require("koassistant.reading.browser.main_menu")
local Navigation = require("koassistant.reading.browser.navigation")
local Categories = require("koassistant.reading.browser.categories")
local Aliases = require("koassistant.reading.browser.aliases")
local TermInput = require("koassistant.reading.browser.term_input")
local Wiki = require("koassistant.reading.browser.wiki")
local Search = require("koassistant.reading.browser.search")
local CrossSearch = require("koassistant.reading.browser.cross_search")
local Export = require("koassistant.reading.browser.export")
local Options = require("koassistant.reading.browser.options")
local Artifacts = require("koassistant.reading.browser.artifacts")
local Pinned = require("koassistant.reading.browser.pinned")
local ChapterText = require("koassistant.reading.browser.chapter_text")
local Details = require("koassistant.reading.browser.details")
local Picker = require("koassistant.reading.browser.chapter_picker")
local RangePicker = require("koassistant.reading.browser.range_picker")
local Mentions = require("koassistant.reading.browser.mentions")
local ChapterItems = require("koassistant.reading.browser.chapter_items")
local Scan = require("koassistant.reading.browser.scan")
local Distribution = require("koassistant.reading.browser.distribution")

XrayBrowser.buildMainTitle = Navigation.buildMainTitle
XrayBrowser.showBookSource = Navigation.showBookSource
XrayBrowser.navigateForward = Navigation.navigateForward
XrayBrowser.navigateBack = Navigation.navigateBack
XrayBrowser.buildCategoryItems = Categories.buildCategoryItems
XrayBrowser.showCategoryItems = Categories.showCategoryItems
XrayBrowser.editSearchTerms = Aliases.editSearchTerms
XrayBrowser._editSearchTermAction = Aliases._editSearchTermAction
XrayBrowser._addSearchTermInput = TermInput._addSearchTermInput
XrayBrowser.chatAboutItem = Wiki.chatAboutItem
XrayBrowser.runWikiForItem = Wiki.runWikiForItem
XrayBrowser.showWikiViewer = Wiki.showWikiViewer
XrayBrowser.showSearch = Search.showSearch
XrayBrowser._countOtherXrays = Search._countOtherXrays
XrayBrowser._openOtherXrayAtItem = Search._openOtherXrayAtItem
XrayBrowser.showSearchResults = Search.showSearchResults
XrayBrowser._showCrossXrayResults = CrossSearch._showCrossXrayResults
XrayBrowser.showFullView = Export.showFullView
XrayBrowser.showOptions = Options.showOptions
XrayBrowser._getAvailableArtifacts = Artifacts._getAvailableArtifacts
XrayBrowser._isXrayArtifact = Artifacts._isXrayArtifact
XrayBrowser._openArtifact = Artifacts._openArtifact
XrayBrowser._showSectionXrayGroupPopup = Artifacts._showSectionXrayGroupPopup
XrayBrowser._showWikiGroupPopup = Artifacts._showWikiGroupPopup
XrayBrowser._showPinnedGroupPopup = Pinned._showPinnedGroupPopup
XrayBrowser._showOtherArtifacts = Pinned._showOtherArtifacts
XrayBrowser._getChapterText = ChapterText._getChapterText
XrayBrowser.showItemDetail = Details.showItemDetail
XrayBrowser.showChapterPicker = Picker.showChapterPicker
XrayBrowser._showFlatChapterPicker = RangePicker._showFlatChapterPicker
XrayBrowser.showMentions = Mentions.showMentions
XrayBrowser.showChapterItemsAt = ChapterItems.showChapterItemsAt
XrayBrowser.showItemDistribution = Scan.showItemDistribution
XrayBrowser._buildDistributionView = Distribution._buildDistributionView
XrayBrowser._ownsOpening = Navigation.ownsOpening
XrayBrowser._ownsMenu = Navigation.ownsMenu
XrayBrowser._bindRows = Navigation.bindRows

--- Show the top-level X-Ray category menu
--- @param xray_data table Parsed JSON structure
--- @param metadata table { title, progress, model, timestamp, book_file, enable_emoji }
--- @param ui table|nil KOReader UI instance (nil when book not open)
--- @param on_delete function|nil Callback to delete this cache
--- @param target table|nil Position to restore for this opening only
function XrayBrowser:show(xray_data, metadata, ui, on_delete, target)
    -- An incoming result can replace a live menu without a CloseDocument event.
    local previous = rawget(self, "metadata")
    if previous then self:releaseReader(previous.plugin) end
    prepare(self, xray_data, metadata, ui, on_delete)
    openMenu(self)

    if target then
        Navigation.restore(self, target)
    end
end

-- The module outlives the ReaderUI that opened this browser.
function XrayBrowser:releaseReader(plugin)
    if not self.metadata or self.metadata.plugin ~= plugin then return end
    self._opening = nil
    Overlay.dismiss(self)
    Windows.dismiss(self)
    for _, key in ipairs{
        "_artifacts_dialog", "_pinned_group_dialog",
        "_section_group_dialog", "_wiki_group_dialog", "options_dialog", "_source_viewer",
        "_detail_viewer", "menu",
    } do
        local widget = self[key]
        if widget and UIManager:isWidgetShown(widget) then UIManager:close(widget) end
        self[key] = nil
    end
    self.ui = nil
    self.metadata = nil
    self.xray_data = nil
    self.scope = nil
    self._mentions_spoiler_warned = nil
    self._scope_reveal_warned = nil
    self._cleanup_widgets = nil
    self._dist_cache = nil
    self._text_cache = nil
    self.nav_stack = nil
    self.on_delete = nil
    self.on_update = nil
    self.on_update_full = nil
    self.on_update_to_100 = nil
end

--- Open the book file in Reader mode (closing the browser)
--- Saves pending reopen state so onReaderReady can auto-reopen the X-Ray browser
--- @param navigate_to table|nil Optional {category_key, item_name} to restore position
function XrayBrowser:_openBookFile(navigate_to)
    local book_file = self.metadata and self.metadata.book_file
    if not book_file then return end
    -- Save pending reopen state on the module table (survives plugin re-instantiation)
    XrayBrowser._pending_reopen = {
        book_file = book_file,
        navigate_to = navigate_to,
    }
    if self.menu then
        UIManager:close(self.menu)
    end
    local ReaderUI = require("apps/reader/readerui")
    ReaderUI:showReader(book_file)
end

--- Show popup explaining a feature requires the book to be open in Reader mode
--- @param navigate_to table|nil Optional {category_key, item_name} to restore position on reopen
function XrayBrowser:_showReaderRequired(navigate_to)
    local self_ref = self
    if self.metadata and self.metadata.book_file then
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = _("This feature requires the book to be open in Reader mode.\n\nOpen the book now?"),
            ok_text = _("Open Book"),
            ok_callback = function()
                self_ref:_openBookFile(navigate_to)
            end,
        })
    else
        UIManager:show(InfoMessage:new{
            text = _("This feature requires the book to be open in Reader mode."),
        })
    end
end

return XrayBrowser
