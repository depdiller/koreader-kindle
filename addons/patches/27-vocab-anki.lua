local logger = require("logger")
logger.info("Applying vocab anki patch")

local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local GestureRange = require("ui/gesturerange")
local CheckMark = require("ui/widget/checkmark")
local IconButton = require("ui/widget/iconbutton")
local Notification = require("ui/widget/notification")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local SQ3 = require("lua-ljsqlite3/init")
local DataStorage = require("datastorage")
local _ = require("gettext")
local T = require("ffi/util").template

local db_location = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"

local card_word_face = Font:getFace("tfont", 26)
local card_note_face = Font:getFace("cfont", 20)
local card_context_face = Font:getFace("cfont", 16)
local card_hint_face = Font:getFace("cfont", 16)
local card_book_face = Font:getFace("NotoSans-Italic.ttf", 12)
local card_info_face = Font:getFace("cfont", 14)
local empty_title_face = Font:getFace("x_smalltfont")
local empty_sub_face = Font:getFace("xx_smallinfofont")
local subtitle_color = Blitbuffer.COLOR_GRAY_6
local dim_color = Blitbuffer.COLOR_GRAY_3

local list_word_face = Font:getFace("cfont", 18)
local list_info_face = Font:getFace("cfont", 14)

local FLOAT_MARGIN = Screen:scaleBySize(16)
local TOP_OFFSET_RATIO = 0.06

local function formatTimeUntil(future_time)
    local diff = future_time - os.time()
    if diff <= 0 then return _("now") end
    if diff < 60 then return T(_("%1s"), diff) end
    if diff < 3600 then return T(_("%1m"), math.floor(diff / 60)) end
    if diff < 86400 then return T(_("%1h"), math.floor(diff / 3600)) end
    return T(_("%1d"), math.ceil(diff / 86400))
end

local function getTotalCount()
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(db_location, "mode") ~= "file" then return 0 end
    local ok, conn = pcall(SQ3.open, db_location)
    if not ok then return 0 end
    local ok2, count = pcall(conn.rowexec, conn,
        "SELECT count(0) FROM vocabulary INNER JOIN title ON filter=true AND title_id=id")
    pcall(conn.close, conn)
    if not ok2 then return 0 end
    return tonumber(count) or 0
end

local function getNextDueTime()
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(db_location, "mode") ~= "file" then return nil end
    local ok, conn = pcall(SQ3.open, db_location)
    if not ok then return nil end
    local ok2, result = pcall(conn.rowexec, conn,
        "SELECT MIN(due_time) FROM vocabulary INNER JOIN title ON filter=true AND title_id=id WHERE due_time > " .. os.time())
    pcall(conn.close, conn)
    if not ok2 or not result then return nil end
    return tonumber(result)
end

local function getDueItems()
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(db_location, "mode") ~= "file" then return {} end
    local ok, conn = pcall(SQ3.open, db_location)
    if not ok then return {} end
    local sql = [[SELECT vocabulary.*, title.name as book_title FROM vocabulary
                  INNER JOIN title ON title_id = title.id AND filter = true
                  WHERE due_time <= ]] .. os.time() .. " ORDER BY due_time ASC;"
    local ok2, results = pcall(conn.exec, conn, sql)
    pcall(conn.close, conn)
    if not ok2 or not results or not results.word then return {} end
    local items = {}
    for i = 1, #results.word do
        table.insert(items, {
            word = results.word[i],
            book_title = results.book_title[i],
            create_time = tonumber(results.create_time[i]),
            review_time = nil,
            due_time = tonumber(results.due_time[i]),
            review_count = tonumber(results.review_count[i]),
            streak_count = tonumber(results.streak_count[i]),
            prev_context = results.prev_context and results.prev_context[i],
            next_context = results.next_context and results.next_context[i],
            highlight = results.highlight and results.highlight[i],
            note = results.note and results.note[i],
        })
    end
    return items
end

local function getAllItems()
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(db_location, "mode") ~= "file" then return {} end
    local ok, conn = pcall(SQ3.open, db_location)
    if not ok then return {} end
    local sql = [[SELECT vocabulary.*, title.name as book_title FROM vocabulary
                  INNER JOIN title ON title_id = title.id AND filter = true
                  ORDER BY create_time DESC;]]
    local ok2, results = pcall(conn.exec, conn, sql)
    pcall(conn.close, conn)
    if not ok2 or not results or not results.word then return {} end
    local items = {}
    for i = 1, #results.word do
        table.insert(items, {
            word = results.word[i],
            book_title = results.book_title[i],
            create_time = tonumber(results.create_time[i]),
            review_time = nil,
            due_time = tonumber(results.due_time[i]),
            review_count = tonumber(results.review_count[i]),
            streak_count = tonumber(results.streak_count[i]),
            prev_context = results.prev_context and results.prev_context[i],
            next_context = results.next_context and results.next_context[i],
            highlight = results.highlight and results.highlight[i],
            note = results.note and results.note[i],
        })
    end
    return items
end

local function writeVocabulary(message, write)
    local conn
    local started = false
    local ok, err = pcall(function()
        conn = SQ3.open(db_location, "rw")
        conn:exec("BEGIN IMMEDIATE")
        started = true
        write(conn)
        conn:exec("COMMIT")
    end)
    if conn then
        if not ok and started then pcall(conn.exec, conn, "ROLLBACK") end
        local closed, close_err = pcall(conn.close, conn)
        if not closed then logger.warn("Vocab Anki: failed to close database", close_err) end
    end
    if not ok then
        logger.warn("Vocab Anki: database write failed", err)
        UIManager:show(Notification:new{ text = message })
    end
    return ok
end

local function deleteWords(words)
    return writeVocabulary(_("Unable to delete vocabulary."), function(conn)
        local stmt = conn:prepare("DELETE FROM vocabulary WHERE word = ?")
        for _, word in ipairs(words) do
            stmt:bind(word)
            stmt:step()
            stmt:clearbind():reset()
        end
        stmt:close()
    end)
end

local function saveReviews(DB, items, is_got)
    return writeVocabulary(_("Unable to save review progress."), function(conn)
        local stmt = conn:prepare([[
            UPDATE vocabulary
            SET review_count = ?, streak_count = ?, review_time = ?, due_time = ?
            WHERE word = ?
        ]])
        for _, item in ipairs(items) do
            -- The native scheduling method mutates its argument.
            local reviewed = {}
            for key, value in pairs(item) do reviewed[key] = value end
            DB:gotOrForgot(reviewed, is_got)
            stmt:bind(reviewed.review_count, reviewed.streak_count, reviewed.review_time, reviewed.due_time, reviewed.word)
            stmt:step()
            stmt:clearbind():reset()
            if tonumber(conn:rowexec("SELECT changes()")) ~= 1 then
                error("Vocabulary entry is no longer available")
            end
        end
        stmt:close()
    end)
end

local function resetProgress()
    return writeVocabulary(_("Unable to reset review progress."), function(conn)
        conn:exec(string.format("UPDATE vocabulary SET review_count = 0, streak_count = 0, due_time = %d", os.time()))
    end)
end

local function buildContextWidget(item, text_width)
    if not item.prev_context and not item.next_context then return nil end
    local prev_ctx = (item.prev_context or ""):gsub("\n", " ")
    local next_ctx = (item.next_context or ""):gsub("\n", " ")
    local highlighted = item.highlight or item.word
    local ctx = "..." .. prev_ctx .. "【" .. highlighted .. "】" .. next_ctx .. "..."
    return TextBoxWidget:new{
        text = ctx,
        face = card_context_face,
        width = text_width,
        alignment = "center",
        fgcolor = subtitle_color,
    }
end

local show_installed = false
userpatch.registerPatchPluginFunc("vocabbuilder", function()
    if show_installed then return end
    local DB = package.loaded["db"]
    if not DB then
        logger.warn("Vocab anki patch: DB not found")
        return
    end

    local patchVocabWidget

    show_installed = true
    local orig_uimanager_show = UIManager.show
    function UIManager:show(widget, ...)
        if widget and widget._populateItems and widget.vocabbuilder then
            local ok, err = pcall(patchVocabWidget, widget)
            if not ok then logger.warn("Vocab anki patch error:", err) end
        end
        return orig_uimanager_show(self, widget, ...)
    end

    patchVocabWidget = function(vbw)
        if not vbw or not vbw._populateItems then return end
        if vbw._anki_patched then return end
        vbw._anki_patched = true

        -- Floating window dimensions
        local border_w = Size.border.window
        local frame_w = Screen:getWidth() - FLOAT_MARGIN * 2
        local frame_h = Screen:getHeight() - FLOAT_MARGIN * 2
        -- Content area inside inner_frame (border_w on each side)
        local inner_w = frame_w - border_w * 2
        local inner_h = frame_h - border_w * 2
        vbw._float_w = inner_w
        vbw._float_h = inner_h
        vbw.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }

        local padding = Size.padding.large
        vbw.item_width = inner_w - 2 * padding

        -- Rebuild title bar with new width
        vbw.title_bar = TitleBar:new{
            width = inner_w,
            align = "center",
            title_face = Font:getFace("x_smalltfont"),
            bottom_line_color = Blitbuffer.COLOR_LIGHT_GRAY,
            with_bottom_line = true,
            bottom_line_h_padding = padding,
            left_icon = "appbar.menu",
            left_icon_tap_callback = function() vbw:onShowMenu() end,
            title = vbw.title,
            close_callback = function() vbw:onClose() end,
            show_parent = vbw,
        }

        -- Toggle button for switching between card/list view
        local DGENERIC_ICON_SIZE = G_defaults:readSetting("DGENERIC_ICON_SIZE")
        local toggle_icon_size = Screen:scaleBySize(DGENERIC_ICON_SIZE * 0.75)
        local tb_button_padding = Screen:scaleBySize(11)
        -- Shrink close button's leftward tap zone to avoid overlap
        if vbw.title_bar.right_button then
            vbw.title_bar.right_button.padding_left = tb_button_padding
            vbw.title_bar.right_button:update()
        end
        vbw._toggle_button = IconButton:new{
            icon = "appbar.pageview",
            width = toggle_icon_size,
            height = toggle_icon_size,
            padding = tb_button_padding,
            padding_right = toggle_icon_size + tb_button_padding * 2,
            overlap_align = "right",
            callback = function() vbw:_toggleViewMode() end,
            show_parent = vbw,
        }
        table.insert(vbw.title_bar, vbw._toggle_button)
        OverlapGroup.init(vbw.title_bar)

        -- Rebuild footer (temporarily set dimen to float size for width calculations)
        vbw.page_info = HorizontalGroup:new{}
        vbw.footer_left = nil
        local saved_dimen = vbw.dimen
        vbw.dimen = Geom:new{ w = inner_w, h = inner_h }
        vbw:refreshFooter()
        vbw.dimen = saved_dimen

        local bottom_line = LineWidget:new{
            dimen = Geom:new{ w = vbw.item_width, h = Size.line.thick },
            background = Blitbuffer.COLOR_LIGHT_GRAY,
        }
        local vertical_footer = VerticalGroup:new{
            bottom_line,
            vbw.page_info,
        }
        vbw.footer_height = vertical_footer:getSize().h

        local float_dimen = Geom:new{ w = inner_w, h = inner_h }
        local footer = BottomContainer:new{
            dimen = float_dimen:copy(),
            vertical_footer,
        }
        vbw._overlay_footer = footer
        vbw._overlay_footer_paintTo = footer.paintTo

        vbw.main_content = VerticalGroup:new{}

        -- Review state
        vbw.review_queue = nil
        vbw.review_index = 0
        vbw.review_revealed = false
        vbw.review_stats = { total = 0, correct = 0 }

        -- List view state
        vbw._view_mode = "list"
        vbw._list_page = 1
        vbw._list_items = nil
        vbw._list_selected = {}
        vbw._list_items_per_page = nil
        vbw._list_pages = 1

        -- Override _populateItems (dispatcher)
        function vbw:_populateItems()
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}

            if self._view_mode == "list" then
                local ok, err = pcall(self._populateListView, self)
                if not ok then
                    logger.warn("Vocab anki list view error:", err)
                    self._view_mode = "card"
                    self._toggle_button:setIcon("appbar.navigation")
                    self:_populateItems()
                end
                return
            end

            if not self.review_queue then
                local items = getDueItems()
                if #items == 0 then
                    self:_showEmptyState()
                    return
                end
                self.review_queue = items
                self.review_index = 1
                self.review_revealed = false
                self.review_stats = { total = #items, correct = 0 }
            end

            self:_renderCurrentCard()
        end

        -- Toggle between card and list view
        function vbw:_toggleViewMode()
            if self._view_mode == "list" then
                self._view_mode = "card"
                self._toggle_button:setIcon("appbar.navigation")
            else
                self._view_mode = "list"
                self._list_items = nil
                self._toggle_button:setIcon("appbar.pageview")
            end
            local ok, err = pcall(self._populateItems, self)
            if not ok then logger.warn("Vocab anki: toggle view error:", err) end
        end

        -- Override reloadItems
        function vbw:reloadItems()
            self.review_queue = nil
            self.review_index = 0
            self.review_revealed = false
            self.review_stats = { total = 0, correct = 0 }
            self._list_items = nil
            self._list_selected = {}
            self:_populateItems()
        end

        function vbw:_showOverlayFooter(visible)
            if not self._overlay_footer then return end
            if visible then
                self._overlay_footer.paintTo = self._overlay_footer_paintTo
            else
                self._overlay_footer.paintTo = function() end
            end
        end

        function vbw:_renderCurrentCard()
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}
            self:_showOverlayFooter(true)

            local item = self.review_queue and self.review_queue[self.review_index]
            if not item then
                self:_showReviewComplete()
                return
            end

            local content_h = self._float_h - self.title_bar:getHeight() - self.footer_height
            local content_w = self.item_width

            local ok, err
            if self.review_revealed then
                ok, err = pcall(self._buildCardBack, self, item, content_w, content_h, padding)
            else
                ok, err = pcall(self._buildCardFront, self, item, content_w, content_h, padding)
            end
            if not ok then
                logger.warn("Vocab anki: card render error:", err)
                self:advanceReview()
                return
            end

            -- Update footer
            if self.footer_left then self.footer_left:hide() end
            if self.footer_right then self.footer_right:hide() end
            if self.footer_first_up then self.footer_first_up:hide() end
            if self.footer_last_down then self.footer_last_down:hide() end
            if self.footer_page then
                self.footer_page:setText(
                    T(_("%1 of %2"), self.review_index, #self.review_queue),
                    self.footer_center_width
                )
                self.footer_page:disableWithoutDimming()
            end

            -- Update title
            local remaining = #self.review_queue - self.review_index + 1
            self.title_bar:setTitle(T(_("Review (%1 left)"), remaining), true)

            UIManager:setDirty(self, function()
                return "ui", self.dimen
            end)
        end

        function vbw:_buildCardFront(item, content_w, content_h, pad)
            local text_width = math.max(content_w - pad * 2, Screen:scaleBySize(100))
            local top_offset = math.floor(content_h * TOP_OFFSET_RATIO)

            local word_widget = TextWidget:new{
                text = item.word,
                face = card_word_face,
                bold = true,
                max_width = content_w - pad * 2,
            }
            local book_widget = TextWidget:new{
                text = item.book_title or "",
                face = card_book_face,
                fgcolor = subtitle_color,
                max_width = content_w - pad * 2,
            }

            local elements = VerticalGroup:new{ align = "center" }
            table.insert(elements, VerticalSpan:new{ width = top_offset })
            table.insert(elements, CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = word_widget:getSize().h },
                word_widget,
            })
            table.insert(elements, VerticalSpan:new{ width = pad })

            -- Context (same position as back card)
            local ctx_widget = buildContextWidget(item, text_width)
            if ctx_widget then
                table.insert(elements, CenterContainer:new{
                    dimen = Geom:new{ w = content_w, h = ctx_widget:getSize().h },
                    ctx_widget,
                })
                table.insert(elements, VerticalSpan:new{ width = pad })
            end

            table.insert(elements, CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = book_widget:getSize().h },
                book_widget,
            })

            -- Calculate used height, place hint near bottom
            local used_h = top_offset + word_widget:getSize().h + pad + book_widget:getSize().h + pad
            if ctx_widget then
                used_h = used_h + ctx_widget:getSize().h + pad
            end

            local hint_widget = TextWidget:new{
                text = _("Tap to reveal"),
                face = card_hint_face,
                fgcolor = dim_color,
            }
            local remaining_h = content_h - used_h - hint_widget:getSize().h - pad
            if remaining_h > pad * 2 then
                table.insert(elements, VerticalSpan:new{ width = math.floor(remaining_h * 0.6) })
            else
                table.insert(elements, VerticalSpan:new{ width = pad * 2 })
            end
            table.insert(elements, CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = hint_widget:getSize().h },
                hint_widget,
            })

            local tap_catcher = InputContainer:new{
                dimen = Geom:new{ w = content_w, h = content_h },
            }
            tap_catcher.ges_events = {
                Tap = { GestureRange:new{ ges = "tap", range = function() return tap_catcher.dimen end } },
            }
            tap_catcher.onTap = function()
                self.review_revealed = true
                self:_renderCurrentCard()
                return true
            end
            tap_catcher[1] = elements

            table.insert(self.main_content, tap_catcher)
        end

        function vbw:_buildCardBack(item, content_w, content_h, pad)
            local text_width = math.max(content_w - pad * 2, Screen:scaleBySize(100))
            local top_offset = math.floor(content_h * TOP_OFFSET_RATIO)

            -- Bottom buttons
            local button_width = math.floor(content_w * 0.38)
            local forgot_btn = Button:new{
                text = _("Forgot"),
                width = button_width,
                radius = Size.radius.button,
                padding_h = Size.padding.large,
                callback = function() self:reviewForgot() end,
            }
            local got_it_btn = Button:new{
                text = _("Got it"),
                width = button_width,
                radius = Size.radius.button,
                padding_h = Size.padding.large,
                callback = function() self:reviewGotIt() end,
            }
            local button_row = CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = forgot_btn:getSize().h },
                HorizontalGroup:new{
                    forgot_btn,
                    HorizontalSpan:new{ width = pad * 2 },
                    got_it_btn,
                },
            }

            local bottom_pad = pad * 3
            local buttons_h = forgot_btn:getSize().h + bottom_pad

            -- Top section: word + context + book (aligned with front)
            local word_widget = TextWidget:new{
                text = item.word,
                face = card_word_face,
                bold = true,
                max_width = content_w - pad * 2,
            }
            local book_widget = TextWidget:new{
                text = item.book_title or "",
                face = card_book_face,
                fgcolor = subtitle_color,
                max_width = content_w - pad * 2,
            }

            local top_elements = VerticalGroup:new{ align = "center" }
            table.insert(top_elements, VerticalSpan:new{ width = top_offset })
            table.insert(top_elements, CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = word_widget:getSize().h },
                word_widget,
            })
            table.insert(top_elements, VerticalSpan:new{ width = pad })

            local ctx_widget = buildContextWidget(item, text_width)
            local top_h = top_offset + word_widget:getSize().h + pad
            if ctx_widget then
                table.insert(top_elements, CenterContainer:new{
                    dimen = Geom:new{ w = content_w, h = ctx_widget:getSize().h },
                    ctx_widget,
                })
                table.insert(top_elements, VerticalSpan:new{ width = pad })
                top_h = top_h + ctx_widget:getSize().h + pad
            end

            table.insert(top_elements, CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = book_widget:getSize().h },
                book_widget,
            })
            top_h = top_h + book_widget:getSize().h

            local has_note = item.note and item.note ~= ""

            -- Info line
            local info_parts = {}
            if item.create_time then
                table.insert(info_parts, T(_("Added: %1"), os.date("%Y-%m-%d", item.create_time)))
            end
            if item.review_count and item.review_count > 0 then
                table.insert(info_parts, T(_("Reviews: %1"), item.review_count))
            end
            local info_widget
            local info_h = 0
            if #info_parts > 0 then
                info_widget = TextWidget:new{
                    text = table.concat(info_parts, "  ·  "),
                    face = card_info_face,
                    fgcolor = dim_color,
                }
                info_h = info_widget:getSize().h + pad
            end

            if has_note then
                -- Separator between question and answer
                table.insert(top_elements, VerticalSpan:new{ width = pad })
                local sep = LineWidget:new{
                    dimen = Geom:new{ w = math.floor(content_w * 0.6), h = Size.line.medium },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                }
                table.insert(top_elements, CenterContainer:new{
                    dimen = Geom:new{ w = content_w, h = sep:getSize().h },
                    sep,
                })
                table.insert(top_elements, VerticalSpan:new{ width = pad })
                top_h = top_h + pad + sep:getSize().h + pad

                -- Note section (limited height)
                local available_for_note = content_h - top_h - buttons_h - info_h - pad * 3
                if available_for_note > Screen:scaleBySize(30) then
                    local note_widget = TextBoxWidget:new{
                        text = item.note,
                        face = card_note_face,
                        width = text_width,
                        alignment = "center",
                        height = math.min(available_for_note, Screen:scaleBySize(200)),
                    }
                    local actual_h = math.min(note_widget:getSize().h, available_for_note)
                    table.insert(top_elements, CenterContainer:new{
                        dimen = Geom:new{ w = content_w, h = actual_h },
                        note_widget,
                    })
                    top_h = top_h + actual_h
                end
            end

            -- Bottom section: info + buttons (pinned to bottom together)
            local bottom_elements = VerticalGroup:new{ align = "center" }
            if info_widget then
                -- Thin separator before info
                local info_sep = LineWidget:new{
                    dimen = Geom:new{ w = math.floor(content_w * 0.3), h = Size.line.medium },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                }
                table.insert(bottom_elements, CenterContainer:new{
                    dimen = Geom:new{ w = content_w, h = info_sep:getSize().h },
                    info_sep,
                })
                table.insert(bottom_elements, VerticalSpan:new{ width = pad })
                table.insert(bottom_elements, CenterContainer:new{
                    dimen = Geom:new{ w = content_w, h = info_widget:getSize().h },
                    info_widget,
                })
                table.insert(bottom_elements, VerticalSpan:new{ width = pad })
            end
            table.insert(bottom_elements, button_row)
            table.insert(bottom_elements, VerticalSpan:new{ width = bottom_pad })

            table.insert(self.layout, { forgot_btn, got_it_btn })

            local bottom_total_h = buttons_h + info_h
            -- Compose: top content + spacer + bottom (info + buttons)
            local spacer_h = math.max(0, content_h - top_h - bottom_total_h)
            local full = VerticalGroup:new{ align = "center" }
            table.insert(full, top_elements)
            if spacer_h > 0 then
                table.insert(full, VerticalSpan:new{ width = spacer_h })
            end
            table.insert(full, bottom_elements)

            local tap_catcher = InputContainer:new{
                dimen = Geom:new{ w = content_w, h = content_h },
                ges_events = {},
            }
            tap_catcher[1] = full
            table.insert(self.main_content, tap_catcher)
        end

        function vbw:_reviewAnswer(is_got)
            local item = self.review_queue and self.review_queue[self.review_index]
            if not item or not saveReviews(DB, { item }, is_got) then return end
            if is_got then
                self.review_stats.correct = self.review_stats.correct + 1
            end
            self:advanceReview()
        end

        function vbw:reviewGotIt()
            self:_reviewAnswer(true)
        end

        function vbw:reviewForgot()
            self:_reviewAnswer(false)
        end

        function vbw:advanceReview()
            self.review_index = self.review_index + 1
            self.review_revealed = false
            if self.review_index > #self.review_queue then
                self:_showReviewComplete()
            else
                self:_renderCurrentCard()
            end
        end

        function vbw:deleteCurrentCard(expected_word)
            local item = self.review_queue and self.review_queue[self.review_index]
            if not item or (expected_word and item.word ~= expected_word) then return end
            if not deleteWords({ item.word }) then return end
            table.remove(self.review_queue, self.review_index)
            self.review_stats.total = math.max(self.review_stats.total - 1, 0)
            UIManager:show(Notification:new{ text = _("Word deleted.") })
            self.review_revealed = false
            local ok, err
            if #self.review_queue == 0 then
                self.review_queue = nil
                ok, err = pcall(self._showEmptyState, self)
            elseif self.review_index > #self.review_queue then
                ok, err = pcall(self._showReviewComplete, self)
            else
                ok, err = pcall(self._renderCurrentCard, self)
            end
            if not ok then logger.warn("Vocab anki: delete card render error:", err) end
        end

        function vbw:_showEmptyState()
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}
            self:_showOverlayFooter(true)

            local content_h = self._float_h - self.title_bar:getHeight() - self.footer_height
            local content_w = self.item_width

            local total = getTotalCount()
            local title_text
            local sub_text

            if total == 0 then
                title_text = _("No vocabulary items")
                sub_text = _("Words will appear here when you save them\nfrom dictionary or translator.")
            else
                title_text = _("No items due for review")
                local next_due = getNextDueTime()
                if next_due then
                    sub_text = T(_("Next review in %1\n%2 total items"), formatTimeUntil(next_due), total)
                else
                    sub_text = T(_("%1 total items"), total)
                end
            end

            local title_widget = TextWidget:new{
                text = title_text,
                face = empty_title_face,
                bold = true,
            }
            local sub_widget = TextBoxWidget:new{
                text = sub_text,
                face = empty_sub_face,
                width = math.max(content_w - padding * 2, Screen:scaleBySize(100)),
                alignment = "center",
                fgcolor = subtitle_color,
            }

            local elements = VerticalGroup:new{
                align = "center",
                VerticalSpan:new{ width = math.floor(content_h * 0.3) },
                CenterContainer:new{
                    dimen = Geom:new{ w = content_w, h = title_widget:getSize().h },
                    title_widget,
                },
                VerticalSpan:new{ width = padding * 2 },
                CenterContainer:new{
                    dimen = Geom:new{ w = content_w, h = sub_widget:getSize().h },
                    sub_widget,
                },
            }

            table.insert(self.main_content, elements)

            self.title_bar:setTitle(_("Vocabulary builder"), true)

            if self.footer_left then self.footer_left:hide() end
            if self.footer_right then self.footer_right:hide() end
            if self.footer_first_up then self.footer_first_up:hide() end
            if self.footer_last_down then self.footer_last_down:hide() end
            if self.footer_page then
                self.footer_page:setText("", self.footer_center_width)
            end

            UIManager:setDirty(self, function()
                return "ui", self.dimen
            end)
        end

        function vbw:_showReviewComplete()
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}
            self:_showOverlayFooter(true)

            self.review_queue = nil

            local content_h = self._float_h - self.title_bar:getHeight() - self.footer_height
            local content_w = self.item_width
            local text_width = math.max(content_w - padding * 2, Screen:scaleBySize(100))

            local done_widget = TextWidget:new{
                text = _("Review complete!"),
                face = card_word_face,
                bold = true,
            }

            local correct_pct = self.review_stats.total > 0
                and math.floor(self.review_stats.correct / self.review_stats.total * 100) or 0
            local stats_text = T(_("%1 words reviewed  ·  %2% correct"),
                self.review_stats.total, correct_pct)
            local stats_widget = TextWidget:new{
                text = stats_text,
                face = card_note_face,
                fgcolor = subtitle_color,
                max_width = text_width,
            }

            local elements = VerticalGroup:new{ align = "center" }
            table.insert(elements, VerticalSpan:new{ width = math.floor(content_h * 0.3) })
            table.insert(elements, CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = done_widget:getSize().h },
                done_widget,
            })
            table.insert(elements, VerticalSpan:new{ width = padding * 2 })
            table.insert(elements, CenterContainer:new{
                dimen = Geom:new{ w = content_w, h = stats_widget:getSize().h },
                stats_widget,
            })

            local next_due = getNextDueTime()
            if next_due then
                table.insert(elements, VerticalSpan:new{ width = padding })
                local next_widget = TextWidget:new{
                    text = T(_("Next review in %1"), formatTimeUntil(next_due)),
                    face = card_info_face,
                    fgcolor = dim_color,
                }
                table.insert(elements, CenterContainer:new{
                    dimen = Geom:new{ w = content_w, h = next_widget:getSize().h },
                    next_widget,
                })
            end

            table.insert(self.main_content, elements)

            self.title_bar:setTitle(_("Review complete"), true)

            if self.footer_left then self.footer_left:hide() end
            if self.footer_right then self.footer_right:hide() end
            if self.footer_first_up then self.footer_first_up:hide() end
            if self.footer_last_down then self.footer_last_down:hide() end
            if self.footer_page then
                self.footer_page:setText("", self.footer_center_width)
            end

            UIManager:setDirty(self, function()
                return "ui", self.dimen
            end)
        end

        -- ===== LIST VIEW =====

        function vbw:_setupListLayout()
            local total_h = self._float_h - self.title_bar:getHeight()
            local row_h = Screen:scaleBySize(56)
            local sep_h = Size.line.medium
            self._list_row_height = row_h
            self._list_sep_height = sep_h

            if not self._action_bar_h then
                local probe = Button:new{ text = "X", bordersize = 0, radius = 0, margin = 0 }
                self._action_btn_h = probe:getSize().h
                probe:free()
                local nav_probe = Button:new{ icon = "chevron.right", bordersize = 0, radius = 0, width = Screen:scaleBySize(30) }
                local ppi = Device:getDeviceScreenDPI() or Screen:getDPI()
                local target_px = math.ceil(9.6 * ppi / 25.4)
                self._nav_button_w = math.min(math.max(Screen:scaleBySize(40), target_px), math.floor(self.item_width / 5))
                self._nav_row_h = math.max(nav_probe:getSize().h, target_px)
                nav_probe:free()
                self._action_bar_h = self._action_btn_h + 2 * Size.line.medium + Size.padding.default + self._nav_row_h + Size.padding.default
            end
            local usable_h = total_h - self._action_bar_h
            self._list_items_per_page = math.max(1, math.floor(usable_h / (row_h + sep_h)))
            self._list_pages = math.max(1, math.ceil(#self._list_items / self._list_items_per_page))
            self._list_page = math.max(1, math.min(self._list_pages, self._list_page))
        end

        function vbw:_buildListItem(item, content_w)
            local is_selected = self._list_selected[item.word] == true
            local pad = Size.padding.default
            local row_h = self._list_row_height
            local list_self = self

            local checkmark = CheckMark:new{
                checked = is_selected,
                face = Font:getFace("smallinfofont"),
            }
            local cm_zone_w = Screen:scaleBySize(50)

            local word_max_w = content_w - cm_zone_w - pad * 2
            local word_widget = TextWidget:new{
                text = item.word,
                face = list_word_face,
                bold = true,
                max_width = word_max_w,
            }

            local info_parts = {}
            if item.book_title and item.book_title ~= "" then
                table.insert(info_parts, item.book_title)
            end
            if item.review_count and item.review_count > 0 then
                table.insert(info_parts, T(_("%1 reviews"), item.review_count))
            end
            local info_text = table.concat(info_parts, "  ·  ")
            local info_widget = TextWidget:new{
                text = info_text,
                face = list_info_face,
                fgcolor = subtitle_color,
                max_width = word_max_w,
            }

            local text_group = VerticalGroup:new{
                align = "left",
                word_widget,
                VerticalSpan:new{ width = Screen:scaleBySize(2) },
                info_widget,
            }
            local text_h = text_group:getSize().h
            local text_y = math.floor((row_h - text_h) / 2)

            -- Checkbox zone: separate InputContainer for reliable tap handling
            local cm_container = InputContainer:new{
                dimen = Geom:new{ w = cm_zone_w, h = row_h },
            }
            cm_container[1] = CenterContainer:new{
                dimen = Geom:new{ w = cm_zone_w, h = row_h },
                checkmark,
            }
            cm_container.ges_events = {
                Tap = { GestureRange:new{ ges = "tap", range = function() return cm_container.dimen end } },
                Hold = { GestureRange:new{ ges = "hold", range = function() return cm_container.dimen end } },
            }
            cm_container.onTap = function()
                list_self:_toggleListSelection(item)
                return true
            end
            cm_container.onHold = function()
                list_self:_toggleListSelection(item)
                return true
            end

            -- Text zone: separate InputContainer for card view
            local text_zone_w = content_w - cm_zone_w
            local text_container = InputContainer:new{
                dimen = Geom:new{ w = text_zone_w, h = row_h },
            }
            text_container[1] = FrameContainer:new{
                width = text_zone_w,
                height = row_h,
                padding = 0,
                padding_left = pad,
                padding_top = math.max(text_y, 0),
                bordersize = 0,
                text_group,
            }
            text_container.ges_events = {
                Tap = { GestureRange:new{ ges = "tap", range = function() return text_container.dimen end } },
                Hold = { GestureRange:new{ ges = "hold", range = function() return text_container.dimen end } },
            }
            text_container.onTap = function()
                list_self:_showSingleCard(item)
                return true
            end
            text_container.onHold = function()
                list_self:_toggleListSelection(item)
                return true
            end

            local row_bg = FrameContainer:new{
                width = content_w,
                height = row_h,
                padding = 0,
                bordersize = 0,
                background = is_selected and Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE,
                HorizontalGroup:new{
                    cm_container,
                    text_container,
                },
            }

            return row_bg
        end

        function vbw:_populateListView()
            if not self._list_items then
                self._list_items = getAllItems()
            end

            if #self._list_items == 0 then
                self:_showEmptyState()
                return
            end

            self:_setupListLayout()

            local content_w = self.item_width
            local idx_start = (self._list_page - 1) * self._list_items_per_page + 1
            local idx_end = math.min(idx_start + self._list_items_per_page - 1, #self._list_items)

            local center_w = self._float_w
            for idx = idx_start, idx_end do
                local item = self._list_items[idx]
                local row = self:_buildListItem(item, content_w)
                table.insert(self.main_content, CenterContainer:new{
                    dimen = Geom:new{ w = center_w, h = self._list_row_height },
                    row,
                })
                if idx < idx_end then
                    table.insert(self.main_content, CenterContainer:new{
                        dimen = Geom:new{ w = center_w, h = self._list_sep_height },
                        LineWidget:new{
                            dimen = Geom:new{ w = content_w, h = self._list_sep_height },
                            background = Blitbuffer.COLOR_LIGHT_GRAY,
                        },
                    })
                end
            end

            -- Filler to push action bar + nav to the bottom
            local n_rows = idx_end - idx_start + 1
            local rows_h = n_rows * self._list_row_height + math.max(0, n_rows - 1) * self._list_sep_height
            local total_content_h = self._float_h - self.title_bar:getHeight()
            local filler_h = math.max(0, total_content_h - rows_h - self._action_bar_h)
            if filler_h > 0 then
                table.insert(self.main_content, VerticalSpan:new{ width = filler_h })
            end

            -- Action bar
            local selected_count = 0
            for _ in pairs(self._list_selected) do selected_count = selected_count + 1 end

            local border_w = Size.line.medium
            local vsep_color = Blitbuffer.COLOR_DARK_GRAY
            if selected_count > 0 then
                local n_btns = 4
                local inner_w = content_w - 2 * border_w
                local sep_total = (n_btns - 1) * Size.line.medium
                local btn_w = math.floor((inner_w - sep_total) / n_btns)
                local btn_h = self._action_btn_h
                local got_btn = Button:new{
                    text = _("Got it"),
                    width = btn_w,
                    bordersize = 0, radius = 0, margin = 0,
                    callback = function() self:_batchGotOrForgot(true) end,
                }
                local forgot_btn = Button:new{
                    text = _("Forgot"),
                    width = btn_w,
                    bordersize = 0, radius = 0, margin = 0,
                    callback = function() self:_batchGotOrForgot(false) end,
                }
                local delete_btn = Button:new{
                    text = _("Delete"),
                    width = btn_w,
                    bordersize = 0, radius = 0, margin = 0,
                    callback = function() self:_deleteSelectedItems() end,
                }
                local desel_btn = Button:new{
                    text = _("Clear"),
                    width = btn_w,
                    bordersize = 0, radius = 0, margin = 0,
                    callback = function()
                        self._list_selected = {}
                        self:_populateItems()
                    end,
                }
                local vsep = function()
                    return LineWidget:new{
                        dimen = Geom:new{ w = Size.line.medium, h = btn_h },
                        background = vsep_color,
                    }
                end
                local action_frame = FrameContainer:new{
                    width = content_w,
                    padding = 0, margin = 0,
                    bordersize = border_w, radius = 0,
                    HorizontalGroup:new{ got_btn, vsep(), forgot_btn, vsep(), delete_btn, vsep(), desel_btn },
                }
                table.insert(self.main_content, CenterContainer:new{
                    dimen = Geom:new{ w = center_w, h = action_frame:getSize().h },
                    action_frame,
                })
                table.insert(self.layout, { got_btn, forgot_btn, delete_btn, desel_btn })
            else
                local sel_btn = Button:new{
                    text = _("Select all on page"),
                    width = content_w - 2 * border_w,
                    bordersize = 0, radius = 0, margin = 0,
                    callback = function()
                        if self._list_items then
                            local s = (self._list_page - 1) * self._list_items_per_page + 1
                            local e = math.min(s + self._list_items_per_page - 1, #self._list_items)
                            for i = s, e do
                                self._list_selected[self._list_items[i].word] = true
                            end
                            self:_populateItems()
                        end
                    end,
                }
                local action_frame = FrameContainer:new{
                    width = content_w,
                    padding = 0, margin = 0,
                    bordersize = border_w, radius = 0,
                    CenterContainer:new{
                        dimen = Geom:new{ w = content_w - 2 * border_w, h = sel_btn:getSize().h },
                        sel_btn,
                    },
                }
                table.insert(self.main_content, CenterContainer:new{
                    dimen = Geom:new{ w = center_w, h = action_frame:getSize().h },
                    action_frame,
                })
                table.insert(self.layout, { sel_btn })
            end

            -- Hide overlay footer entirely (line + buttons) so it doesn't overlap inline nav
            self:_showOverlayFooter(false)

            self.pages = self._list_pages
            self.show_page = self._list_page

            local nav_content
            if self._list_pages == 1 then
                nav_content = TextWidget:new{
                    text = T(_("%1 words"), #self._list_items),
                    face = Font:getFace("pgfont"),
                }
            else
                local nav_btn_w, nav_btn_h = self._nav_button_w, self._nav_row_h
                local nav_page_btn = Button:new{
                    text = T(_("Page %1 of %2"), self._list_page, self._list_pages),
                    bordersize = 0, radius = 0, margin = 0,
                    width = content_w - 4 * nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    text_font_face = "pgfont",
                    text_font_bold = false,
                    hold_input = {
                        title = _("Enter page number"),
                        input_type = "number",
                        hint_func = function()
                            return string.format("(1 - %s)", self._list_pages)
                        end,
                        callback = function(input)
                            local page = tonumber(input)
                            if page and page >= 1 and page <= self._list_pages then
                                self:goToPage(page)
                            end
                        end,
                        ok_text = _("Go to page"),
                    },
                    call_hold_input_on_tap = true,
                }
                local BD = require("ui/bidi")
                local chevron_left = "chevron.left"
                local chevron_right = "chevron.right"
                local chevron_first = "chevron.first"
                local chevron_last = "chevron.last"
                if BD.mirroredUILayout() then
                    chevron_left, chevron_right = chevron_right, chevron_left
                    chevron_first, chevron_last = chevron_last, chevron_first
                end
                local nav_first = Button:new{
                    icon = chevron_first,
                    width = nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    bordersize = 0, radius = 0,
                    enabled = self._list_page > 1,
                    callback = function() self:goToPage(1) end,
                }
                local nav_prev = Button:new{
                    icon = chevron_left,
                    width = nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    bordersize = 0, radius = 0,
                    callback = function() self:prevPage() end,
                }
                local nav_next = Button:new{
                    icon = chevron_right,
                    width = nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    bordersize = 0, radius = 0,
                    callback = function() self:nextPage() end,
                }
                local nav_last = Button:new{
                    icon = chevron_last,
                    width = nav_btn_w,
                    height = nav_btn_h, padding_v = 0,
                    bordersize = 0, radius = 0,
                    enabled = self._list_page < self._list_pages,
                    callback = function() self:goToPage(self._list_pages) end,
                }
                nav_content = HorizontalGroup:new{ nav_first, nav_prev, nav_page_btn, nav_next, nav_last }
            end
            local nav_row = CenterContainer:new{
                dimen = Geom:new{ w = center_w, h = self._nav_row_h },
                nav_content,
            }
            -- Spacing between action bar and page nav
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
            table.insert(self.main_content, nav_row)
            -- Bottom padding from frame border
            table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })

            -- Update title
            self.title_bar:setTitle(T(_("Vocabulary (%1)"), #self._list_items), true)

            UIManager:setDirty(self, function()
                return "ui", self.dimen
            end)
        end

        function vbw:_toggleListSelection(item)
            if self._list_selected[item.word] then
                self._list_selected[item.word] = nil
            else
                self._list_selected[item.word] = true
            end
            local ok, err = pcall(self._populateItems, self)
            if not ok then logger.warn("Vocab anki: toggle selection error:", err) end
        end

        function vbw:_deleteSelectedItems()
            local words = {}
            for word in pairs(self._list_selected) do table.insert(words, word) end
            if #words == 0 then return end
            UIManager:show(ConfirmBox:new{
                text = T(_("Delete %1 selected words?"), #words),
                ok_text = _("Delete"),
                ok_callback = function()
                    if not deleteWords(words) then return end
                    self._list_selected = {}
                    self._list_items = nil
                    self.review_queue = nil
                    local ok2, err2 = pcall(self._populateItems, self)
                    if not ok2 then logger.warn("Vocab anki: delete refresh error:", err2) end
                    UIManager:show(Notification:new{
                        text = T(_("%1 words deleted."), #words),
                    })
                end,
            })
        end

        function vbw:_batchGotOrForgot(isGot)
            local selected_items = {}
            if self._list_items then
                for _, item in ipairs(self._list_items) do
                    if self._list_selected[item.word] then
                        table.insert(selected_items, item)
                    end
                end
            end
            if #selected_items == 0 or not saveReviews(DB, selected_items, isGot) then return end
            self._list_selected = {}
            self._list_items = nil
            self.review_queue = nil
            local ok, err = pcall(self._populateItems, self)
            if not ok then logger.warn("Vocab anki: batch update refresh error:", err) end
            local label = isGot and _("Got it") or _("Forgot")
            UIManager:show(Notification:new{
                text = T(_("%1: %2 words"), label, #selected_items),
            })
        end

        function vbw:_showSingleCard(item)
            local parts = {}

            -- Context with highlighted word
            if item.prev_context or item.next_context then
                local prev_ctx = (item.prev_context or ""):gsub("\n", " ")
                local next_ctx = (item.next_context or ""):gsub("\n", " ")
                local highlighted = item.highlight or item.word
                table.insert(parts, "..." .. prev_ctx .. "\xE3\x80\x90" .. highlighted .. "\xE3\x80\x91" .. next_ctx .. "...")
            end

            -- Book title (italic style via parentheses)
            if item.book_title and item.book_title ~= "" then
                table.insert(parts, "— " .. item.book_title)
            end

            -- Note separated by blank line + header
            if item.note and item.note ~= "" then
                table.insert(parts, "\n━━━\n\n" .. item.note)
            end

            -- Info line separated by divider
            local info = {}
            if item.create_time then
                table.insert(info, os.date("%Y-%m-%d", item.create_time))
            end
            if item.review_count and item.review_count > 0 then
                table.insert(info, T(_("%1 reviews"), item.review_count))
            end
            if item.due_time then
                local now = os.time()
                if item.due_time <= now then
                    table.insert(info, _("due now"))
                else
                    table.insert(info, T(_("due in %1"), formatTimeUntil(item.due_time)))
                end
            end
            if #info > 0 then
                table.insert(parts, "\n───\n" .. table.concat(info, "  ·  "))
            end

            local body_text = table.concat(parts, "\n")

            local TextViewer = require("ui/widget/textviewer")
            local list_self = self
            local viewer
            viewer = TextViewer:new{
                title = item.word,
                title_face = card_word_face,
                text = body_text,
                width = math.floor(self._float_w * 0.85),
                height = math.floor(self._float_h * 0.7),
                justified = false,
                buttons_table = {
                    {
                        {
                            text = _("Delete"),
                            callback = function()
                                UIManager:show(ConfirmBox:new{
                                    text = T(_("Delete \"%1\" from vocabulary?"), item.word),
                                    ok_text = _("Delete"),
                                    ok_callback = function()
                                        if not deleteWords({ item.word }) then return end
                                        UIManager:close(viewer)
                                        list_self._list_items = nil
                                        list_self._list_selected[item.word] = nil
                                        list_self.review_queue = nil
                                        list_self:_populateItems()
                                        UIManager:show(Notification:new{ text = _("Word deleted.") })
                                    end,
                                })
                            end,
                        },
                        {
                            text = _("Close"),
                            callback = function()
                                UIManager:close(viewer)
                            end,
                        },
                    },
                },
            }
            UIManager:show(viewer)
        end

        -- Pagination overrides (mode-aware)
        local orig_nextPage = vbw.nextPage
        function vbw:nextPage()
            if self._view_mode == "list" then
                if self._list_pages > 1 then
                    self._list_selected = {}
                    self._list_page = self._list_page >= self._list_pages and 1 or self._list_page + 1
                    self:_populateItems()
                end
            elseif orig_nextPage then
                orig_nextPage(self)
            end
        end

        local orig_prevPage = vbw.prevPage
        function vbw:prevPage()
            if self._view_mode == "list" then
                if self._list_pages > 1 then
                    self._list_selected = {}
                    self._list_page = self._list_page <= 1 and self._list_pages or self._list_page - 1
                    self:_populateItems()
                end
            elseif orig_prevPage then
                orig_prevPage(self)
            end
        end

        local orig_goToPage = vbw.goToPage
        function vbw:goToPage(page)
            if self._view_mode == "list" then
                self._list_selected = {}
                self._list_page = math.max(1, math.min(page, self._list_pages))
                self:_populateItems()
            elseif orig_goToPage then
                orig_goToPage(self, page)
            end
        end

        -- Re-register Swipe gesture with current dimen
        vbw.ges_events.Swipe = {
            GestureRange:new{
                ges = "swipe",
                range = function() return vbw.dimen end,
            }
        }

        -- Swipe handling (mode-aware)
        local BD = require("ui/bidi")
        local orig_onSwipe = vbw.onSwipe
        function vbw:onSwipe(arg, ges_ev)
            local direction = BD.flipDirectionIfMirroredUILayout(ges_ev.direction)
            if direction == "northwest" or direction == "northeast"
                    or direction == "southwest" or direction == "southeast" then
                return orig_onSwipe(self, arg, ges_ev)
            end
            if self._view_mode == "list" then
                if direction == "west" then
                    self:nextPage()
                elseif direction == "east" then
                    self:prevPage()
                elseif direction == "south" then
                    self:onClose()
                end
                return true
            end
            if not self.review_queue then
                if direction == "south" then
                    self:onClose()
                    return true
                end
                if orig_onSwipe then return orig_onSwipe(self, arg, ges_ev) end
                return true
            end
            if direction == "west" and self.review_revealed then
                self:reviewGotIt()
            elseif direction == "east" and self.review_revealed then
                self:reviewForgot()
            elseif direction == "south" then
                self:onClose()
            elseif not self.review_revealed then
                self.review_revealed = true
                self:_renderCurrentCard()
            end
            return true
        end

        -- Close the window and refresh the exposed screen.
        local orig_onClose = vbw.onClose
        function vbw:onClose()
            self.review_queue = nil
            if orig_onClose then
                local ok, err = pcall(orig_onClose, self)
                if not ok then
                    logger.warn("Vocab anki: orig onClose error:", err)
                    pcall(UIManager.close, UIManager, self)
                end
            end
            UIManager:setDirty("all", function()
                return "ui", Geom:new{ w = Screen:getWidth(), h = Screen:getHeight(), x = 0, y = 0 }
            end)
        end

        -- Menu (mode-aware)
        function vbw:onShowMenu()
            local dialog
            local buttons = {}

            table.insert(buttons, {
                {
                    text = _("Filter books"),
                    callback = function()
                        UIManager:close(dialog)
                        self:onShowFilter()
                    end,
                },
            })

            if self.getSaveContextButton then
                table.insert(buttons, { self:getSaveContextButton(function() UIManager:close(dialog) end) })
            end

            if self.showSyncSettings then
                table.insert(buttons, {
                    {
                        id = "cloud_sync",
                        text = _("Cloud sync"),
                        callback = function()
                            self:showSyncSettings(function() UIManager:close(dialog) end)
                        end,
                    },
                })
            end

            if self._view_mode == "list" then
                table.insert(buttons, {
                    {
                        text = _("Select all"),
                        callback = function()
                            UIManager:close(dialog)
                            if self._list_items then
                                for _, it in ipairs(self._list_items) do
                                    self._list_selected[it.word] = true
                                end
                                self:_populateItems()
                            end
                        end,
                    },
                })
            else
                table.insert(buttons, {
                    {
                        text = _("Delete current word"),
                        callback = function()
                            UIManager:close(dialog)
                            local item = self.review_queue and self.review_queue[self.review_index]
                            if item then
                                UIManager:show(ConfirmBox:new{
                                    text = T(_("Delete \"%1\" from vocabulary?"), item.word),
                                    ok_text = _("Delete"),
                                    ok_callback = function()
                                        self:deleteCurrentCard(item.word)
                                    end,
                                })
                            end
                        end,
                    },
                })
            end

            table.insert(buttons, {
                {
                    text = _("Reset all progress"),
                    callback = function()
                        UIManager:close(dialog)
                        UIManager:show(ConfirmBox:new{
                            text = _("Reset progress of all words?"),
                            ok_text = _("Reset"),
                            ok_callback = function()
                                if resetProgress() then self:reloadItems() end
                            end,
                        })
                    end,
                },
            })

            dialog = ButtonDialog:new{
                title = _("Vocabulary builder"),
                title_face = Font:getFace("x_smalltfont"),
                buttons = buttons,
                dismissable = true,
            }
            UIManager:show(dialog)
        end

        -- Build floating window frame
        vbw:_populateItems()

        local main_group = VerticalGroup:new{
            vbw.title_bar,
            vbw.main_content,
        }
        vbw._main_group = main_group
        local content_with_footer = OverlapGroup:new{
            dimen = float_dimen:copy(),
            main_group,
            footer,
        }

        local inner_frame = FrameContainer:new{
            width = frame_w,
            height = frame_h,
            padding = 0,
            bordersize = border_w,
            radius = 0,
            background = Blitbuffer.COLOR_WHITE,
            content_with_footer,
        }

        local screen_dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }

        vbw[1] = CenterContainer:new{
            dimen = screen_dimen,
            inner_frame,
        }

        vbw.covers_fullscreen = true
    end

    logger.info("Vocab anki patch applied successfully")
end)

logger.info("Vocab anki patch loaded")
