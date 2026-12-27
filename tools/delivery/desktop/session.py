"""Run the selected launch sequence and verify the resulting frames and receipts."""

import struct
import subprocess

from .books import write_selection_pdf, write_selection_epub
from .options import PROFILES
from .workspace import PROJECT_TREES, install_profile_overlay


def first_book(launch, env, home, previous, staged, install_runtime):
    env["KINDLE_FIRST_BOOK_UPGRADE"] = "1" if previous else "0"
    env["KINDLE_FIRST_BOOK_PHASE"] = "open"
    launch().check_returncode()
    if previous:
        install_runtime(staged)
        install_profile_overlay(home, staged, previous)
    env["KINDLE_FIRST_BOOK_PHASE"] = "resume"
    result = launch()
    if previous:
        result.check_returncode()
        install_runtime(previous)
        install_profile_overlay(home, previous, staged)
        if (home / "patches/local-configuration.txt").read_text() != "local user file\n":
            raise ValueError("Profile update or rollback changed an unmanaged file")
        for directory in PROJECT_TREES:
            for path in (staged / directory).rglob("*"):
                relative = path.relative_to(staged)
                if path.is_file() and not (previous / relative).is_file() and (home / relative).is_file():
                    raise ValueError(f"Rollback left candidate-only path {relative}")
        env["KINDLE_FIRST_BOOK_PHASE"] = "rollback"
        result = launch()
    return result


def switch_library(launch, env, output, pins):
    initial_target = "choose-projecttitle" if "projecttitle" in pins else "choose-standard"
    for stage in (initial_target, "choose-simpleui", "verify-simpleui"):
        env["KINDLE_LIBRARY_SWITCH_STAGE"] = stage
        result = launch()
        # Project: Title may request a separate first-run migration restart.
        if ("projecttitle" in pins and stage == "choose-simpleui" and result.returncode == 85
                and not (output / (stage + ".png")).is_file()):
            result = launch()
        if stage != "verify-simpleui" and (
                result.returncode != 85 or not (output / (stage + ".png")).is_file()):
            raise ValueError(f"{stage} did not complete through the library restart control")
    return result


def run_reader(args, workspace, fixture, env, log, output, home, previous, staged, install_runtime, pins):
    application = workspace / "squashfs-root"
    command = ["./reader.lua", str(fixture)]
    if args.first_book_open:
        books = workspace / "books"
        books.mkdir()
        book = books / ("First book." + args.first_book_open)
        writer = write_selection_epub if args.first_book_open == "epub" else write_selection_pdf
        writer(book)
        env["KINDLE_FIRST_BOOK"] = str(book)
        command = ["./reader.lua", str(books)]

    def launch():
        return subprocess.run(command, cwd=application, env=env, stdout=log,
                              stderr=subprocess.STDOUT, timeout=args.timeout)

    if args.first_book_open:
        result = first_book(launch, env, home, previous, staged, install_runtime)
    elif args.library and args.library_layout == "switch":
        result = switch_library(launch, env, output, pins)
    else:
        result = launch()
        if result.returncode == 85 and args.library and args.library_layout == "projecttitle":
            # Project: Title requests one restart after migrating a fresh profile.
            result = launch()
    result.check_returncode()


def verify_results(args, output):
    width, height, _ = PROFILES[args.profile]
    lines = (output / "run.log").read_text(errors="replace").splitlines()
    required_runs = 3 if args.upgrade_from else (2 if args.first_book_open else 1)
    if lines.count("KINDLE_UI_TEST_OK") != required_runs:
        raise ValueError("KOReader exited before finishing the UI scenario")
    frames = ("assistant-settings",) if args.menu_design == "project" else ("highlight",)
    if args.first_book_open:
        frames = ("first-book", "first-book-turn", "first-book-resume")
        if args.upgrade_from:
            frames += ("first-book-update-turn", "first-book-rollback")
    if args.assistant_standalone:
        frames = ("standalone-settings-first", "standalone-settings-last",
                  "standalone-actions-first", "standalone-actions-last")
    for frame in frames:
        png = (output / (frame + ".png")).read_bytes()
        if png[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", png[16:24]) != (width, height):
            raise ValueError(f"{frame} screenshot dimensions differ from the selected profile")
    if args.menu_design or args.first_book_open or args.assistant_standalone:
        return
    if len((output / "memory.tsv").read_text().splitlines()) != args.cycles + 1:
        raise ValueError("Some cycles did not record memory measurements")
