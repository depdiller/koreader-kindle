local Rows = dofile("addons/modules/kindlehf/ui/action-rows.lua")

assert(Rows.touchTarget(160) == 61)
assert(Rows.touchTarget(300) == 114)
assert(Rows.touchTarget(300, 8.5) == 101)

assert(Rows.columnWidth(24, 3, 1, 1) == 7)
assert(Rows.columnWidth(24, 3, 2, 1) == 7)
assert(Rows.columnWidth(24, 3, 3, 1) == 8)
assert(Rows.columnWidth(24, 1, 1, 1) == 24)

local cells = {
    { width = 6, height = 5 },
    { width = 5, height = 7, compact = true },
    { width = 6, height = 4 },
}
local widths, height = Rows.fit(cells, 26, 2)
assert(table.concat(widths, ",") == "8,5,9" and height == 7)
widths = Rows.fit(cells, 21, 2)
assert(table.concat(widths, ",") == "6,5,6")
assert(Rows.fit(cells, 20, 2) == nil)
assert(cells[1].width == 6 and cells[3].height == 4, "Fitting mutated its inputs")

widths, height = Rows.fit({ cells[2] }, 26, 2)
assert(#widths == 1 and widths[1] == 5 and height == 7)
widths, height = Rows.fit({}, 26, 2)
assert(#widths == 0 and height == 0)

local width, columns = Rows.iconShape(5, 6, 30, 2)
assert(width == 22 and columns == 3, "Balance 5 icons into rows of 3 and 2")
width, columns = Rows.iconShape(3, 6, 21, 2)
assert(width == 14 and columns == 2, "Wrap one pixel below the three-column threshold")
width, columns = Rows.iconShape(3, 6, 22, 2)
assert(width == 22 and columns == 3)
width, columns = Rows.iconShape(3, 6, 5, 2)
assert(width == 6 and columns == 1, "Keep one column below the minimum width")
width, columns = Rows.iconShape(0, 6, 22, 2)
assert(width == 0 and columns == 0)

local function checkToolbar()
    -- Widths 6,5,6 and two 2px separators use exactly 21 pixels.
    local cases = {
        { 20, { "13,5", "20" }, { 7, 4 } },
        { 21, { "6,5,6" }, { 7 } },
        { 22, { "6,5,7" }, { 7 } },
        { 26, { "8,5,9" }, { 7 } },
    }
    for _, case in ipairs(cases) do
        local plans = Rows.toolbarRows(cells, case[1], 2)
        assert(#plans == #case[2])
        for i, plan in ipairs(plans) do
            assert(plan.count == #plan.widths and plan.height == case[3][i])
            assert(table.concat(plan.widths, ",") == case[2][i])
        end
    end
    local small = Rows.toolbarRows(cells, 5, 2)
    assert(#small == 3 and small[1].count == 1 and not small[1].widths)
    assert(small[1].height == 5 and small[3].height == 4)
    assert(small[2].widths[1] == 5 and not small[3].widths)
    assert(#Rows.toolbarRows({}, 0, 2) == 0 and cells[1].width == 6 and cells[3].height == 4)
end

local function checkSelection()
    local labels = { { width = 6 }, { width = 9 } }
    -- Pairing requires two equal slots for the widest label, not just 6+9+2.
    local plans, inner = Rows.selectionRows(labels, 7, 19, 2)
    assert(#plans == 2 and inner == 9 and plans[1].widths[1] == 9 and not plans[2].wrap)
    plans, inner = Rows.selectionRows(labels, 7, 20, 2)
    assert(#plans == 1 and inner == 20 and table.concat(plans[1].widths, ",") == "9,9")
    plans, inner = Rows.selectionRows(labels, 21, 21, 2)
    assert(inner == 21 and table.concat(plans[1].widths, ",") == "9,10")

    -- A later singleton widens the earlier pair. Forced breaks isolate both neighbours.
    plans, inner = Rows.selectionRows({
        labels[1], labels[2], { width = 23, multiline = true },
        { width = 4 }, { width = 5, multiline = true }, { width = 4 },
    }, 7, 24, 2)
    assert(inner == 23 and #plans == 5 and table.concat(plans[1].widths, ",") == "10,11")
    assert(plans[2].wrap and not plans[3].wrap and plans[4].wrap and not plans[5].wrap)
    plans, inner = Rows.selectionRows({ { width = 22 }, { width = 22, icon = true } }, 7, 21, 2)
    assert(inner == 21 and plans[1].wrap and not plans[2].wrap)
    plans, inner = Rows.selectionRows({}, 7, 5, 2)
    assert(#plans == 0 and inner == 7 and labels[1].width == 6 and labels[2].width == 9)
end

checkToolbar()
checkSelection()
print("Action row allocation passed")
