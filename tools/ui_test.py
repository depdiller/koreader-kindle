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
import ui_stage


ASSETS = build.ROOT / "tools/ui"
HISTORICAL = "32335ffe8b81827dc6cb5f74f382a474c0b8328d"
VOCABULARY_PROBES = "c91add1874456875a6acd9b3b4e2595e84b1b757"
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


def historical_vocabulary_probe(scenario):
    content = git("show", f"{VOCABULARY_PROBES}:tools/ui/vocabulary.lua")
    if scenario != "words-boundary":
        return content
    # Match the live X-Ray weak-reference check. A compiled LuaJIT trace
    # can retain a widget after the event loop has released its last owner.
    check = (b'                collectgarbage("collect")\n' * 2
             + b'                if not windows[key] then')
    if content.count(check) != 1:
        raise ValueError("Expected one X-Ray lifetime check in the historical Vocabulary probe")
    return content.replace(check, b'                require("jit").flush()\n' + check)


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


def stage_from_distribution(archive, reference, destination):
    """Use the archive's project overlay after checking it against the source."""
    entries = archive.namelist()
    if len(set(entries)) != len(entries):
        raise ValueError("Distribution contains duplicate ZIP entries")
    for path in reference.rglob("*"):
        if not path.is_file():
            continue
        relative = path.relative_to(reference)
        entry = (Path("koreader") / relative).as_posix()
        packaged = archive.read(entry)
        if packaged != path.read_bytes():
            raise ValueError(f"{entry} differs between the distribution and the source overlay")
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(packaged)

    for directory in ("patches", "plugins/koassistant.koplugin"):
        prefix = f"koreader/{directory}/"
        expected = {path.relative_to(reference.parent).as_posix()
                    for path in (reference / directory).rglob("*") if path.is_file()}
        actual = {name for name in entries if name.startswith(prefix) and not name.endswith("/")}
        if actual != expected:
            raise ValueError(f"Distribution file list differs for {prefix}")


def stage_optional_plugin(archive, name, plugins):
    prefix = f"optional-plugins/{name}/"
    members = [member for member in archive.infolist()
               if member.filename.startswith(prefix) and not member.is_dir()]
    if not members:
        raise ValueError(f"Distribution is missing optional plugin {name}")
    root = plugins / name
    for member in members:
        relative = Path(member.filename[len(prefix):])
        target = root / relative
        if not target.resolve().is_relative_to(root.resolve()):
            raise ValueError(f"Unexpected optional plugin path: {member.filename}")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(archive.read(member))


PROJECT_TREES = ("patches", "icons", "plugins/koassistant.koplugin")


def checked_distribution(path):
    digest = dependencies.sha256(path)
    checksum = path.with_name("SHA256SUMS")
    if f"{digest}  {path.name}" not in checksum.read_text(encoding="ascii").splitlines():
        raise ValueError(f"Distribution failed the SHA-256 check in {checksum}")
    return digest


def stage_project(directory, selection, distribution, log):
    staged = directory / "overlay"
    subprocess.run(
        [sys.executable, str(build.ROOT / "tools/build.py"), *selection, "--addons-only",
         "--with-koassistant", "--output", str(staged)],
        stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180,
    )
    staged = staged / "koreader"
    if not distribution:
        return staged
    candidate = directory / "from-distribution"
    with zipfile.ZipFile(distribution) as archive:
        stage_from_distribution(archive, staged, candidate)
    return candidate


def install_profile_overlay(home, staged, previous=None):
    if previous:
        for directory in PROJECT_TREES:
            for path in (previous / directory).rglob("*"):
                if not path.is_file():
                    continue
                relative = path.relative_to(previous)
                if not (staged / relative).is_file() and (home / relative).is_file():
                    (home / relative).unlink()
    for directory in PROJECT_TREES:
        shutil.copytree(staged / directory, home / directory, dirs_exist_ok=True)


def prepare_workspace(workspace, args, source, version, digest, distribution_digest, log):
    application = workspace / "squashfs-root"

    def check_version():
        if (application / "git-rev").read_text().strip() != version:
            raise ValueError("Desktop and KindleHF core versions differ")

    def fresh():
        selection = ["--worktree"] if args.worktree else ["--ref", source]
        staged = None
        if args.menu_design != "stock":
            staged = stage_project(workspace, selection, args.distribution_zip, log)
        image = workspace / "koreader.AppImage"
        shutil.copyfile(args.appimage, image)
        image.chmod(0o700)
        if dependencies.sha256(image) != digest:
            raise ValueError(f"AppImage failed the SHA-256 check (expected {digest})")
        subprocess.run(
            [str(image), "--appimage-extract"], cwd=workspace, stdout=subprocess.DEVNULL,
            stderr=log, check=True, timeout=90,
        )
        check_version()
        if use_cache:
            # Keep HOME identical on the first run and every restore.
            image.unlink()
            shutil.rmtree(workspace / "overlay")
        return staged

    cache = os.environ.get("KINDLEHF_UI_CACHE")
    use_cache = (cache and distribution_digest and args.distribution_zip and not args.worktree
                 and not args.upgrade_from and args.menu_design != "stock")
    if not use_cache:
        return fresh()
    staged = ui_stage.stage(Path(cache), workspace, source, distribution_digest, args.appimage, digest, fresh)
    check_version()
    return staged


def exercise(args, output, core, source, digest, distribution_digest, *, install_probe=None):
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
        "first_book_open": args.first_book_open,
        "legacy_russian_ui": legacy_russian_ui,
    }
    if "KINDLE_ACCEPT_GROUP" in os.environ:
        metadata.update(acceptance_group=os.environ["KINDLE_ACCEPT_GROUP"],
                        acceptance_side=os.environ["KINDLE_ACCEPT_SIDE"])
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

        runtime_files = {}
        for path in build.PATCHED_RUNTIME_FILES:
            relative = path.relative_to("koreader")
            if not staged or not any((overlay / relative).is_file() for overlay in (previous, staged) if overlay):
                continue
            original = Path(core["path"]) / path
            expected = ((build.ROOT / original).read_bytes() if args.worktree
                        else git("show", f"{source}:{original.as_posix()}"))
            if previous:
                earlier = git("show", f"{args.upgrade_from}:{original.as_posix()}")
                if earlier != expected:
                    raise ValueError(f"Baseline and candidate runtime bases differ for {relative}")
            desktop = application / relative
            if desktop.read_bytes() != expected:
                raise ValueError(f"Desktop {relative} differs from the patch's KindleHF base")
            runtime_files[relative] = expected

        library = application / build.MUPDF_WRAPPER
        native_wrappers = {}
        for overlay, ref in ((previous, args.upgrade_from), (staged, source)):
            if not overlay or not (overlay / build.MUPDF_WRAPPER).is_file():
                continue
            def source_bytes(relative):
                if args.worktree and overlay == staged:
                    return (build.ROOT / relative).read_bytes()
                return git("show", f"{ref}:{relative.as_posix()}")

            folder = build.PDF_NOTE_RUNTIME
            native_lock = json.loads(source_bytes(folder / "lock.json"))
            pin = native_lock["targets"].get(platform.machine())
            if not pin or native_lock["koreader_commit"] != core["commit"]:
                raise ValueError("No matching desktop build of the PDF note wrapper")
            if dependencies.sha256(library) != pin["stock_sha256"]:
                raise ValueError("AppImage MuPDF differs from the PDF note native build lock")
            data = source_bytes(folder / platform.machine() / library.name)
            if hashlib.sha256(data).hexdigest() != pin["binary_sha256"]:
                raise ValueError("Desktop MuPDF differs from the PDF note native build lock")
            native_wrappers[overlay] = data
            if overlay == staged:
                metadata["pdf_note_wrapper_sha256"] = pin["binary_sha256"]
                (output / "profile.json").write_text(json.dumps(metadata, indent=2) + "\n")

        original_library = library.read_bytes() if native_wrappers else None

        def install_runtime(overlay):
            if original_library is not None:
                library.write_bytes(native_wrappers.get(overlay, original_library))
            for relative, expected in runtime_files.items():
                target = overlay / relative
                (application / relative).write_bytes(target.read_bytes() if target.is_file() else expected)

        home = workspace / "profile"
        home.mkdir()
        if staged:
            initial = previous or staged
            install_runtime(initial)
            install_profile_overlay(home, initial)
        else:
            (home / "patches").mkdir()
        if previous:
            (home / "patches/local-configuration.txt").write_text("local user file\n")
        plugins = home / "plugins"
        if standalone_plugin:
            shutil.copytree(standalone_plugin, plugins / standalone_plugin.name)
        if args.library or os.environ.get("KINDLE_ACCEPT_GROUP") == "platform":
            pins = (dependencies.read_lock(build.ROOT) if args.worktree
                    else json.loads(git("show", f"{source}:{dependencies.LOCK.as_posix()}")))
            optional_plugins = ("simpleui", "projecttitle") if "projecttitle" in pins else ("simpleui",)
            for name in optional_plugins:
                relative = Path(pins[name]["path"])
                if args.distribution_zip:
                    with zipfile.ZipFile(args.distribution_zip) as archive:
                        stage_optional_plugin(archive, relative.name, plugins)
                elif args.worktree:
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
            if not args.distribution_zip:
                relative = Path("addons/overrides/simpleui-clock.patch")
                patch = ((build.ROOT / relative).read_bytes() if args.worktree
                         else git("show", f"{source}:{relative.as_posix()}"))
                subprocess.run(["patch", "-p1", "--batch"], input=patch, cwd=plugins,
                               stdout=log, stderr=subprocess.STDOUT, check=True)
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
        probes = VOCABULARY_PROBES + ":tools/ui/"
        if install_probe is not None:
            install_probe(test_patch)
        elif historical and script == "highlight.lua":
            test_patch.write_bytes(git("show", f"{source}:tools/ui/{script}"))
        else:
            shutil.copyfile(ASSETS / script, test_patch)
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
            if key not in {"KINDLEHF_UI_CACHE", "APPIMAGE", "KO_MULTIUSER", "FLATPAK", "UBUNTU_APPLICATION_ISOLATION"}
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
            if args.vocabulary in ("manual-legacy", "words-boundary"):
                settings = home / "settings.reader.lua"
                config = settings.read_text()
                settings.write_text(config.replace("return {", "return { vocabulary_builder = {enabled = true},", 1))
                (home / "settings/lookup_history.lua").write_text(
                    'LookupHistoryEntry{lookup_history={{word="Historical", book_title="Old book", time=1}}}\n'
                )
            env["KINDLE_VOCABULARY_MODE"] = args.vocabulary
            fixture_name = "vocabulary-capture.lua" if args.vocabulary == "capture" else "vocabulary.lua"
            fixture_path = ASSETS / fixture_name
            if historical and args.vocabulary == "words-boundary":
                # Single-card builds predate the frame refresh contract.
                env["KINDLE_DESIGN_BASELINE"] = "1"
            if historical and args.vocabulary in ("words-boundary", "bootstrap"):
                fixture_path = workspace / fixture_name
                fixture_path.write_bytes(historical_vocabulary_probe(args.vocabulary))
                (workspace / "action-geometry.lua").write_bytes(git("show", probes + "action-geometry.lua"))
            env["KINDLE_VOCABULARY_SCENARIO"] = str(fixture_path)
        if args.menu_design:
            env["KINDLE_MENU_DESIGN"] = args.menu_design
            env["KINDLE_MENU_DESIGN_SCENARIO"] = str(ASSETS / "menu-design.lua")
            if args.menu_design == "stock" and env.get("KINDLE_DESIGN_BASELINE") != "1":
                modules = workspace / "standalone-assistant"
                modules.mkdir()
                for name in ("action_grid.lua", "action_menu.lua"):
                    relative = Path("addons/plugins/koassistant.koplugin/koassistant_ui") / name
                    content = ((build.ROOT / relative).read_bytes() if args.worktree
                               else git("show", f"{source}:{relative.as_posix()}"))
                    (modules / name).write_bytes(content)
                env["KINDLE_STANDALONE_ASSISTANT_MODULES"] = str(modules)
        if args.assistant_stream:
            env["KINDLE_ASSISTANT_STREAM_SCENARIO"] = str(ASSETS / "assistant-stream.lua")
        if args.assistant_chat:
            env["KINDLE_ASSISTANT_CHAT_SCENARIO"] = str(ASSETS / "assistant-chat.lua")
            env["KINDLE_ASSISTANT_CHAT_LANGUAGE"] = args.assistant_chat
        if args.lifecycle:
            env["KINDLE_LIFECYCLE_SCENARIO"] = str(ASSETS / "lifecycle.lua")
            env["KINDLE_LIFECYCLE_CYCLES"] = str(args.lifecycle)
            if args.lifecycle_budget:
                env["KINDLE_LIFECYCLE_BUDGET"] = "1"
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
        if args.pdf_write_failure:
            phase, action = args.pdf_write_failure.split("-", 1)
            env["KINDLE_PDF_WRITE_INJECTION"] = phase
            env["KINDLE_PDF_WRITE_FAILURE_CASE"] = action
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
        if "KINDLE_ACCEPT_GROUP" in env:
            pdf = workspace / "selection.pdf"
            write_selection_pdf(pdf)
            env["KINDLE_ACCEPT_PDF"] = str(pdf)
            env["KINDLE_ACCEPT_DIR"] = str(ASSETS / "acceptance")
            wrapper = str(ASSETS / "acceptance.lua")
            if args.assistant_standalone:
                env["KINDLE_STANDALONE_HISTORY_SCENARIO"] = wrapper
            else:
                env["KINDLE_VOCABULARY_SCENARIO"] = wrapper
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
        elif args.library and args.library_layout == "switch":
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


def main(*, install_probe=None, library_variants=True):
    parser = argument_parser()
    args = parser.parse_args()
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
        distribution_digest = checked_distribution(args.distribution_zip) if args.distribution_zip else None
        if args.upgrade_from:
            args.upgrade_from = git("rev-parse", "--verify", "--end-of-options",
                                    args.upgrade_from + "^{commit}").decode().strip()
            earlier = json.loads(git("show", f"{args.upgrade_from}:{dependencies.LOCK.as_posix()}"))["kindlehf"]
            if earlier != core:
                raise ValueError("Upgrade test requires the same KindleHF runtime package for both ZIPs")
            args.upgrade_digest = checked_distribution(args.upgrade_zip)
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
