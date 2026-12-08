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

print("Action row allocation passed")
