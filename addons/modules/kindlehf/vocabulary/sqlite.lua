local SQLite = {}

function SQLite.withStatement(conn, sql, action, ...)
    local stmt = conn:prepare(sql)
    local ok, result = pcall(action, stmt, ...)
    local closed, close_problem = pcall(stmt.close, stmt)
    if not ok then error(result, 0) end
    if not closed then error(close_problem, 0) end
    return result
end

local function bindAndStep(stmt, ...)
    stmt:bind(...)
    return stmt:step()
end

function SQLite.runStatement(conn, sql, ...)
    return SQLite.withStatement(conn, sql, bindAndStep, ...)
end

return SQLite
