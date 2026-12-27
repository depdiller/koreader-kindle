local SQLite = {}

-- Preserve both the outcome and the reason returned by a card operation.
-- A failed close after COMMIT must not turn a successful save into a retry.
function SQLite.withConnection(open, path, mode, action, onCloseError)
    local opened, conn = pcall(open, path, mode)
    if not opened then return nil, conn end
    local ok, result, detail = pcall(action, conn)
    if not ok and mode == "rw" then pcall(conn.exec, conn, "ROLLBACK") end
    local closed, err = pcall(conn.close, conn)
    if not closed and onCloseError then onCloseError(err) end
    if not ok then return nil, result end
    return result, detail
end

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

function SQLite.inTransaction(open, db_location, action)
    local conn
    local started = false
    local ok, result = pcall(function()
        conn = open(db_location, "rw")
        conn:exec("BEGIN IMMEDIATE")
        started = true
        local outcome = action(conn)
        conn:exec("COMMIT")
        return outcome
    end)
    local cleanup_problem
    if conn then
        if started and not ok then
            local rolled_back, problem = pcall(conn.exec, conn, "ROLLBACK")
            if not rolled_back then cleanup_problem = problem end
        end
        local closed, problem = pcall(conn.close, conn)
        if not closed then
            cleanup_problem = cleanup_problem and (tostring(cleanup_problem) .. "; " .. tostring(problem)) or problem
        end
    end
    if not ok then return nil, result, cleanup_problem end
    return result, nil, cleanup_problem
end

return SQLite
