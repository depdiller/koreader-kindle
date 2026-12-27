local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local fixture, checkReviewSource, checkBookFilter, checkCardFormat, checkPagination = ...
local tap = fixture.controls.tap
local tapCenter = fixture.controls.tapCenter
local tapVocabularyMenuAction = fixture.controls.tapVocabularyMenuAction
local widgetAction = fixture.controls.widgetAction
local assertOnScreen = fixture.lookup.assertOnScreen
local vocabularyRow = fixture.state.vocabularyRow

return function(reader, output, exact_boundary)
    local db_path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
    local db = SQ3.open(db_path)
    db:exec([[
        UPDATE vocabulary SET due_time = 0 WHERE word = 'Reader';
        INSERT INTO title (name) VALUES ('Incomplete book');
        INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
            SELECT 'Incomplete definition', title_id, 10, 0, '   ', source FROM vocabulary WHERE word = 'Reader';
        INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
            SELECT 'Incomplete source', id, 11, 0, 'Has a definition', NULL
            FROM title WHERE name = 'Incomplete book';
    ]])
    local source_without_position = require("json").decode(assert(vocabularyRow("Reader")[7]))
    source_without_position[3] = 0
    local encoded = require("json").encode(source_without_position)
    local insert = db:prepare([[
        INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
        SELECT 'Invalid source position', id, 12, 0, 'Has a definition', ?
        FROM title WHERE name = 'Incomplete book'
    ]])
    insert:bind(encoded):step()
    insert:close()
    db:close()
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    local widget = UIManager:getTopmostVisibleWidget()
    assert(widget._view_mode == "list" and widget._list_pages == 1, "Expected a one-page Vocabulary List")
    local function listFooter()
        UIManager:forceRePaint()
        local actions = widget.layout[#widget.layout]
        if widget._list_pages == 1 then return actions end
        local content = widget.main_content
        local divider = content[#content - 2]
        local nav = content[#content - 1][1]
        local size = require("ui/size")
        assert(divider.dimen.h == size.padding.default and divider[1].dimen.h == size.line.medium
            and divider[1].dimen.w == widget.item_width,
            "Words should separate its action dock from pagination within the existing gap")
        assert(nav[1].dimen.y >= actions[1].dimen.y + actions[1].dimen.h + divider.dimen.h,
            "The Words divider should fit between actions and pagination")
        return nav
    end
    assert(widget.title_bar.title_widget.text == "Words (1)" and widget.title_bar.align == "left",
        "The title should show the list count with Dictionary alignment")
    local initial_footer = listFooter()
    Device.screen:shot(output .. "/vocabulary-list.png")
    local hamburger = widget.title_bar.left_button
    local trigger = hamburger.dimen
    local minimum = math.ceil(9.6 * (Device.display_dpi or Device.screen:getDPI()) / 25.4)
    assert(trigger.w >= minimum and trigger.h >= minimum, "Vocabulary menu trigger is smaller than 9.6 mm")
    local close = widget.title_bar.right_button.dimen
    assert(close.w >= minimum and close.h >= minimum, "Vocabulary close trigger is smaller than 9.6 mm")
    local function openMenu()
        tap(trigger.x + hamburger.padding_left + math.floor(hamburger.width / 2),
            trigger.y + hamburger.padding_top + math.floor(hamburger.height / 2))
        UIManager:forceRePaint()
        return assert(widget._actions_menu)
    end
    local menu = openMenu()
    local area = menu.movable.dimen
    local button = assert(menu.buttontable:getButtonById("cloud_sync"), "Vocabulary List has no Cloud sync action")
    assertOnScreen(area)
    local icon = hamburger.image.dimen
    assert(not menu.title and area.x == icon.x and area.y == icon.y + icon.h and area.w < widget._float_w / 2
        and not next(menu.movable.ges_events), "Vocabulary menu should remain attached to its titlebar button")
    for _, row in ipairs(menu.buttontable.buttons_layout) do
        assert(#row == 1 and row[1].align == "left" and row[1].dimen.h >= minimum
            and not row[1].did_truncation_tweaks, "Vocabulary menu items must fit at normal size")
    end
    local metrics = assert(io.open(output .. "/vocabulary-menu-anchor.tsv", "w"))
    metrics:write("box\tx\ty\tw\th\n")
    for _, item in ipairs({ { "trigger", trigger }, { "close", close }, { "menu", area } }) do
        local box = item[2]
        metrics:write(string.format("%s\t%d\t%d\t%d\t%d\n", item[1], box.x, box.y, box.w, box.h))
    end
    metrics:close()
    Device.screen:shot(output .. "/vocabulary-menu.png")
    tap(close.x + math.floor(close.w / 2), close.y + math.floor(close.h / 2))
    assert(not UIManager:isWidgetShown(menu) and UIManager:getTopmostVisibleWidget() == widget,
        "An outside tap passed through to the Vocabulary close button")
    menu = openMenu()
    button = assert(menu:getButtonById("cloud_sync"))
    tapVocabularyMenuAction(output, "cloud-settings", button)
    local cloud = UIManager:getTopmostVisibleWidget()
    assert(not UIManager:isWidgetShown(menu) and not widget._actions_menu and cloud.title == "Cloud sync settings",
        "Cloud sync settings did not replace the Vocabulary menu")
    local sync = require("apps/cloudstorage/syncservice")
    local base_sync = sync.sync
    sync.sync = function() error("Opening or cancelling cloud setup must not synchronize") end
    local ok, err = pcall(function()
        local before = assert(vocabularyRow("Reader"))
        assert(#cloud.item_table == 1 and cloud.item_table[1].text == "Add service")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/vocabulary-cloud-settings.png")
        tapCenter(cloud.item_group[1].dimen)
        local storage = UIManager:getTopmostVisibleWidget()
        assert(storage ~= cloud and storage.title == "Cloud storage")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/vocabulary-cloud-add-service.png")
        local providers = {
            { name = "Dropbox", title = "Dropbox cloud storage", module = "apps/cloudstorage/dropbox" },
            { name = "WebDAV", title = "Add WebDAV account", module = "apps/cloudstorage/webdav" },
        }
        for index, provider in ipairs(providers) do
            tapCenter(storage.title_bar.left_button.dimen)
            local picker = UIManager:getTopmostVisibleWidget()
            local rows = picker.buttontable.buttons_layout
            assert(picker.title == "Add new cloud storage" and #rows == #providers
                and #rows[index] == 1 and rows[index][1].text == provider.name,
                "Vocabulary sync offered an unsupported provider")
            UIManager:forceRePaint()
            if index == 1 then Device.screen:shot(output .. "/vocabulary-cloud-providers.png") end
            assertOnScreen(rows[index][1].dimen)
            tapCenter(rows[index][1].dimen)
            local account = assert(require(provider.module).settings_dialog)
            assert(account.title == provider.title and UIManager:isWidgetShown(account))
            UIManager:forceRePaint()
            if Device.screen:getWidth() > Device.screen:getHeight() then
                assert(not account:isKeyboardVisible(), "The keyboard hides account actions in landscape")
                tapCenter(account.input_fields[1].dimen)
                assert(account:isKeyboardVisible(), "Tapping a field must still open the keyboard")
                UIManager:forceRePaint()
                tapCenter(account.title_bar.dimen)
                assert(not account:isKeyboardVisible(), "Tapping the title should hide the keyboard")
                UIManager:forceRePaint()
            end
            local cancel = assert(account.button_table:getButtonById("close"))
            assertOnScreen(cancel.dimen)
            Device.screen:shot(output .. "/vocabulary-cloud-account-" .. index .. ".png")
            tapCenter(cancel.dimen)
            assert(UIManager:getTopmostVisibleWidget() == storage and #storage.item_table == 0,
                "Cancelling " .. provider.name .. " should leave cloud storage unconfigured")
            UIManager:forceRePaint()
        end
        tapCenter(storage.title_bar.right_button.dimen)
        assert(not UIManager:isWidgetShown(storage) and UIManager:getTopmostVisibleWidget() == cloud
            and #cloud.item_table == 1 and cloud.item_table[1].text == "Add service",
            "Leaving the service list should return to the same unconfigured Cloud sync settings")
        UIManager:forceRePaint()
        tapCenter(cloud.title_bar.right_button.dimen)
        assert(UIManager:getTopmostVisibleWidget() == widget
            and not G_reader_settings:readSetting("vocabulary_builder", {}).server
            and vocabularyRow("Reader")[9] == before[9],
            "Cancelling cloud setup changed the account or the saved card")
    end)
    sync.sync = base_sync
    assert(ok, err)
    UIManager:forceRePaint()
    local select_all = openMenu().buttontable.buttons_layout[3][1]
    assert(select_all.text == "Select all")
    tapVocabularyMenuAction(output, "select-all", select_all)
    assert(not widget._actions_menu and widget._list_selected[widget._list_items[1].id])
    tapCenter(widgetAction(widget, "Clear selection").dimen)

    local reset = openMenu().buttontable.buttons_layout[4][1]
    assert(reset.text == "Reset all progress")
    -- On a compact screen the menu and confirmation can occupy separate regions.
    tapVocabularyMenuAction(output, "reset-progress", reset, 2)
    local confirm = UIManager:getTopmostVisibleWidget()
    assert(not widget._actions_menu and confirm.text == "Reset progress of all words?")
    confirm:onClose()

    local start, answer = checkReviewSource(reader, widget, db_path, output, minimum, encoded)
    widget = checkBookFilter(reader, widget, output, minimum, start, answer)
    widget = checkCardFormat(reader, widget, output, db_path, minimum)
    checkPagination(widget, output, db_path, minimum, listFooter, initial_footer, exact_boundary)
end
