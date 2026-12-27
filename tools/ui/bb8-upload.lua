-- The dummy SDL driver expands each BB8 update into RGBA in an interpreted
-- pixel loop. Keep the same physical viewport, independent of BB blits, and
-- send the same bytes to SDL. Reuse identical scanlines only within one update.
return function(screen)
    local sdl = package.loaded["ffi/framebuffer_SDL2_0"]
    if not sdl or screen._render ~= sdl._render or os.getenv("SDL_VIDEODRIVER") ~= "dummy"
            or os.getenv("EMULATE_BB_TYPE") ~= "BB8" then
        return function() end
    end
    local own_render = rawget(screen, "_render")
    local ffi = require("ffi")
    local BB = require("ffi/blitbuffer")
    local SDL = require("ffi/SDL2_0")
    local palette = {}
    for value = 0, 255 do
        palette[string.char(value)] = ffi.string(BB.Color8(value):getColorRGB32(), 4)
    end
    -- Exercise every shade, including embedded NULs, on a non-contiguous
    -- viewport. Use the original per-pixel conversion as the reference.
    local function expand(view, pw, ph)
        local rows, cache = {}, {}
        for row = 0, ph - 1 do
            local gray = ffi.string(view:getPixelP(0, row), pw)
            local rgba = cache[gray] or gray:gsub(".", palette)
            cache[gray] = rgba
            rows[row + 1] = rgba
        end
        return table.concat(rows)
    end
    local test = BB.new(263, 4, BB.TYPE_BB8)
    local sample = test:viewport(1, 1, 256, 3)
    local expected = {}
    for y = 0, 2 do
        for x = 0, 255 do
            local pixel = sample:getPixelP(x, y)
            pixel[0] = BB.Color8((x + y % 2) % 256)
            expected[#expected + 1] = ffi.string(pixel[0]:getColorRGB32(), 4)
        end
    end
    assert(expand(sample, 256, 3) == table.concat(expected), "BB8 upload changed SDL pixels")
    test:free()

    local render = screen._render
    function screen:_render(bb, x, y, w, h)
        if bb:getType() ~= BB.TYPE_BB8 then return render(self, bb, x, y, w, h) end
        local px, py, pw, ph = bb:getPhysicalRect(x, y, w, h)
        local view = bb:viewport(x, y, w, h)
        local rect = SDL.rect(px, py, pw, ph)
        SDL.SDL.SDL_UpdateTexture(SDL.texture, rect, expand(view, pw, ph), pw * 4)
        SDL.SDL.SDL_RenderClear(SDL.renderer)
        SDL.SDL.SDL_RenderCopy(SDL.renderer, SDL.texture, nil, nil)
        SDL.SDL.SDL_RenderPresent(SDL.renderer)
    end
    return function() screen._render = own_render end
end
