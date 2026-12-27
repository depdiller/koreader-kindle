"""Exercise the project's highlight menu with KOReader's Linux renderer."""

import argparse
from pathlib import Path
import platform



PROFILES = {
    "compact": (600, 800, 160),
    "paperwhite5": (1236, 1648, 300),
    "paperwhite5-landscape": (1648, 1236, 300),
    # KindlePaperWhite6 framebuffer size as reported by KOReader.
    "paperwhite12": (1272, 1696, 300),
    "paperwhite12-landscape": (1696, 1272, 300),
}
APPIMAGE_SHA256 = {
    "v2025.10": {
        "aarch64": "dc6505305d30d705792608fec25ab959c662aab8833d665acf4cbc40014d7f83",
        "x86_64": "712f94c014a4e24420b7da1935759861cb286d3207a094e5a849be9077c620b9",
    },
}


def argument_parser():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--ref", default="HEAD", help="Git ref to test (default HEAD)")
    source.add_argument("--worktree", action="store_true", help="test local source edits")
    parser.add_argument("--appimage", type=Path, required=True, help="matching official Linux AppImage")
    parser.add_argument("--distribution-zip", type=Path, help="exercise project files from a checked KindleHF ZIP")
    parser.add_argument("--upgrade-from", help="baseline source ref for an upgrade and rollback replay")
    parser.add_argument("--upgrade-zip", type=Path, help="checked baseline ZIP to seed a first-book upgrade")
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--menu", choices=("four-actions", "defaults"), default="four-actions")
    parser.add_argument("--cycles", type=int, default=3)
    parser.add_argument("--avoid-flashing-ui", action="store_true", help="enable the KOReader setting")
    scenario = parser.add_mutually_exclusive_group()
    scenario.add_argument("--menu-design", choices=("stock", "project"),
                          help="capture the stock reader or the project's KOAssistant settings")
    scenario.add_argument("--assistant-chat", choices=("en", "ru"),
                          help="exercise the full KOAssistant chat and reply in this language")
    parser.add_argument("--chat-only", action="store_true",
                        help="run chat without repeating the separate clean English settings scenario")
    scenario.add_argument("--assistant-standalone", action="store_true",
                          help="exercise the packaged KOAssistant alone in a stock profile")
    scenario.add_argument("--assistant-stream", action="store_true", help="exercise the KOAssistant stream with local responses")
    scenario.add_argument("--lifecycle", type=int, metavar="ROUNDS",
                          help="repeat window ownership and memory checks after the highlight test")
    scenario.add_argument("--notes", action="store_true", help="exercise book notes and the virtual keyboard")
    scenario.add_argument("--library", action="store_true", help="exercise Simple UI and a locked PDF")
    scenario.add_argument("--translation", action="store_true", help="exercise the Translator with fixed local text")
    scenario.add_argument("--selection-results", action="store_true",
                          help="check book selection after closing Dictionary, Translate and KOAssistant")
    scenario.add_argument("--epub-selection", action="store_true", help="exercise EPUB saved selections and links")
    scenario.add_argument("--pdf-selection", action="store_true", help="exercise multipage PDF selection")
    scenario.add_argument("--xray", action="store_true", help="exercise the X-Ray Details selection menu")
    scenario.add_argument("--first-book-open", choices=("epub", "pdf"),
                          help="open a book from the library and resume it after restarting")
    scenario.add_argument("--vocabulary",
                          choices=("manual", "manual-legacy", "definition", "pencil", "bootstrap", "words-boundary", "capture"),
                          help="follow the highlight test with a Dictionary or Vocabulary Builder scenario")
    parser.add_argument("--lifecycle-budget", action="store_true",
                        help="measure 10 warmup and 100 shared window cycles on an archived distribution")
    parser.add_argument("--pdf-write-failure", choices=("before-cancel", "after-cancel", "before-retry", "after-retry"),
                        help="simulate an error around the second PDF annotation update")
    parser.add_argument("--library-layout", choices=("simpleui", "projecttitle", "standard", "fallback", "switch", "legacy-manual"),
                        default="simpleui", help="choose the initial layout or startup conflict for --library")
    parser.add_argument("--legacy-russian-ui", action="store_true",
                        help="seed a Russian interface in both legacy settings files")
    parser.add_argument("--timeout", type=int, default=180, help="scenario timeout in seconds")
    parser.add_argument("--output", type=Path, required=True, help="new directory for test results")
    return parser


def validate_options(args, parser):
    if args.cycles < 1 or args.timeout < 1:
        parser.error("--cycles and --timeout must be positive")
    if args.lifecycle is not None and args.lifecycle < 1:
        parser.error("--lifecycle must be positive")
    if args.lifecycle_budget and (args.lifecycle != 110 or not args.distribution_zip):
        parser.error("--lifecycle-budget requires --lifecycle 110 and --distribution-zip")
    if any((args.upgrade_from, args.upgrade_zip)) and not all(
            (args.upgrade_from, args.upgrade_zip, args.distribution_zip, args.first_book_open)):
        parser.error("upgrade requires --upgrade-from, --upgrade-zip, --distribution-zip and --first-book-open")
    if args.chat_only and not args.assistant_chat:
        parser.error("--chat-only requires --assistant-chat")
    if args.assistant_standalone and not args.distribution_zip:
        parser.error("--assistant-standalone requires --distribution-zip")
    if args.pdf_write_failure and not args.pdf_selection:
        parser.error("--pdf-write-failure requires --pdf-selection")
    if args.distribution_zip and args.menu_design == "stock":
        parser.error("--distribution-zip requires the project overlay")
    if platform.system() != "Linux":
        parser.error("Use Linux or the Linux container described in docs/testing.md")
