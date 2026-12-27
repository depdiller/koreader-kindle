local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local dismissSearchReturnButton

--- Show a floating "Back to X-Ray" button overlay.
--- Appears after navigateAndSearch closes the browser for document text search.
--- Tap: reopens the X-Ray browser at the distribution view.
--- Hold: dismisses the button without navigating.
--- Uses toast=true so events propagate to widgets below (search dialog stays interactive).
local function showSearchReturnButton(browser, return_state)
    dismissSearchReturnButton(browser)

    -- Lazy requires (avoid top-level to prevent init-order issues)
    local Button = require("ui/widget/button")
    local Size = require("ui/size")

    local document = return_state.ui and return_state.ui.document
    local margin = Screen:scaleBySize(12)
    local opening, file = browser._opening, document and document.file
    local btn
    btn = Button:new{
        text = _("← X-Ray"),
        radius = Size.radius.button,
        callback = function()
            if browser._search_return_overlay ~= btn then return end
            -- Dismiss overlay synchronously (safe: just removes current toast from stack)
            dismissSearchReturnButton(browser)
            -- Schedule heavy work for next event loop to avoid modifying
            -- the window stack during UIManager's toast event dispatch phase
            UIManager:nextTick(function()
                local ui = return_state.ui
                if browser._opening ~= opening or browser.ui ~= ui or not document
                        or not rawequal(ui.document, document) or document.file ~= file
                        or not browser.metadata or browser.metadata.plugin ~= return_state.plugin_ref then return end
                -- Close KOReader's search dialog(s) if still open
                if ui and ui.search then
                    if ui.search.input_dialog and UIManager:isWidgetShown(ui.search.input_dialog) then
                        UIManager:close(ui.search.input_dialog)
                    end
                    if ui.search.search_dialog then
                        ui.search.search_dialog:onClose()
                    end
                end
                -- Reopen X-Ray browser via plugin reference
                local plugin = return_state.plugin_ref
                if plugin then
                    local ActionCache = require("koassistant_action_cache")
                    local book_file = ui and ui.document and ui.document.file
                    if book_file then
                        local scope = return_state.scope
                        local cache_key = (scope and scope.cache_key) or "_xray_cache"
                        local cached = ActionCache.get(book_file, cache_key)
                        if cached then
                            local name = "X-Ray"
                            if scope and scope.label then
                                name = T(_("Section X-Ray: %1"), scope.label)
                            end
                            plugin:showCacheViewer({
                                name = name,
                                key = cache_key,
                                data = cached,
                                skip_stale_popup = true,
                                navigate_to = {
                                    category_key = return_state.category_key,
                                    item_name = return_state.item_name,
                                    open_distribution = true,
                                },
                            })
                        end
                    end
                end
            end)
        end,
        hold_callback = function()
            if browser._search_return_overlay ~= btn then return end
            -- Long-press dismisses the button without navigating back
            dismissSearchReturnButton(browser)
        end,
    }

    -- toast = true: UIManager dispatches events to toasts in a separate phase and
    -- always propagates them to widgets below, so this overlay won't block the search dialog.
    btn.toast = true

    -- Position at top-center (avoids keyboard overlap at bottom)
    local btn_width = btn:getSize().w
    local pos_x = math.floor((Screen:getWidth() - btn_width) / 2)
    local pos_y = margin

    browser._search_return_overlay = btn
    UIManager:show(btn, "partial", nil, pos_x, pos_y)

    -- Auto-dismiss when the search dialog is closed.
    -- Polls UIManager's widget stack: stays alive while either the search results
    -- dialog (search_dialog) or expanded input dialog (input_dialog) is showing.
    local function pollSearchActive()
        if browser._search_return_overlay ~= btn then return end
        local search = return_state.ui and return_state.ui.search
        if not search then
            dismissSearchReturnButton(browser)
            return
        end
        if (search.search_dialog and UIManager:isWidgetShown(search.search_dialog))
                or (search.input_dialog and UIManager:isWidgetShown(search.input_dialog)) then
            UIManager:scheduleIn(0.5, pollSearchActive)
        else
            dismissSearchReturnButton(browser)
        end
    end
    UIManager:scheduleIn(0.5, pollSearchActive)
end

--- Dismiss the floating "Back to X-Ray" button if visible
dismissSearchReturnButton = function(browser)
    if browser._search_return_overlay then
        UIManager:close(browser._search_return_overlay)
        browser._search_return_overlay = nil
    end
end

return { show = showSearchReturnButton, dismiss = dismissSearchReturnButton }
