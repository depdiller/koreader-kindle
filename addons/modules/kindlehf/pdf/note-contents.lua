local ffi = require("ffi")
require("ffi/mupdf_h")

ffi.cdef[[
typedef struct kindlehf_note_transaction kindlehf_note_transaction;
typedef struct {
    int page;
    int type;
    int count;
    const fz_quad *quads;
} kindlehf_note_target;
kindlehf_note_transaction *kindlehf_note_begin_v1(
    fz_context *ctx, fz_document *document, int count, const kindlehf_note_target *targets);
int kindlehf_note_update_v1(kindlehf_note_transaction *transaction, int index, const char *text);
int kindlehf_note_restore_v1(kindlehf_note_transaction *transaction);
int kindlehf_note_commit_v1(kindlehf_note_transaction *transaction);
void kindlehf_note_drop_v1(kindlehf_note_transaction *transaction);
]]

local W = ffi.loadlib("wrap-mupdf")
local NoteContents = {}

local function nativeProblem(document, explanation)
    local detail = ffi.string(W.mupdf_error_message(document.ctx))
    return detail ~= "" and explanation .. ": " .. detail or explanation
end

local function begin(document, placements)
    local targets = ffi.new("kindlehf_note_target[?]", #placements)
    for i, placement in ipairs(placements) do
        targets[i - 1].page = placement.page
        targets[i - 1].type = placement.type
        targets[i - 1].count = placement.count
        targets[i - 1].quads = placement.quads
    end
    -- placements owns the quad arrays. The native call consumes them before returning.
    return W.kindlehf_note_begin_v1(document.ctx, document.doc, #placements, targets)
end

local function apply(document, transaction, placements, text, writePlacement, beforeCommit)
    local function update(index, value)
        if W.kindlehf_note_update_v1(transaction, index - 1, value) == 0 then
            error(nativeProblem(document, "Could not write PDF note markup"), 0)
        end
    end
    for index = 1, #placements do
        writePlacement(update, index, text)
    end
    -- Commit makes rollback unavailable. Invalidate tiles while we
    -- can still restore every page. An extra invalidation on rollback is safe.
    if beforeCommit then beforeCommit() end
    if W.kindlehf_note_commit_v1(transaction) == 0 then
        error("Could not commit PDF note markup", 0)
    end
end

function NoteContents.write(document, placements, text, writePlacement, beforeCommit)
    if document.ctx == nil or document.doc == nil then
        return nil, "PDF document is closed"
    end
    if type(text) ~= "string" or text:find("\0", 1, true) then
        return nil, "Invalid PDF note text"
    end
    local transaction = begin(document, placements)
    if transaction == nil then
        return nil, nativeProblem(document, "Could not locate PDF note markup")
    end

    -- Synchronous callbacks. The document owns the MuPDF context until drop.
    local ok, problem = pcall(apply, document, transaction, placements, text, writePlacement, beforeCommit)
    local restored = ok or W.kindlehf_note_restore_v1(transaction) ~= 0
    W.kindlehf_note_drop_v1(transaction)
    assert(document.ctx ~= nil, "PDF document closed during a note write")
    return ok, problem, restored
end

return NoteContents
