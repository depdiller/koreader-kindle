#!/usr/bin/env python3
"""Exercise the project's highlight menu with KOReader's Linux renderer."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

import build
import dependencies


ASSETS = build.ROOT / "tools/ui"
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


def git(*args):
    return subprocess.check_output(["git", *args], cwd=build.ROOT)


def write_selection_pdf(path):
    pages = ("Anchorage begins the range.", "", "Midway continues the range.", "Harbour ends the range.")
    kids = " ".join(f"{4 + 2 * i} 0 R" for i in range(len(pages)))
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Count {len(pages)} /Kids [{kids}] >>".encode(),
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    for i, line in enumerate(pages):
        content = b""
        if line:
            content = f"BT /F1 23 Tf 60 656 Td ({line}) Tj 0 -32 Td (A second line of print.) Tj ET\n".encode()
        objects.extend([
            (f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 540 720] "
             f"/Resources << /Font << /F1 3 0 R >> >> /Contents {5 + 2 * i} 0 R >>").encode(),
            f"<< /Length {len(content)} >>\nstream\n".encode() + content + b"endstream",
        ])
    pdf = bytearray(b"%PDF-1.4\n")
    offsets = []
    for i, obj in enumerate(objects, 1):
        offsets.append(len(pdf))
        pdf += f"{i} 0 obj\n".encode() + obj + b"\nendobj\n"
    xref = len(pdf)
    pdf += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for offset in offsets:
        pdf += f"{offset:010d} 00000 n \n".encode()
    pdf += f"trailer << /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    path.write_bytes(pdf)


def write_selection_epub(path):
    chapters = {
        "start": '<p>Anchorage starts the selection.</p>'
                 '<p><a href="end.xhtml#landing">Gateway</a> links to the ending.</p>'
                 + "<p>The lighthouse marks a familiar part of the coast.</p>" * 25,
        "end": '<p id="landing">Harbour finishes the selection.</p>'
               '<p dir="rtl" lang="ar">مرفأ دفتر القراءة</p>'
               + "<p>The other side of the bay is visible here.</p>" * 25,
    }
    manifest = "".join(f'<item id="{name}" href="{name}.xhtml" media-type="application/xhtml+xml"/>'
                       for name in chapters)
    spine = "".join(f'<itemref idref="{name}"/>' for name in chapters)
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("mimetype", "application/epub+zip")
        archive.writestr("META-INF/container.xml", """
            <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
              <rootfiles><rootfile full-path="package.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>""")
        archive.writestr("package.opf", f"""
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:title>Selection journeys</dc:title>
                <dc:language>en</dc:language>
                <dc:identifier id="id">kindlehf-selection-fixture</dc:identifier>
              </metadata>
              <manifest>{manifest}</manifest>
              <spine>{spine}</spine>
            </package>""")
        for name, content in chapters.items():
            archive.writestr(f"{name}.xhtml", '<html xmlns="http://www.w3.org/1999/xhtml">'
                             f"<head><title>{name}</title></head><body>{content}</body></html>")


def exercise(args, output, core, source, digest):
    width, height, dpi = PROFILES[args.profile]
    legacy_russian_ui = args.legacy_russian_ui or args.assistant_chat == "ru"
    metadata = {
        "source": source,
        "core": core["version"],
        "arch": platform.machine(),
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
        "legacy_russian_ui": legacy_russian_ui,
    }
    if args.menu_design:
        metadata["menu_design"] = args.menu_design
    (output / "profile.json").write_text(json.dumps(metadata, indent=2) + "\n")

    with tempfile.TemporaryDirectory(prefix="koreader-ui-") as directory, (output / "run.log").open("wb") as log:
        workspace = Path(directory)
        staged = workspace / "overlay"
        selection = ["--worktree"] if args.worktree else ["--ref", source]
        if args.menu_design != "stock":
            subprocess.run(
                [sys.executable, str(build.ROOT / "tools/build.py"), *selection, "--addons-only",
                 "--with-koassistant", "--output", str(staged)],
                stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180,
            )
        staged = staged / "koreader"

        image = workspace / "koreader.AppImage"
        shutil.copyfile(args.appimage, image)
        image.chmod(0o700)
        if dependencies.sha256(image) != digest:
            raise ValueError(f"AppImage failed the SHA-256 check (expected {digest})")
        subprocess.run(
            [str(image), "--appimage-extract"], cwd=workspace, stdout=subprocess.DEVNULL,
            stderr=log, check=True, timeout=90,
        )
        application = workspace / "squashfs-root"
        if (application / "git-rev").read_text().strip() != core["version"]:
            raise ValueError("Desktop and KindleHF core versions differ")

        for path in build.PATCHED_RUNTIME_FILES:
            relative = path.relative_to("koreader")
            if not (staged / relative).is_file():
                continue
            original = Path(core["path"]) / path
            expected = ((build.ROOT / original).read_bytes() if args.worktree
                        else git("show", f"{source}:{original.as_posix()}"))
            desktop = application / relative
            if desktop.read_bytes() != expected:
                raise ValueError(f"Desktop {relative} differs from the patch's KindleHF base")
            shutil.copyfile(staged / relative, desktop)

        if (staged / build.MUPDF_WRAPPER).is_file():
            def source_bytes(relative):
                if args.worktree:
                    return (build.ROOT / relative).read_bytes()
                return git("show", f"{source}:{relative.as_posix()}")

            folder = build.PDF_NOTE_RUNTIME
            native_lock = json.loads(source_bytes(folder / "lock.json"))
            pin = native_lock["targets"].get(platform.machine())
            if not pin or native_lock["koreader_commit"] != core["commit"]:
                raise ValueError("No matching desktop build of the PDF note wrapper")
            library = application / build.MUPDF_WRAPPER
            if dependencies.sha256(library) != pin["stock_sha256"]:
                raise ValueError("AppImage MuPDF differs from the PDF note native build lock")
            data = source_bytes(folder / platform.machine() / library.name)
            if hashlib.sha256(data).hexdigest() != pin["binary_sha256"]:
                raise ValueError("Desktop MuPDF differs from the PDF note native build lock")
            library.write_bytes(data)

        home = workspace / "profile"
        home.mkdir()
        if args.menu_design == "stock":
            (home / "patches").mkdir()
        else:
            for name in ("patches", "icons"):
                shutil.copytree(staged / name, home / name)
        plugins = home / "plugins"
        assistant = "koassistant.koplugin"
        if args.menu_design != "stock":
            shutil.copytree(staged / "plugins" / assistant, plugins / assistant)
        if args.library:
            pins = (dependencies.read_lock(build.ROOT) if args.worktree
                    else json.loads(git("show", f"{source}:{dependencies.LOCK.as_posix()}")))
            optional_plugins = ("simpleui", "projecttitle") if "projecttitle" in pins else ("simpleui",)
            for name in optional_plugins:
                relative = Path(pins[name]["path"])
                if args.worktree:
                    shutil.copytree(build.ROOT / relative, plugins / relative.name)
                else:
                    archive = subprocess.check_output(["git", "archive", source, relative.as_posix()], cwd=build.ROOT)
                    subprocess.run(["tar", "-xf", "-", "-C", str(plugins),
                                    "--strip-components", str(len(relative.parts) - 1)],
                                   input=archive, check=True)
            if args.library_layout == "legacy-manual":
                if "projecttitle" in pins:
                    raise ValueError("legacy-manual requires a ref after the removal of Project: Title")
                relative = Path("runtime/plugins/projecttitle.koplugin")
                archive = git("archive", "d5eb81b^", relative.as_posix())
                subprocess.run(["tar", "-xf", "-", "-C", str(plugins),
                                "--strip-components", str(len(relative.parts) - 1)],
                               input=archive, check=True)
            relative = Path("addons/overrides/simpleui-clock.patch")
            patch = ((build.ROOT / relative).read_bytes() if args.worktree
                     else git("show", f"{source}:{relative.as_posix()}"))
            subprocess.run(["patch", "-p1", "--batch"], input=patch, cwd=plugins,
                           stdout=log, stderr=subprocess.STDOUT, check=True)
        test_patch = home / "patches/299-ui-test.lua"
        if test_patch.exists():
            raise ValueError(f"Test patch would overwrite {test_patch.name}")
        shutil.copyfile(ASSETS / ("menu-design.lua" if args.menu_design else "highlight.lua"), test_patch)
        (home / "settings").mkdir()
        assistant_settings = home / "settings/koassistant_settings.lua"
        if args.menu == "four-actions":
            shutil.copyfile(ASSETS / "koassistant-four-actions.lua", assistant_settings)
        else:
            assistant_settings.write_text(
                "return { setup_wizard_completed = true, features = { auto_check_updates = false } }\n"
            )
        if legacy_russian_ui:
            assistant_settings.write_text(assistant_settings.read_text().replace(
                "features = {", 'features = { ui_language = "ru", ui_language_auto = true,', 1,
            ))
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
        (home / "settings.reader.lua").write_text(
            f'return {{ language = "{language}", color_rendering = false, '
            'highlight_action_on_single_word = true, default_highlight_action = "ask", '
            f'avoid_flashing_ui = {str(args.avoid_flashing_ui).lower()}, '
            f'{migrated_core}{disabled_plugins}{legacy_library}{legacy_position}footer = {{ time = false }} }}\n'
        )
        fixture = workspace / "test-book.txt"
        fixture.write_text(
            ("A Reader went home. They run the inn. We march at dawn.\n\n"
             if args.vocabulary == "capture" else "A Reader opens a book to check how the highlight menu looks.\n\n")
            + "Anchorage marks the beginning of a longer passage.\n"
            + "The old navigation chart records the currents and rocks along the coast.\n" * 7
            + "Harbour marks the end of the passage.\n"
            + ("\nThe lighthouse keeper records the weather and checks the lamp.\n" * 24
               if args.vocabulary == "definition" else ""),
            encoding="utf-8",
        )

        env = {
            key: value for key, value in os.environ.items()
            if key not in {"APPIMAGE", "KO_MULTIUSER", "FLATPAK", "UBUNTU_APPLICATION_ISOLATION"}
            and not key.startswith(("EMULATE_", "SDL_", "KO_"))
        }
        if legacy_russian_ui:
            env["KINDLE_LEGACY_RUSSIAN_UI"] = "1"
        if args.vocabulary:
            dictionary = home / "data/dict"
            dictionary.mkdir(parents=True)
            fixtures = (
                ("fixture", "Test dictionary", "m", [
                    (b"Choice", b"An option."),
                    (b"person", b"A human being."),
                    (b"Reader", b"A person who reads."),
                    (b"reader", b"A program for reading text."),
                ]),
                ("alternative", "Another dictionary", "m", [(b"Choice", b"A decision.")]),
                ("expressions", "Expression dictionary", "h", [
                    (b"by and large", b"<b>Mostly</b> &amp; generally.<br/>On the whole."),
                ]),
            )
            if args.vocabulary == "capture":
                long_article = (
                    b"<p>A long reference article with several paragraphs.</p>"
                    + b"<p>Journeys follow rivers, roads, and coastlines. Boats travel with the tide.</p>" * 45
                    + b"<p>End of the reference article.</p>"
                )
                fixtures += (
                    ("capture-links", "Travel dictionary", "h", [
                        (b"glossary", long_article),
                        (b"go", b'<p>To move from one place to <a href="bword://glossary">another</a>.</p>'),
                        (b"went", b'<p>Past tense of <a href="bword://go">go</a>.</p>'),
                    ]),
                    ("capture-selection", "Usage dictionary", "m", [
                        (b"advance", b"To move forward."),
                        (b"march", b"To advance on foot."),
                        (b"run", b"Operate a business. Move quickly on foot."),
                        (b"travel", b"To make a trip or journey."),
                    ]),
                )
            for stem, title, article_type, definitions in fixtures:
                index = bytearray()
                data = bytearray()
                for word, body in definitions:
                    index += word + b"\0" + struct.pack(">II", len(data), len(body))
                    data += body
                (dictionary / f"{stem}.ifo").write_text(
                    "StarDict's dict ifo file\nversion=2.4.2\n"
                    f"bookname={title}\nwordcount={len(definitions)}\n"
                    f"idxfilesize={len(index)}\nsametypesequence={article_type}\n"
                )
                (dictionary / f"{stem}.idx").write_bytes(index)
                (dictionary / f"{stem}.dict").write_bytes(data)
            if args.vocabulary == "manual-legacy":
                settings = home / "settings.reader.lua"
                config = settings.read_text()
                settings.write_text(config.replace("return {", "return { vocabulary_builder = {enabled = true},", 1))
                (home / "settings/lookup_history.lua").write_text(
                    'LookupHistoryEntry{lookup_history={{word="Historical", book_title="Old book", time=1}}}\n'
                )
            env["KINDLE_VOCABULARY_MODE"] = args.vocabulary
            fixture_name = "vocabulary-capture.lua" if args.vocabulary == "capture" else "vocabulary.lua"
            env["KINDLE_VOCABULARY_SCENARIO"] = str(ASSETS / fixture_name)
        if args.menu_design:
            env["KINDLE_MENU_DESIGN"] = args.menu_design
        if args.assistant_stream:
            env["KINDLE_ASSISTANT_STREAM_SCENARIO"] = str(ASSETS / "assistant-stream.lua")
        if args.assistant_chat:
            env["KINDLE_ASSISTANT_CHAT_SCENARIO"] = str(ASSETS / "assistant-chat.lua")
            env["KINDLE_ASSISTANT_CHAT_LANGUAGE"] = args.assistant_chat
        if args.lifecycle:
            env["KINDLE_LIFECYCLE_SCENARIO"] = str(ASSETS / "lifecycle.lua")
            env["KINDLE_LIFECYCLE_CYCLES"] = str(args.lifecycle)
        if args.notes:
            env["KINDLE_NOTES_SCENARIO"] = str(ASSETS / "notes.lua")
        if args.translation:
            env["KINDLE_TRANSLATION_SCENARIO"] = str(ASSETS / "translation.lua")
        if args.selection_results or args.translation:
            env["KINDLE_SELECTION_RESULTS_SCENARIO"] = str(ASSETS / "selection-results.lua")
        if args.epub_selection:
            epub = workspace / "selection.epub"
            write_selection_epub(epub)
            env["KINDLE_SELECTION_EPUB"] = str(epub)
            env["KINDLE_EPUB_SELECTION_SCENARIO"] = str(ASSETS / "epub-selection.lua")
        if args.pdf_selection:
            pdf = workspace / "selection.pdf"
            write_selection_pdf(pdf)
            env["KINDLE_SELECTION_PDF"] = str(pdf)
            env["KINDLE_PDF_SELECTION_SCENARIO"] = str(ASSETS / "pdf-selection.lua")
        if args.xray:
            env["KINDLE_XRAY_SCENARIO"] = str(ASSETS / "xray.lua")
        if args.library:
            pdf = workspace / ("Title of an original illustrated edition " * 3 + "of the harbour charts.pdf")
            shutil.copyfile(ASSETS / "locked.pdf", pdf)
            env["KINDLE_LOCKED_PDF"] = str(pdf)
            scenario = ASSETS / "library.lua"
            if "projecttitle" in pins and not args.worktree:
                scenario = workspace / scenario.name
                scenario.write_bytes(git("show", f"{source}:tools/ui/library.lua"))
            elif args.library_layout in ("projecttitle", "fallback"):
                raise ValueError(f"{args.library_layout} requires a historical ref with Project: Title")
            env["KINDLE_LIBRARY_SCENARIO"] = str(scenario)
            env["KINDLE_LIBRARY_LAYOUT"] = args.library_layout
            if "projecttitle" in pins and args.library_layout in ("projecttitle", "switch"):
                # KO_HOME isolates the profile on desktop. On Kindle the bundled font tree
                # is also where Project: Title installs its fonts.
                (application / "fonts/source").symlink_to(home / "fonts/source", target_is_directory=True)
        env.update(
            HOME=str(workspace), KO_HOME=str(home), LC_ALL="C.UTF-8", TZ="UTC",
            SDL_VIDEODRIVER="dummy", SDL_RENDER_DRIVER="software",
            EMULATE_READER_W=str(width), EMULATE_READER_H=str(height),
            EMULATE_READER_DPI=str(dpi), EMULATE_BW_SCREEN="1", EMULATE_BB_TYPE="BB8",
            KINDLE_TEST_OUTPUT=str(output), KINDLE_TEST_CYCLES=str(args.cycles), KINDLE_TEST_MENU=args.menu,
            KINDLE_QUOTE_SCROLL_SCENARIO=str(ASSETS / "quote-scroll.lua"),
        )
        command = ["./reader.lua", str(fixture)]
        def launch():
            return subprocess.run(command, cwd=application, env=env, stdout=log,
                                  stderr=subprocess.STDOUT, timeout=args.timeout)

        if args.library and args.library_layout == "switch":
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
        else:
            result = launch()
            if result.returncode == 85 and args.library and args.library_layout == "projecttitle":
                # Project: Title requests one restart after migrating a fresh profile.
                result = launch()
        result.check_returncode()

    if "KINDLE_UI_TEST_OK" not in (output / "run.log").read_text(errors="replace").splitlines():
        raise ValueError("KOReader exited before finishing the UI scenario")
    frame = "assistant-settings" if args.menu_design == "project" else "highlight"
    png = (output / (frame + ".png")).read_bytes()
    if png[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", png[16:24]) != (width, height):
        raise ValueError("Screenshot dimensions differ from the selected profile")
    if args.menu_design:
        return
    if len((output / "memory.tsv").read_text().splitlines()) != args.cycles + 1:
        raise ValueError("Some cycles did not record memory measurements")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--ref", default="HEAD", help="Git ref to test (default HEAD)")
    source.add_argument("--worktree", action="store_true", help="test local source edits")
    parser.add_argument("--appimage", type=Path, required=True, help="matching official Linux AppImage")
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--menu", choices=("four-actions", "defaults"), default="four-actions")
    parser.add_argument("--cycles", type=int, default=3)
    parser.add_argument("--avoid-flashing-ui", action="store_true", help="enable the KOReader setting")
    scenario = parser.add_mutually_exclusive_group()
    scenario.add_argument("--menu-design", choices=("stock", "project"),
                          help="capture the stock reader or the project's KOAssistant settings")
    scenario.add_argument("--assistant-chat", choices=("en", "ru"),
                          help="exercise the full KOAssistant chat and reply in this language")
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
    scenario.add_argument("--vocabulary",
                          choices=("manual", "manual-legacy", "definition", "pencil", "bootstrap", "words-boundary", "capture"),
                          help="follow the highlight test with a Dictionary or Vocabulary Builder scenario")
    parser.add_argument("--library-layout", choices=("simpleui", "projecttitle", "standard", "fallback", "switch", "legacy-manual"),
                        default="simpleui", help="choose the initial layout or startup conflict for --library")
    parser.add_argument("--legacy-russian-ui", action="store_true",
                        help="seed a Russian interface in both legacy settings files")
    parser.add_argument("--timeout", type=int, default=180, help="scenario timeout in seconds")
    parser.add_argument("--output", type=Path, required=True, help="new directory for test results")
    args = parser.parse_args()
    if args.cycles < 1 or args.timeout < 1:
        parser.error("--cycles and --timeout must be positive")
    if args.lifecycle is not None and args.lifecycle < 1:
        parser.error("--lifecycle must be positive")
    if platform.system() != "Linux":
        parser.error("Use Linux or the Linux container described in docs/testing.md")

    output = args.output.absolute()
    log = output / "run.log"
    try:
        if args.worktree:
            core = dependencies.read_lock(build.ROOT)["kindlehf"]
            source = "worktree@" + git("rev-parse", "HEAD").decode().strip()
        else:
            source = git("rev-parse", "--verify", "--end-of-options", args.ref + "^{commit}").decode().strip()
            core = json.loads(git("show", f"{source}:{dependencies.LOCK.as_posix()}"))["kindlehf"]

        digest = APPIMAGE_SHA256.get(core["version"], {}).get(platform.machine())
        if digest is None:
            raise ValueError(f"No AppImage checksum for {core['version']} on {platform.machine()}")
        output.mkdir(parents=True, exist_ok=False)
        exercise(args, output, core, source, digest)
        if args.assistant_chat:
            # Settings and artifact lists use a separate English profile, with no saved chat state.
            settings = argparse.Namespace(**vars(args))
            settings.assistant_chat = None
            settings.legacy_russian_ui = False
            settings.menu_design = "project"
            settings_output = output / "menu-design"
            settings_output.mkdir()
            log = settings_output / "run.log"
            exercise(settings, settings_output, core, source, digest)
        if args.library and args.library_layout == "simpleui":
            switching = argparse.Namespace(**vars(args))
            switching.library_layout = "switch"
            switch_output = output / "restart"
            switch_output.mkdir()
            log = switch_output / "run.log"
            exercise(switching, switch_output, core, source, digest)
            pins = (dependencies.read_lock(build.ROOT) if args.worktree
                    else json.loads(git("show", f"{source}:{dependencies.LOCK.as_posix()}")))
            if "projecttitle" not in pins:
                switching.library_layout = "standard"
                legacy_output = output / "legacy-standard"
                legacy_output.mkdir()
                log = legacy_output / "run.log"
                exercise(switching, legacy_output, core, source, digest)
        log = output / "run.log"
        if args.selection_results or args.translation:
            initial_page = (output / "result-before.png").read_bytes()
            for screenshot in sorted(output.glob("result-*.png")):
                if screenshot.read_bytes() != initial_page:
                    raise ValueError(f"{screenshot.name} differs from the page before selection")
    except (OSError, ValueError, KeyError, struct.error, subprocess.SubprocessError) as error:
        if log.is_file():
            print(f"Log: {log}", file=sys.stderr)
            print("\n".join(log.read_text(errors="replace").splitlines()[-25:]), file=sys.stderr)
        parser.exit(1, f"UI test failed: {error}\n")

    print(f"UI test passed: {args.profile}, {args.cycles} cycles, results in {output}")


if __name__ == "__main__":
    main()
