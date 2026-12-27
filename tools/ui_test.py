#!/usr/bin/env python3
"""Exercise the project's highlight menu with KOReader's Linux renderer."""

import argparse
import json
import os
from pathlib import Path
import platform
import struct
import subprocess
import sys
import tempfile
import zipfile

import build
import dependencies

from delivery.desktop import profile, runtime, session
from delivery.desktop.books import write_selection_epub, write_selection_pdf, write_test_book
from delivery.desktop.environment import reader_environment
from delivery.desktop.options import APPIMAGE_SHA256, PROFILES, argument_parser, validate_options
from delivery.desktop.vocabulary import HISTORICAL, VOCABULARY_PROBES, historical_vocabulary_probe
from delivery.desktop.workspace import (
    PROJECT_TREES, checked_distribution, git, install_profile_overlay, prepare_workspace,
    stage_from_distribution, stage_optional_plugin, stage_project,
)


__all__ = [
    "ASSETS", "HISTORICAL", "VOCABULARY_PROBES", "PROFILES", "APPIMAGE_SHA256", "git",
    "historical_vocabulary_probe", "write_selection_pdf", "write_selection_epub", "stage_from_distribution",
    "stage_optional_plugin", "PROJECT_TREES", "checked_distribution", "stage_project",
    "install_profile_overlay", "prepare_workspace", "exercise", "argument_parser", "main",
]


ASSETS = build.ROOT / "tools/ui"


def exercise(args, output, core, source, digest, distribution_digest, *, install_probe=None):
    metadata = profile.describe(args, source, core, digest, distribution_digest, platform.machine(), os.environ)
    (output / "profile.json").write_text(json.dumps(metadata, indent=2) + "\n")

    with tempfile.TemporaryDirectory(prefix="koreader-ui-") as directory, (output / "run.log").open("wb") as log:
        workspace = Path(directory)
        staged = prepare_workspace(workspace, args, source, core["version"], digest, distribution_digest, log)
        application = workspace / "squashfs-root"
        standalone_plugin = None
        if args.assistant_standalone:
            standalone_plugin = staged / "plugins/koassistant.koplugin"
            staged = None
        previous = None
        if args.upgrade_from:
            previous = stage_project(workspace / "previous", ["--ref", args.upgrade_from],
                                     args.upgrade_zip, log)

        install_runtime = runtime.prepare_runtime(args, source, core, application, staged, previous, metadata, output)
        home = runtime.prepare_home(workspace, staged, previous, standalone_plugin, install_runtime)
        pins = {}
        if args.library or os.environ.get("KINDLE_ACCEPT_GROUP") == "platform":
            pins = runtime.install_plugins(args, source, home / "plugins", log)
        profile.install_test_patch(args, home, source, ASSETS, install_probe)
        profile.configure_assistant(args, home, ASSETS, metadata["legacy_russian_ui"])
        settings = profile.reader_settings(args, pins, metadata["legacy_russian_ui"])
        (home / "settings.reader.lua").write_text(settings)
        fixture = write_test_book(workspace, args.vocabulary)
        env = reader_environment(args, workspace, home, output, source, pins, ASSETS, metadata, os.environ)
        session.run_reader(args, workspace, fixture, env, log, output, home, previous, staged, install_runtime, pins)
    session.verify_results(args, output)


def resolve_inputs(args):
    if args.worktree:
        core = dependencies.read_lock(build.ROOT)["kindlehf"]
        source = "worktree@" + git("rev-parse", "HEAD").decode().strip()
    else:
        source = git("rev-parse", "--verify", "--end-of-options", args.ref + "^{commit}").decode().strip()
        core = json.loads(git("show", f"{source}:{dependencies.LOCK.as_posix()}"))["kindlehf"]

    digest = APPIMAGE_SHA256.get(core["version"], {}).get(platform.machine())
    if digest is None:
        raise ValueError(f"No AppImage checksum for {core['version']} on {platform.machine()}")
    distribution_digest = checked_distribution(args.distribution_zip) if args.distribution_zip else None
    if args.upgrade_from:
        args.upgrade_from = git("rev-parse", "--verify", "--end-of-options",
                                args.upgrade_from + "^{commit}").decode().strip()
        earlier = json.loads(git("show", f"{args.upgrade_from}:{dependencies.LOCK.as_posix()}"))["kindlehf"]
        if earlier != core:
            raise ValueError("Upgrade test requires the same KindleHF runtime package for both ZIPs")
        args.upgrade_digest = checked_distribution(args.upgrade_zip)
    return core, source, digest, distribution_digest


def main(*, install_probe=None, library_variants=True):
    parser = argument_parser()
    args = parser.parse_args()
    validate_options(args, parser)

    output = args.output.absolute()
    log = output / "run.log"
    try:
        core, source, digest, distribution_digest = resolve_inputs(args)
        output.mkdir(parents=True, exist_ok=False)
        exercise(args, output, core, source, digest, distribution_digest, install_probe=install_probe)
        if args.assistant_chat and not args.chat_only:
            # Settings and artifact lists use a separate English profile, with no saved chat state.
            settings = argparse.Namespace(**vars(args))
            settings.assistant_chat = None
            settings.legacy_russian_ui = False
            settings.menu_design = "project"
            settings_output = output / "menu-design"
            settings_output.mkdir()
            log = settings_output / "run.log"
            exercise(settings, settings_output, core, source, digest, distribution_digest)
        if args.library and args.library_layout == "simpleui" and library_variants:
            switching = argparse.Namespace(**vars(args))
            switching.library_layout = "switch"
            switch_output = output / "restart"
            switch_output.mkdir()
            log = switch_output / "run.log"
            exercise(switching, switch_output, core, source, digest, distribution_digest)
            pins = (dependencies.read_lock(build.ROOT) if args.worktree
                    else json.loads(git("show", f"{source}:{dependencies.LOCK.as_posix()}")))
            if "projecttitle" not in pins:
                switching.library_layout = "standard"
                legacy_output = output / "legacy-standard"
                legacy_output.mkdir()
                log = legacy_output / "run.log"
                exercise(switching, legacy_output, core, source, digest, distribution_digest)
        log = output / "run.log"
        if args.selection_results or args.translation:
            initial_page = (output / "result-before.png").read_bytes()
            for screenshot in sorted(output.glob("result-*.png")):
                if screenshot.read_bytes() != initial_page:
                    raise ValueError(f"{screenshot.name} differs from the page before selection")
    except (OSError, ValueError, KeyError, struct.error, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        if log.is_file():
            print(f"Log: {log}", file=sys.stderr)
            print("\n".join(log.read_text(errors="replace").splitlines()[-25:]), file=sys.stderr)
        parser.exit(1, f"UI test failed: {error}\n")

    print(f"UI test passed: {args.profile}, {args.cycles} cycles, results in {output}")


if __name__ == "__main__":
    main()
