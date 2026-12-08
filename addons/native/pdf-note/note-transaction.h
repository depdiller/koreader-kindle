#ifndef KINDLEHF_NOTE_TRANSACTION_H
#define KINDLEHF_NOTE_TRANSACTION_H

typedef struct kindlehf_note_transaction kindlehf_note_transaction;

typedef struct {
    int page;
    int type;
    int count;
    const fz_quad *quads;
} kindlehf_note_target;

#define KINDLEHF_NOTE_API __attribute__((visibility("default")))

/* Page numbers are one-based. The transaction copies all required state before it returns. */
KINDLEHF_NOTE_API kindlehf_note_transaction *kindlehf_note_begin_v1(
    fz_context *ctx, fz_document *document, int count, const kindlehf_note_target *targets);
KINDLEHF_NOTE_API int kindlehf_note_update_v1(kindlehf_note_transaction *transaction, int index, const char *text);
KINDLEHF_NOTE_API int kindlehf_note_restore_v1(kindlehf_note_transaction *transaction);
KINDLEHF_NOTE_API int kindlehf_note_commit_v1(kindlehf_note_transaction *transaction);
KINDLEHF_NOTE_API void kindlehf_note_drop_v1(kindlehf_note_transaction *transaction);

#endif
