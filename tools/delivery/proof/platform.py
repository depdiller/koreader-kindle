"""Rebuild paired platform runs and bind each measured source to its revision."""

from .inputs import read_json
from .row import Check


def checker_for(contract):
    if contract == "platform.reader":
        from ui import check_platform_reader as checker
    elif contract == "platform.locale-and-library":
        from ui import check_locale_library as checker
    elif contract in ("runtime.data-overrides", "runtime.data-repairs"):
        from ui import check_data_overrides as checker
    elif contract == "ui.native-primitives":
        from ui import check_native_primitives as checker
    elif contract in ("assistant.configuration", "assistant.provider-editor", "assistant.provider-repair"):
        from ui import check_assistant_configuration as checker
    elif contract == "assistant.local-provider":
        from ui import check_local_provider as checker
    elif contract == "ui.vocab-sync-settings":
        from ui import check_vocab_sync_settings as checker
    elif contract == "platform.scroll-reset":
        from ui import check_scroll_reset as checker
    elif contract in ("vocab.passage", "vocab.storage-and-review"):
        from ui import check_vocab_review_passage as checker
    else:
        raise ValueError(f"No paired run checker for {contract}")
    return checker


def verify(check: Check):
    contract, case, profile = check.key
    if not check.archive_paths:
        raise ValueError(f"{contract} requires both measured ZIPs")
    checker = checker_for(contract)
    check.fixture(checker.FIXTURES)
    directory = check.comparison.parent
    rebuilt = checker.build_row(directory, profile, check.artifacts.root, check.archive_paths, case)
    measured = read_json(check.comparison)
    if check.row != rebuilt or any(measured["runs"][side]["source"] != check.evidence[side]["commit"]
                                   for side in ("base", "candidate")):
        raise ValueError(f"{contract} evidence differs from independently measured results")
    if contract == "platform.locale-and-library" and case == checker.LIBRARY:
        from ui import check_locked_pdf_pixels

        check_locked_pdf_pixels.compare(directory)
