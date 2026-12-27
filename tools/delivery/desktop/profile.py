"""Describe the renderer, choose the test patch and seed the isolated settings."""

import shutil

from .workspace import git
from .vocabulary import HISTORICAL
from .options import PROFILES


def describe(args, source, core, digest, distribution_digest, arch, environment):
    width, height, dpi = PROFILES[args.profile]
    legacy_russian_ui = args.legacy_russian_ui or args.assistant_chat == "ru"
    metadata = {
        "source": source,
        "core": core["version"],
        "arch": arch,
        "appimage_sha256": digest,
        "profile": args.profile,
        "width": width,
        "height": height,
        "dpi": dpi,
        "cycles": args.cycles,
        "menu": args.menu,
        "avoid_flashing_ui": args.avoid_flashing_ui,
        "vocabulary": args.vocabulary,
        "assistant_stream": args.assistant_stream,
        "assistant_chat": args.assistant_chat,
        "notes": args.notes,
        "library": args.library,
        "library_layout": args.library_layout if args.library else None,
        "translation": args.translation,
        "lifecycle_cycles": args.lifecycle or None,
        "selection_results": args.selection_results or args.translation,
        "pdf_selection": args.pdf_selection,
        "epub_selection": args.epub_selection,
        "xray": args.xray,
        "first_book_open": args.first_book_open,
        "legacy_russian_ui": legacy_russian_ui,
    }
    if "KINDLE_ACCEPT_GROUP" in environment:
        metadata.update(acceptance_group=environment["KINDLE_ACCEPT_GROUP"],
                        acceptance_side=environment["KINDLE_ACCEPT_SIDE"])
    if args.lifecycle_budget:
        metadata["lifecycle_budget"] = True
    if args.pdf_write_failure:
        metadata["pdf_write_failure"] = args.pdf_write_failure
    if distribution_digest:
        metadata["distribution_sha256"] = distribution_digest
    if args.upgrade_from:
        metadata["upgrade_from"] = args.upgrade_from
        metadata["upgrade_from_distribution_sha256"] = args.upgrade_digest
    if args.assistant_standalone:
        metadata["assistant_standalone"] = True
    if args.menu_design:
        metadata["menu_design"] = args.menu_design
    return metadata


def install_test_patch(args, home, source, assets, install_probe):
    test_patch = home / "patches/299-ui-test.lua"
    if test_patch.exists():
        raise ValueError(f"Test patch would overwrite {test_patch.name}")
    script = "menu-design.lua" if args.menu_design else "highlight.lua"
    if args.first_book_open:
        script = "first-book.lua"
    if args.assistant_standalone:
        script = "assistant-standalone.lua"
    # The pre-migration ZIP has a different toolbar order, margins and a
    # single-card schema. Replay its probes from the reviewed merge.
    historical = source == HISTORICAL
    if install_probe is not None:
        install_probe(test_patch)
    elif historical and script == "highlight.lua":
        test_patch.write_bytes(git("show", f"{source}:tools/ui/{script}"))
    else:
        shutil.copyfile(assets / script, test_patch)


def configure_assistant(args, home, assets, legacy_russian_ui):
    (home / "settings").mkdir()
    assistant_settings = home / "settings/koassistant_settings.lua"
    if args.menu == "four-actions":
        shutil.copyfile(assets / "koassistant-four-actions.lua", assistant_settings)
    else:
        assistant_settings.write_text(
            "return { setup_wizard_completed = true, features = { auto_check_updates = false } }\n"
        )
    if legacy_russian_ui:
        assistant_settings.write_text(assistant_settings.read_text().replace(
            "features = {", 'features = { ui_language = "ru", ui_language_auto = true,', 1,
        ))


def reader_settings(args, pins, legacy_russian_ui):
    language = "ru" if legacy_russian_ui else "en"
    # Exercise both sides of the keyboard settings migration. Keep the
    # later native migrations enabled to fill the rest of the test profile.
    migrated_core = "last_migration_date = 20210831, " if args.legacy_russian_ui else ""
    disabled_plugins = "plugins_disabled = { qrclipboard = true }, " if args.menu == "four-actions" else ""
    legacy_library = ""
    if args.library:
        if "projecttitle" in pins:
            disabled = {"simpleui": "projecttitle = true, ", "switch": "projecttitle = true, ",
                        "projecttitle": "coverbrowser = true, ",
                        "standard": "projecttitle = true, simpleui = true, ", "fallback": ""}[args.library_layout]
        else:
            disabled = ("simpleui = true, coverbrowser = true, "
                        if args.library_layout in ("standard", "legacy-manual") else "")
            if args.library_layout == "standard":
                legacy_library = "kindle_library_stock_coverbrowser_disabled = false, "
        disabled_plugins = f"plugins_disabled = {{ qrclipboard = true, {disabled}}}, "
    legacy_position = 'highlight_dialog_position = "center", ' if args.menu == "defaults" else ""
    return (
        f'return {{ language = "{language}", color_rendering = false, '
        'highlight_action_on_single_word = true, default_highlight_action = "ask", '
        f'avoid_flashing_ui = {str(args.avoid_flashing_ui).lower()}, '
        f'{migrated_core}{disabled_plugins}{legacy_library}{legacy_position}footer = {{ time = false }} }}\n'
    )
