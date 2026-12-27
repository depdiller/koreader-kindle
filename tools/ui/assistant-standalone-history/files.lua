local lfs = ...

local function write(path, text)
    local file = assert(io.open(path, "wb"))
    assert(file:write(text))
    assert(file:close())
end

local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = assert(file:read("*a"))
    assert(file:close())
    return text
end

local function listFiles(directory)
    local files = {}
    for name in lfs.dir(directory) do
        if name ~= "." and name ~= ".." then files[#files + 1] = name end
    end
    table.sort(files)
    return table.concat(files, ",")
end

return write, read, listFiles
