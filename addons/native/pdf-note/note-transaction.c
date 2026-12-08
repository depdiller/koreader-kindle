#include <string.h>

#include "mupdf/fitz.h"
#include "mupdf/pdf.h"
#include "note-transaction.h"

typedef struct {
    int present;
    pdf_obj *value;
} note_entry;

typedef struct {
    pdf_page *page;
    pdf_annot *annotation;
    note_entry contents;
    note_entry rich_contents;
} note_snapshot;

struct kindlehf_note_transaction {
    fz_context *ctx;
    pdf_document *document;
    note_snapshot *snapshots;
    int count;
    int touched;
    int next;
    int finished;
};

static note_entry get_entry(fz_context *ctx, pdf_obj *dict, pdf_obj *name)
{
    int length = pdf_dict_len(ctx, dict);
    for (int i = 0; i < length; ++i) {
        if (pdf_name_eq(ctx, pdf_dict_get_key(ctx, dict, i), name))
            return (note_entry){1, pdf_dict_get_val(ctx, dict, i)};
    }
    return (note_entry){0, NULL};
}

static note_entry keep_entry(fz_context *ctx, pdf_obj *dict, pdf_obj *key)
{
    note_entry result = get_entry(ctx, dict, key);
    result.value = pdf_keep_obj(ctx, result.value);
    return result;
}

static void restore_entry(fz_context *ctx, pdf_obj *dict, pdf_obj *key, note_entry entry)
{
    if (entry.present)
        pdf_dict_put(ctx, dict, key, entry.value);
    else
        pdf_dict_del(ctx, dict, key);
    note_entry actual = get_entry(ctx, dict, key);
    if (actual.present != entry.present || actual.value != entry.value)
        fz_throw(ctx, FZ_ERROR_GENERIC, "Could not restore a saved PDF note field");
}

static int quad_equal(fz_quad a, fz_quad b)
{
    return a.ul.x == b.ul.x && a.ul.y == b.ul.y &&
           a.ur.x == b.ur.x && a.ur.y == b.ur.y &&
           a.ll.x == b.ll.x && a.ll.y == b.ll.y &&
           a.lr.x == b.lr.x && a.lr.y == b.lr.y;
}

static int target_matches(fz_context *ctx, pdf_annot *annot, const kindlehf_note_target *target)
{
    if ((int)pdf_annot_type(ctx, annot) != target->type ||
            pdf_annot_quad_point_count(ctx, annot) != target->count)
        return 0;
    for (int i = 0; i < target->count; ++i) {
        if (!quad_equal(target->quads[i], pdf_annot_quad_point(ctx, annot, i)))
            return 0;
    }
    return 1;
}

static void load_snapshot(kindlehf_note_transaction *transaction, note_snapshot *snapshot,
                          const kindlehf_note_target *target)
{
    fz_context *ctx = transaction->ctx;
    snapshot->page = pdf_load_page(ctx, transaction->document, target->page - 1);
    pdf_annot *match = NULL;
    for (pdf_annot *annot = pdf_first_annot(ctx, snapshot->page); annot != NULL;
            annot = pdf_next_annot(ctx, annot)) {
        if (!target_matches(ctx, annot, target))
            continue;
        if (match != NULL)
            fz_throw(ctx, FZ_ERROR_GENERIC, "Ambiguous PDF note placement on page %d", target->page);
        match = annot;
    }
    if (!match)
        fz_throw(ctx, FZ_ERROR_GENERIC, "Missing PDF note placement on page %d", target->page);
    snapshot->annotation = pdf_keep_annot(ctx, match);
    pdf_obj *obj = pdf_annot_obj(ctx, match);
    snapshot->contents = keep_entry(ctx, obj, PDF_NAME(Contents));
    snapshot->rich_contents = keep_entry(ctx, obj, PDF_NAME(RC));
}

kindlehf_note_transaction *kindlehf_note_begin_v1(
    fz_context *ctx, fz_document *document, int count, const kindlehf_note_target *targets)
{
    if (!ctx || !document || count < 1 || !targets)
        return NULL;
    kindlehf_note_transaction *transaction = NULL;
    fz_var(transaction);
    fz_try(ctx) {
        pdf_document *pdf = pdf_specifics(ctx, document);
        if (!pdf || pdf->journal)
            fz_throw(ctx, FZ_ERROR_ARGUMENT, "Invalid PDF note transaction");
        transaction = fz_malloc_struct(ctx, kindlehf_note_transaction);
        transaction->ctx = ctx;
        transaction->document = pdf_keep_document(ctx, pdf);
        transaction->snapshots = fz_calloc(ctx, count, sizeof(note_snapshot));
        transaction->count = count;
        int previous_page = 0;
        for (int i = 0; i < count; ++i) {
            const kindlehf_note_target *target = &targets[i];
            if (target->page <= previous_page || target->count < 1 || !target->quads)
                fz_throw(ctx, FZ_ERROR_ARGUMENT, "Invalid or duplicate PDF note target");
            load_snapshot(transaction, &transaction->snapshots[i], target);
            previous_page = target->page;
        }
    }
    fz_catch(ctx) {
        kindlehf_note_drop_v1(transaction);
        return NULL;
    }
    return transaction;
}

int kindlehf_note_update_v1(kindlehf_note_transaction *transaction, int index, const char *text)
{
    if (!transaction || transaction->finished || !text || index < 0 || index >= transaction->count ||
            index != transaction->next || index != transaction->touched)
        return 0;
    fz_context *ctx = transaction->ctx;
    pdf_annot *annot = transaction->snapshots[index].annotation;
    /* Mark before the first write so a failed update is also restored. */
    transaction->touched = index + 1;
    fz_try(ctx) {
        pdf_obj *obj = pdf_annot_obj(ctx, annot);
        /* Match MuPDF's Contents/RC write. Leave appearance flags alone until commit. */
        pdf_dict_put_text_string(ctx, obj, PDF_NAME(Contents), text);
        pdf_dict_del(ctx, obj, PDF_NAME(RC));
        const char *contents = pdf_annot_contents(ctx, annot);
        if (strcmp(contents ? contents : "", text) != 0 ||
                get_entry(ctx, obj, PDF_NAME(RC)).present)
            fz_throw(ctx, FZ_ERROR_GENERIC, "PDF note update did not persist in memory");
    }
    fz_catch(ctx) {
        return 0;
    }
    ++transaction->next;
    return 1;
}

static int restore_snapshot(fz_context *ctx, note_snapshot *snapshot)
{
    fz_try(ctx) {
        pdf_obj *obj = pdf_annot_obj(ctx, snapshot->annotation);
        restore_entry(ctx, obj, PDF_NAME(Contents), snapshot->contents);
        restore_entry(ctx, obj, PDF_NAME(RC), snapshot->rich_contents);
    }
    fz_catch(ctx) {
        return 0;
    }
    return 1;
}

int kindlehf_note_restore_v1(kindlehf_note_transaction *transaction)
{
    if (!transaction || transaction->finished)
        return 0;
    transaction->finished = 1;
    int restored = 1;
    for (int i = transaction->touched - 1; i >= 0; --i) {
        if (!restore_snapshot(transaction->ctx, &transaction->snapshots[i]))
            restored = 0;
    }
    return restored;
}

int kindlehf_note_commit_v1(kindlehf_note_transaction *transaction)
{
    if (!transaction || transaction->finished || transaction->next != transaction->count)
        return 0;
    for (int i = 0; i < transaction->count; ++i)
        pdf_dirty_annot(transaction->ctx, transaction->snapshots[i].annotation);
    transaction->finished = 1;
    return 1;
}

void kindlehf_note_drop_v1(kindlehf_note_transaction *transaction)
{
    if (!transaction)
        return;
    if (!transaction->finished && transaction->touched)
        kindlehf_note_restore_v1(transaction);
    fz_context *ctx = transaction->ctx;
    for (int i = 0; i < transaction->count; ++i) {
        note_snapshot *snapshot = &transaction->snapshots[i];
        pdf_drop_obj(ctx, snapshot->contents.value);
        pdf_drop_obj(ctx, snapshot->rich_contents.value);
        pdf_drop_annot(ctx, snapshot->annotation);
        pdf_drop_page(ctx, snapshot->page);
    }
    fz_free(ctx, transaction->snapshots);
    pdf_drop_document(ctx, transaction->document);
    fz_free(ctx, transaction);
}
