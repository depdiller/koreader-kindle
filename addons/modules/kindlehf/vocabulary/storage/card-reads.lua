-- Every query opens its own read-only connection. The validator belongs to that connection.
local cardQuery = [[
    SELECT vocabulary.id, vocabulary.word, vocabulary.note, vocabulary.source, title.name,
        vocabulary.prev_context, vocabulary.next_context, vocabulary.highlight, vocabulary.due_time,
        vocabulary.definition_kind, vocabulary.definition_word, vocabulary.create_time
    FROM vocabulary LEFT JOIN title ON title_id = title.id
]]

local function cardFromRow(row)
    if not row then return false end
    return {
        id = row[1], word = row[2], note = row[3], source = row[4], book_title = row[5],
        prev_context = row[6], next_context = row[7], highlight = row[8], due_time = tonumber(row[9]),
        definition_kind = row[10], definition_word = row[11], create_time = tonumber(row[12]),
    }
end

local function newerFirst(a, b)
    local a_time, b_time = a.create_time or -math.huge, b.create_time or -math.huge
    if a_time == b_time then return a.id < b.id end
    return a_time > b_time
end

local function matchingSpellings(conn, word, folded, foldWord)
    -- Scan only the word index. Load full definitions only for matching spellings.
    local match = {}
    local stmt = conn:prepare("SELECT DISTINCT word FROM vocabulary")
    for row in stmt:rows() do
        if row[1] ~= word and foldWord(row[1]) == folded then match[#match + 1] = row[1] end
    end
    stmt:close()
    return match
end

return function(runStatement, withDatabase, nonblank, readSource, foldWord)
    local function readCardById(conn, id)
        return cardFromRow(runStatement(conn, cardQuery .. " WHERE vocabulary.id = ?", id))
    end

    local function isComplete(card)
        return card and nonblank(card.note) and readSource(card.source) ~= nil
    end

    local function readCards(conn, word, cards)
        local stmt = conn:prepare(cardQuery .. " WHERE vocabulary.word = ? ORDER BY create_time DESC, vocabulary.id")
        stmt:bind(word)
        for row in stmt:rows() do
            local card = cardFromRow(row)
            if isComplete(card) then cards[#cards + 1] = card end
        end
        stmt:close()
    end

    local function getCards(word)
        if not nonblank(word) then return {} end
        return withDatabase("ro", function(conn)
            local cards = {}
            readCards(conn, word, cards)
            if #cards > 0 then return cards end
            local folded = foldWord(word)
            if not folded then return cards end

            local match = matchingSpellings(conn, word, folded, foldWord)
            for _, spelling in ipairs(match) do readCards(conn, spelling, cards) end
            if #match > 1 then table.sort(cards, newerFirst) end
            return cards
        end)
    end

    local function getCard(word)
        local cards, err = getCards(word)
        if not cards then return nil, err end
        return cards[1] or false
    end

    local function getCardById(id)
        if not nonblank(id) then return false end
        return withDatabase("ro", function(conn)
            local card = readCardById(conn, id)
            return isComplete(card) and card or false
        end)
    end

    local function hasWord(word)
        local card, err = getCard(word)
        if card == nil then return nil, err end
        return card ~= false
    end

    local source_validator_registered = false
    local function completeCardCondition(conn)
        -- KindleHF SQLite is built without JSON functions.
        conn:setscalar("vocab_has_source", function(source) return readSource(source) and 1 or 0 end)
        if not source_validator_registered then
            -- setscalar disables JIT on sqlite3_step's wrapper. Discard older traces that inlined it.
            jit.flush()
            source_validator_registered = true
        end
        return "length(trim(vocabulary.note, char(9,10,11,12,13,32,160))) > 0 AND vocab_has_source(vocabulary.source) = 1"
    end

    return {
        getCards = getCards,
        getCard = getCard,
        getCardById = getCardById,
        hasWord = hasWord,
        completeCardCondition = completeCardCondition,
        readCardById = readCardById,
        isComplete = isComplete,
    }
end
