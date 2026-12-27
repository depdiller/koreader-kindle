"""Catalog identity, transitive impact and completeness rules."""

import hashlib


DISTRIBUTION_CASES = {
    ("ui.surface-inventory", "inventory-and-impact"),
    ("ui.native-primitives", "title-dialog-text"),
    ("assistant.startup-retention", "close-before-registration"),
    ("assistant.action-repair", "custom-action-rename"),
    ("assistant.book-picker", "multi-book-selection-and-filters"),
    ("assistant.local-provider", "preset-and-manual-auth"),
    ("assistant.configuration", "editors-and-dictionary"),
    ("assistant.provider-editor", "provider-form"),
    ("assistant.provider-repair", "provider-form"),
    ("ui.vocab-sync-settings", "choose-and-retry"),
    ("vocab.storage-and-review", "write-and-grade"),
    ("vocab.passage", "source-identity"),
    ("runtime.data-overrides", "ffi-process-lifetime"),
    ("runtime.data-overrides", "clock-local-refresh"),
    ("runtime.data-repairs", "sidecar-copy-move"),
    ("runtime.data-repairs", "cover-after-flush"),
    ("vocab.storage-and-review", "read-query"),
    ("assistant.flows", "chat-and-stream"),
    ("assistant.flows", "document-lifetime"),
    ("assistant.history-rotation", "keep-reply-draft"),
    ("assistant.history-rotation", "restore-picker-child"),
    ("assistant.integration-modes", "standalone-actions"),
    ("assistant.integration-modes", "history-export-and-reload"),
    ("platform.locale-and-library", "legacy-locale-idempotent"),
    ("platform.locale-and-library", "library-recovery"),
    ("platform.reader", "input-and-wake"),
    ("platform.reader", "locked-and-library"),
    ("platform.reader", "waveform-contract"),
    ("platform.scroll-reset", "interrupted-pan"),
    ("ui.reader-variants", "epub-selection"),
    ("ui.reader-variants", "pdf-range"),
    ("ui.reader-variants", "xray-details"),
    ("ui.row-layout", "allocations-and-thresholds"),
    ("ui.row-layout", "dictionary-navigation"),
    ("ui.row-layout", "review-rating-inset"),
    ("ui.row-layout", "assistant-quick-grid"),
    ("windows.stack", "close-in-order"),
    ("release.package", "first-book-open"),
    ("release.package", "distribution"),
    ("release.package", "upgrade-rollback"),
    ("release.package", "manual-overlay"),
    ("runtime.module-install", "failed-bootstrap"),
    ("runtime.patch-hooks", "order-and-repeat"),
    ("runtime.resource-budget", "cycles-after-warmup"),
    ("windows.page-preview", "notes-and-card-preview"),
    ("notes.pdf-annotation", "pdf-save-delete"),
    ("notes.editor", "editor-entry-and-return"),
    ("lookup.results", "stacked-results"),
    ("vocab.sync-reset", "unilateral-reset"),
    ("vocab.sync-shared-service", "statistics-original-call"),
    ("vocab.sync-compatibility", "transport-faults"),
    ("vocab.sync-compatibility", "mixed-versions"),
    ("windows.close-error", "ai-note-owner"),
    ("windows.close-error", "child-close-throws"),
    ("ui.rendered-geometry", "divider-and-content"),
    ("ui.rendered-geometry", "input-edges"),
    ("ui.rendered-geometry", "stock-control"),
    ("ui.rendered-geometry", "oracle-sensitivity"),
    ("ui.rendered-geometry", "vocabulary-backdrop"),
    ("ui.rendered-geometry", "vocabulary-review-prompt"),
    ("ui.rendered-geometry", "vocabulary-search-and-filter"),
    ("assistant.file-manager-actions", "file-browser-action-menus"),
    ("selection.menus", "actions-and-order"),
    ("selection.menus", "refresh-and-clear"),
    ("notes.pdf-partial-write", "fail-then-cancel"),
    ("notes.pdf-partial-write", "fail-then-retry"),
    ("release.input-overrides", "apply-order-and-composition"),
    ("release.input-overrides", "launcher-and-ota"),
    ("vocab.window-recovery", "footer-error-then-retry"),
    ("vocab.words-touch", "first-text-pixel"),
}
INVENTORY_VARIANTS = {"distribution", "addons-only", "full"}


PLUGIN = "addons/plugins/koassistant.koplugin/"
PACKAGES = PLUGIN + "koassistant/"


def owner_source(path):
    """Own new Lua files at the domain boundary. Other paths require exact registration."""
    if path.startswith(PACKAGES) and path.endswith(".lua"):
        domain, sep, _ = path[len(PACKAGES):].partition("/")
        if sep:
            return PACKAGES + domain
    return path


def under(path, source):
    return path == source or path.startswith(source + "/")


def impact(catalog, registry, changed):
    shared = {
        ".github/workflows", ".github/actions", "runtime", "addons/modules", "tools/delivery", "tools/build.py", "tools/check.sh",
        "tools/regression", "tools/regression_evidence.py", "tools/ui", "tools/ui_test.py",
        "tools/validate_ui_registry.py", "tools/ui_stage.py", "tools/join_ui_evidence.py",
    }
    paths = set(changed)
    edges = catalog.get("observedStructure", {}).get("observedCrossPackageEdges", [])
    pending = list(paths)
    while pending:
        path = pending.pop()
        for edge in edges:
            if edge["producer"] == path and edge["consumer"] not in paths:
                paths.add(edge["consumer"])
                pending.append(edge["consumer"])

    surfaced = registry["surfaces"]
    groups = registry["sharedImpact"]
    registered = {path for entry in surfaced + groups for path in entry["sources"]}
    sources = {owner_source(path) for path in paths}
    unknown_project = {path for path in paths if under(path, "addons") and owner_source(path) not in registered}
    affected = {entry["id"] for entry in surfaced if paths.intersection(entry["sources"])}
    for group in groups:
        if sources.intersection(group["sources"]):
            affected.update(group["consumers"])

    contracts_by_path = {
        path: {contract["id"] for contract in catalog["contracts"]
               if any(under(path, source) for source in contract["sources"])}
        for path in paths
    }
    unknown = {path for path, names in contracts_by_path.items() if not names and owner_source(path) not in registered}
    full = not paths or unknown or unknown_project or any(
        under(path, source) for path in paths for source in shared
    )
    if full:
        affected = {entry["id"] for entry in surfaced}
        selected = {contract["id"] for contract in catalog["contracts"]}
    else:
        selected = {contract for names in contracts_by_path.values() for contract in names}
        selected.update(contract for entry in surfaced if entry["id"] in affected for contract in entry["contracts"])

    return {"method": "full" if full else "scoped", "surfaces": sorted(affected),
            "contracts": sorted(selected), "unmapped_paths": sorted(unknown | unknown_project)}


def catalog_keys(catalog, selected):
    keys = {}
    seen = set()
    for contract in catalog["contracts"]:
        contract_id = contract["id"]
        if contract_id in seen:
            raise ValueError(f"Duplicate contract in catalog: {contract_id}")
        seen.add(contract_id)
        if selected and contract_id not in selected:
            continue
        case_ids = set()
        for case in contract["cases"]:
            if case["id"] in case_ids:
                raise ValueError(f"Duplicate case in catalog: {contract_id}/{case['id']}")
            case_ids.add(case["id"])
            for profile in case["profiles"]:
                key = (contract_id, case["id"], profile)
                if key in keys:
                    raise ValueError(f"Duplicate case/profile in catalog: {'/'.join(key)}")
                keys[key] = (contract["mode"], case.get("expectedBaseFailure"))
    unknown = set(selected) - seen
    if unknown:
        raise ValueError(f"Unknown contracts: {', '.join(sorted(unknown))}")
    return keys


def key_digest(keys):
    data = "".join("/".join(key) + "\n" for key in sorted(keys))
    return hashlib.sha256(data.encode("ascii")).hexdigest()


def required_rows(evidence, catalog):
    impact = evidence["impact"]
    full = impact["method"] == "full"
    if evidence["phase"] == "release" and not full:
        recorded = {(row["contract"], row["case"], row["profile"]) for row in evidence["rows"]}
        missing = catalog_keys(catalog, []).keys() - recorded
        raise ValueError(f"Release requires the full regression catalog. Missing {len(missing)} cases: "
                         + ", ".join("/".join(key) for key in sorted(missing)))
    chosen = impact["contracts"]
    keys = catalog_keys(catalog, [] if full else chosen)
    if full and set(chosen) != {key[0] for key in keys}:
        raise ValueError("Full evidence must list all contracts")
    if impact["expected_keys_sha256"] != key_digest(keys):
        raise ValueError("Expected keys digest differs from the catalog")

    rows = {}
    for row in evidence["rows"]:
        key = (row["contract"], row["case"], row["profile"])
        if key in rows:
            raise ValueError(f"Duplicate evidence row: {'/'.join(key)}")
        rows[key] = row
    if rows.keys() != keys.keys():
        raise ValueError(f"Wrong evidence keys. Missing: {sorted(keys.keys() - rows.keys())}. "
                         f"Unexpected: {sorted(rows.keys() - keys.keys())}")
    return rows, keys
