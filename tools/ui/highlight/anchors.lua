local Size = require("ui/size")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Device = require("device")
local screen = Device.screen

return function(controls, menu)
    local reader, repaint, gesture, tap = controls.reader, controls.repaint, controls.gesture, controls.tap
    local tapButton, selectionSideMargin = controls.tapButton, controls.selectionSideMargin
    local checkBounds, checkNextTo = controls.checkBounds, controls.checkNextTo
    local coveredSelection, checkClear = controls.coveredSelection, controls.checkClear
    local checkTargets, measureSelection = controls.checkTargets, controls.measureSelection
    local checkSubmenu = controls.checkSubmenu

    local function checkTightAnchor()
        local layout = require("kindle_action_layout")
        local padding = Size.padding.small
        local allowance = Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
        local box = { w = 54, h = 47 }
        local clearance = layout.frameClearance()
        local parent = { x = 0, y = box.h + padding + math.max(10, clearance), w = 94, h = allowance + 45 }
        local trigger = { x = 18, y = parent.y + allowance + 1, w = 22, h = 25 }
        local viewport = { x = 0, y = 0, w = parent.w, h = parent.y + parent.h + padding + 3 }
        local position, overlap, attached = layout.anchor(box, trigger, { parents = { parent }, viewport = viewport })
        assert(attached and overlap == 0 and position.y + box.h < parent.y,
            "Popup lost its trigger when the normal gap above the parent was too wide")
        position, overlap, attached = layout.anchor(box, trigger, {
            parents = { parent }, viewport = viewport, frames = { parent },
        })
        assert(attached and overlap == 0 and position.y + box.h <= parent.y - clearance,
            ("A tight anchor must leave a %d px gap between frames (got %d, overlap %d)")
                :format(clearance, parent.y - position.y - box.h, overlap))
    end

    local function checkAnchoredBackdrop()
        local Blitbuffer = require("ffi/blitbuffer")
        local ButtonDialog = require("ui/widget/buttondialog")
        local Widget = require("ui/widget/widget")
        local layout = require("kindle_action_layout")
        local frame = Geom:new{ x = 20, y = 20, w = 100, h = 75 }
        local parent = Widget:new{
            paintTo = function(_, bb)
                bb:fill(Blitbuffer.COLOR_BLACK)
            end,
        }
        local menu = ButtonDialog:new{ buttons = { { { text = "Dismiss" } } }, width = frame.w + 10 }
        layout.attach(menu, frame, { frames = { frame }, viewport = frame })
        assert(menu.covers_fullscreen, "An impossible anchor must use a separate surface")
        UIManager:show(parent)
        UIManager:forceRePaint()
        local function corner()
            return screen.bb:getPixel(0, 0):getColor8().a
        end
        local before = corner()
        repaint("anchor-backdrop-open", function() UIManager:show(menu) end)
        assert(corner() ~= before and UIManager:isWidgetShown(parent), "The menu did not cover existing frames")
        repaint("anchor-backdrop-close", function() tap(1, 1) end)
        assert(not UIManager:isWidgetShown(menu) and corner() == before, "Closing the menu did not restore its owner")
        UIManager:close(parent)
    end

    local function checkAnchorEdges(highlight)
        local w, h = screen:getWidth(), screen:getHeight()
        local x_left, x_right = 7, w - 61
        local y_top, y_mid, y_bottom = 10, math.floor(h * 0.5), h - 38
        local function edge(x, y)
            return Geom:new{ x = x, y = y, w = 54, h = 27 }
        end
        local cases = {
            { "top-left", { edge(x_left, y_top) } },
            { "top-right", { edge(x_right, y_top) } },
            { "left", { edge(x_left, y_mid) } },
            { "right", { edge(x_right, y_mid) } },
            { "bottom-left", { edge(x_left, y_bottom) } },
            { "bottom-right", { edge(x_right, y_bottom) } },
            { "tall-left", { Geom:new{ x = 10, y = 10, w = 65, h = h - 20 } } },
            { "split", { Geom:new{ x = 0, y = 0, w = w, h = 30 },
                Geom:new{ x = 0, y = h - 15, w = w, h = 15 } } },
        }
        for _, spec in ipairs(cases) do
            local name, rects = spec[1], spec[2]
            local selection = { text = "Reader", sboxes = rects }
            highlight.selected_text = selection
            -- Paint the same screen-space rectangles used by the anchor in the e-reader view.
            reader.view.highlight.temp[highlight.hold_pos and highlight.hold_pos.page or 1] = rects
            repaint(name .. "-panel", function() highlight:onShowHighlightMenu() end)
            local panel = assert(highlight.highlight_dialog)
            local main = panel:getContentSize():copy()
            checkBounds(main, name .. " panel")
            local margin = selectionSideMargin()
            if name == "left" then
                assert(main.x == margin, "Selection near the left should use the left margin")
            elseif name == "right" then
                assert(w - main.x - main.w == margin, "Selection near the right should use the right margin")
            end
            local ai = panel:getButtonById("highlight_ai").dimen:copy()
            repaint(name .. "-ai", function() tapButton(ai) end)
            local popup = checkSubmenu(panel, selection, name .. " submenu")
            local box = measureSelection(selection, popup, "highlight-edge-" .. name, ai)
            checkNextTo(box, ai, name .. " submenu")
            assert(coveredSelection(box, rects) == 0, name .. " popup covers the selected text")
            local current = panel:getContentSize()
            assert(main.x == current.x and main.y == current.y, name .. " main panel moved")
            if #rects == 1 then
                assert(coveredSelection(main, rects) == 0, name .. " panel covers the selected text")
            end
            repaint(name .. "-dismiss", function() tapButton(ai) end, true)
            assert(UIManager:getTopmostVisibleWidget() == panel and highlight.selected_text == selection)
            UIManager:close(panel)
        end
        reader.view.highlight.temp = {}
        repaint("edges-cleanup")
    end

    local function checkRightWord(highlight)
        local w, h = screen:getWidth(), screen:getHeight()
        local position
        for x = w - 12, math.floor(w * 0.88), -4 do
            for y = math.floor(h * 0.45), math.floor(h * 0.55), 4 do
                local probe = Geom:new{ x = x, y = y }
                local page = reader.view:screenToPageTransform(probe)
                local word = page and reader.document:getWordFromPosition(page, true)
                local bounds = word and word.sbox
                if bounds and bounds.x <= x and bounds.x + bounds.w >= x
                    and bounds.y <= y and bounds.y + bounds.h >= y then
                    position = probe
                    break
                end
            end
            if position then break end
        end
        assert(position, "Could not locate a real word near the right screen edge")
        gesture("hold", position)
        local selection = assert(highlight.selected_text)
        assert(selection.pos0 and selection.pos1 and selection.sboxes[1].x + selection.sboxes[1].w >= w * 0.88)
        gesture("hold_release", position)
        local panel = assert(highlight.highlight_dialog)
        repaint("right-word-panel")
        local ai = panel:getButtonById("highlight_ai").dimen:copy()
        repaint("right-word-ai", function() tapButton(ai) end)
        local popup = checkSubmenu(panel, selection, "Right-edge word submenu")
        local box = measureSelection(selection, popup, "highlight-right-word", ai)
        checkNextTo(box, ai, "Right-edge word submenu")
        assert(coveredSelection(box, selection.sboxes) == 0, "Submenu covers the selected word")
        local grid = popup.buttontable.buttons_layout
        if #grid == 2 and #grid[1] == 2 and #grid[2] == 2 then
            for column = 1, 2 do
                assert(grid[1][column].dimen.x == grid[2][column].dimen.x
                    and grid[1][column].dimen.w == grid[2][column].dimen.w,
                    "Adaptive AI menu does not share column boundaries")
            end
        end
        checkTargets(popup)
        UIManager:close(panel)
        checkClear()
    end

    local highlight = reader.highlight
    checkTightAnchor()
    checkAnchoredBackdrop()
    checkAnchorEdges(highlight)
    if menu == "defaults" then
        checkRightWord(highlight)
    end
end
