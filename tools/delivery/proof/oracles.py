"""An exact case takes precedence over its contract's general oracle."""

from . import assistant, platform, release, repairs, surfaces, vocabulary, windows


CASES = {
    ("lookup.pencil-target", "usable-edges"): repairs.pencil,
    ("lookup.results", "stacked-results"): windows.lookup,
    ("notes.editor", "editor-entry-and-return"): windows.editor,
    ("notes.pdf-annotation", "pdf-save-delete"): windows.pdf_persistence,
    ("release.package", "first-book-open"): release.first_book,
    ("runtime.module-install", "failed-bootstrap"): release.module_install,
    ("runtime.patch-hooks", "order-and-repeat"): release.patch_hooks,
    ("runtime.resource-budget", "cycles-after-warmup"): windows.resource_budget,
    ("vocab.storage-and-review", "read-query"): vocabulary.queries,
    ("vocab.storage-and-review", "write-and-grade"): platform.verify,
    ("vocab.sync-reset", "unilateral-reset"): vocabulary.sync_reset,
    ("vocab.sync-shared-service", "statistics-original-call"): vocabulary.statistics,
    ("windows.page-preview", "notes-and-card-preview"): windows.page_preview,
    ("windows.stack", "close-in-order"): windows.stack,
}
CONTRACTS = {
    "assistant.action-repair": assistant.actions,
    "assistant.book-picker": assistant.book_picker,
    "assistant.configuration": platform.verify,
    "assistant.file-manager-actions": assistant.file_manager,
    "assistant.flows": assistant.flows,
    "assistant.history-rotation": assistant.integration,
    "assistant.integration-modes": assistant.integration,
    "assistant.local-provider": platform.verify,
    "assistant.provider-editor": platform.verify,
    "assistant.provider-repair": platform.verify,
    "assistant.startup-retention": assistant.startup,
    "notes.pdf-partial-write": repairs.partial_pdf,
    "platform.locale-and-library": platform.verify,
    "platform.reader": platform.verify,
    "platform.scroll-reset": platform.verify,
    "release.input-overrides": release.release_inputs,
    "release.package": release.package,
    "runtime.data-overrides": platform.verify,
    "runtime.data-repairs": platform.verify,
    "selection.menus": surfaces.selection,
    "ui.native-primitives": platform.verify,
    "ui.reader-variants": surfaces.reader_variants,
    "ui.rendered-geometry": surfaces.geometry,
    "ui.row-layout": surfaces.rows,
    "ui.surface-coverage": surfaces.coverage,
    "ui.surface-inventory": surfaces.surface_inventory,
    "ui.vocab-sync-settings": platform.verify,
    "vocab.passage": platform.verify,
    "vocab.sync-compatibility": vocabulary.compatibility,
    "vocab.window-recovery": repairs.vocabulary,
    "vocab.words-touch": repairs.vocabulary,
    "windows.close-error": windows.close_error,
}


def oracle_for(key):
    oracle = CASES.get(key[:2]) or CONTRACTS.get(key[0])
    if oracle is None:
        raise ValueError(f"No verified oracle for {'/'.join(key)}")
    return oracle
