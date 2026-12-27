local safeClose = require("koassistant.storage.browser.close")

local ChatHistoryDialog = {
    -- Track currently open dialogs to ensure proper cleanup
    current_menu = nil,
    current_chat_viewer = nil,
    current_options_dialog = nil,
}

-- Helper to close all tracked dialogs
function ChatHistoryDialog:closeAllDialogs()
    safeClose(self.current_options_dialog)
    self.current_options_dialog = nil
    safeClose(self.current_menu)
    self.current_menu = nil
    safeClose(self.current_chat_viewer)
    self.current_chat_viewer = nil
end

require("koassistant_ui.history_delete")(ChatHistoryDialog)

local Navigation = require("koassistant.storage.browser.navigation")
ChatHistoryDialog.showChatListMenuOptions = Navigation.showChatListMenuOptions
ChatHistoryDialog.showDocumentMenuOptions = Navigation.showDocumentMenuOptions
ChatHistoryDialog.showDomainBrowserMenuOptions = Navigation.showDomainBrowserMenuOptions
ChatHistoryDialog.showTagBrowserMenuOptions = Navigation.showTagBrowserMenuOptions

local Domains = require("koassistant.storage.browser.domains")
ChatHistoryDialog.showChatsByDomainBrowser = Domains.showChatsByDomainBrowser

local DomainChats = require("koassistant.storage.browser.domain_chats")
ChatHistoryDialog.showChatsForDomain = DomainChats.showChatsForDomain

local Documents = require("koassistant.storage.browser.documents")(ChatHistoryDialog)
ChatHistoryDialog.showChatHistoryBrowser = Documents.showChatHistoryBrowser

local DocumentChats = require("koassistant.storage.browser.document_chats")
ChatHistoryDialog.showChatsForDocument = DocumentChats.showChatsForDocument

local DocumentActions = require("koassistant.storage.browser.document_actions")
ChatHistoryDialog.showDocumentHoldOptions = DocumentActions.showDocumentHoldOptions

local Options = require("koassistant.storage.browser.options")
ChatHistoryDialog.showChatOptions = Options.showChatOptions

local Edit = require("koassistant.storage.browser.edit")
ChatHistoryDialog.showRenameDialog = Edit.showRenameDialog
ChatHistoryDialog.showTagsManager = Edit.showTagsManager

local Continue = require("koassistant.storage.browser.continue")
ChatHistoryDialog.continueChat = Continue.continueChat

local Export = require("koassistant.storage.browser.export")
ChatHistoryDialog.showExportOptions = Export.showExportOptions

local Delete = require("koassistant.storage.browser.delete")
ChatHistoryDialog.confirmDeleteSimple = Delete.confirmDeleteSimple
ChatHistoryDialog.confirmDeleteWithClose = Delete.confirmDeleteWithClose
ChatHistoryDialog.confirmDelete = Delete.confirmDelete

local Starred = require("koassistant.storage.browser.starred")
ChatHistoryDialog.showStarredChats = Starred.showStarredChats
ChatHistoryDialog.showStarredMenuOptions = Starred.showStarredMenuOptions

local Tags = require("koassistant.storage.browser.tags")
ChatHistoryDialog.showChatsByTagBrowser = Tags.showChatsByTagBrowser

local TagChats = require("koassistant.storage.browser.tag_chats")
ChatHistoryDialog.showChatsForTag = TagChats.showChatsForTag

return ChatHistoryDialog
