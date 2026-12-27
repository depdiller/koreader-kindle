local Device = require("device")
local UIManager = require("ui/uimanager")

local fixture = ...
local baseline = fixture.baseline
local output = fixture.output
local pickButton = fixture.pickButton
local rare_baseline = fixture.rare_baseline
local screen = fixture.screen
local shot = fixture.shot
local tap = fixture.tap

return function(reader, plugin)
    local cache = require("koassistant_action_cache")
    local available, refresh = cache.getAvailableArtifactsWithPinned, cache.refreshIndex
    cache.getAvailableArtifactsWithPinned = function()
        return {
            { name = "X-Ray", data = { progress_decimal = 0.65 } },
            { name = "Document Summary", data = {} },
            { name = "Chapter Notes", data = {} },
        }
    end
    cache.refreshIndex = function() end
    local artifact_browser = require("koassistant_artifact_browser")
    local book = reader.document.file
    local book_title = "Fixture book"
    local west = "Northern Harbour Observatory records and navigation notes for the Western Atlas"
    local east = "Northern Harbour Observatory records and navigation notes for the Eastern Atlas"
    local sections = { { key = "a", label = west }, { key = "b", label = east }, { key = "c", label = "Soundings" } }
    local pinned = { { name = west }, { name = east }, { name = "Soundings" } }
    local target = math.ceil(9.6 * (Device:getDeviceScreenDPI() or screen:getDPI()) / 25.4)
    local standard_font_size = require("ui/widget/button").text_font_size
    local controls = assert(io.open(output .. "/artifacts.tsv", "w"))
    controls:write("screen\tlabel\twidth\theight\tfont\twrapped\tshrunk\n")
    local function artifactPicker(name, open)
        open()
        local picker = assert(UIManager:getTopmostVisibleWidget())
        if not baseline and name ~= "artifacts-picker" and name ~= "artifacts-browser-picker" then
            assert(not picker.use_info_style, "Named artifact lists need a visually distinct heading")
        end
        shot(name)
        for _, row in ipairs(assert(picker.buttontable).buttons_layout) do
            local button = row[1]
            local box = button.dimen
            local label_widget = button.label_widget
            local wrapped = label_widget.vertical_string_list ~= nil
            controls:write(string.format("%s\t%s\t%d\t%d\t%d\t%s\t%s\n",
                name, button.text, box.w, box.h, label_widget.face.orig_size,
                tostring(wrapped), tostring(button.did_truncation_tweaks == true)))
            if not baseline then
                assert(box.w >= target and box.h >= target, "Small artifact target: " .. button.text)
                if button.text == west or button.text == east then
                    assert(label_widget.face.orig_size == standard_font_size, "Artifact name must use the standard button font")
                    assert(wrapped and not label_widget.line_with_ellipsis and not button.did_truncation_tweaks,
                        "Artifact name must show its distinguishing suffix at normal size: " .. button.text)
                end
            end
        end
        picker:onClose()
    end
    artifactPicker("artifacts-picker", function() plugin:viewCache() end)
    artifactPicker("artifacts-browser-picker", function() artifact_browser:showArtifactSelector(book, book_title) end)
    local long_book_title = ("Northern Harbour Observatory records and navigation charts "):rep(30)
    for _, action in ipairs({ "selector", "options" }) do
        if action == "selector" then
            artifact_browser:showArtifactSelector(book, long_book_title)
        else
            artifact_browser:showDocumentOptions({ path = book, title = long_book_title })
        end
        local picker = UIManager:getTopmostVisibleWidget()
        shot("artifacts-long-book-" .. action)
        if not rare_baseline then
            assert(picker.movable[1].dimen.h <= screen:getHeight(), "Artifact book title overflow")
            if picker.cropping_widget then picker.cropping_widget:scrollToRatio(0, 1) end
            UIManager:forceRePaint()
            pickButton(picker, "Cancel")
            assert(not UIManager:isWidgetShown(picker), "Artifact book actions are unreachable")
        else
            picker:onClose()
        end
    end
    artifactPicker("artifacts-xray-sections", function()
        artifact_browser:_showSectionXrayGroupPopup(sections, book, book_title, plugin)
    end)
    artifactPicker("artifacts-summary-sections", function()
        artifact_browser:_showSectionGroupPopup(sections, book, book_title, plugin, "summary")
    end)
    artifactPicker("artifacts-wiki", function() artifact_browser:_showWikiGroupPopup(sections, book, plugin, book_title) end)
    artifactPicker("artifacts-pinned", function() artifact_browser:_showPinnedGroupPopup(pinned, book, book_title) end)
    controls:close()
    local showCacheViewer = plugin.showCacheViewer
    local selected
    plugin.showCacheViewer = function(_, entry) selected = entry end
    for i, section in ipairs(sections) do
        artifact_browser:_showSectionGroupPopup(sections, book, book_title, plugin, "summary")
        local picker = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        tap(picker.buttontable.buttons_layout[i][1])
        assert(not UIManager:isWidgetShown(picker) and selected.key == section.key,
            "Tapping an artifact opened a different result")
    end
    plugin.showCacheViewer = showCacheViewer
    cache.getAvailableArtifactsWithPinned, cache.refreshIndex = available, refresh

    local closed_artifact
    if not baseline then
        assert(not artifact_browser._cache_selector and not artifact_browser._section_group_dialog
            and not artifact_browser._wiki_group_dialog and not artifact_browser._pinned_group_dialog,
            "The artifact browser retained a closed picker")
        closed_artifact = setmetatable({}, { __mode = "v" })
        local function checkLongArtifactName()
            local section = { key = "long-name", label = (west .. " "):rep(16) }
            closed_artifact.section = section
            artifact_browser:_showSectionXrayGroupPopup({ section }, book, book_title, plugin)
            local picker = UIManager:getTopmostVisibleWidget()
            UIManager:forceRePaint()
            assert(picker.buttontable.buttons_layout[1][1]:onHoldSelectButton())
            local title = UIManager:getTopmostVisibleWidget()
            assert(title ~= picker and title.text == section.label, "Hold did not reveal the full artifact title")
            closed_artifact.picker = picker
            closed_artifact.title = title
            UIManager:close(picker)
            assert(not UIManager:isWidgetShown(title) and not UIManager:isWidgetShown(picker),
                "The full title survived dismissal of its picker")
        end
        checkLongArtifactName()
    end
    return closed_artifact
end
