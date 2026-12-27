"""Bind each requested probe to its explicit files and KOReader process environment."""

from io import BytesIO
from pathlib import Path
import shutil
from zipfile import ZipFile

import build

from .books import write_selection_pdf, write_selection_epub
from .options import PROFILES
from .vocabulary import install_vocabulary
from .workspace import git


def stage_assistant_ui(workspace, source, worktree):
    """Test the plugin's own UI imports without installing its patches or entry point."""
    project = Path("addons/plugins/koassistant.koplugin")
    target = workspace / "standalone-assistant"
    if worktree:
        shutil.copytree(build.ROOT / project / "koassistant_ui", target / "koassistant_ui")
    else:
        archive = git("archive", "--format=zip", f"{source}:{project.as_posix()}", "koassistant_ui")
        with ZipFile(BytesIO(archive)) as files:
            files.extractall(target)
    return target


def menu_probes(env, args, assets, workspace, source):
    if args.menu_design:
        env["KINDLE_MENU_DESIGN"] = args.menu_design
        env["KINDLE_MENU_DESIGN_SCENARIO"] = str(assets / "menu-design.lua")
        if args.menu_design == "stock" and env.get("KINDLE_DESIGN_BASELINE") != "1":
            modules = stage_assistant_ui(workspace, source, args.worktree)
            env["KINDLE_STANDALONE_ASSISTANT_MODULES"] = str(modules)
    if args.assistant_stream:
        env["KINDLE_ASSISTANT_STREAM_SCENARIO"] = str(assets / "assistant-stream.lua")
    if args.assistant_chat:
        env["KINDLE_ASSISTANT_CHAT_SCENARIO"] = str(assets / "assistant-chat.lua")
        env["KINDLE_ASSISTANT_CHAT_LANGUAGE"] = args.assistant_chat
    if args.lifecycle:
        env["KINDLE_LIFECYCLE_SCENARIO"] = str(assets / "lifecycle.lua")
        env["KINDLE_LIFECYCLE_CYCLES"] = str(args.lifecycle)
        if args.lifecycle_budget:
            env["KINDLE_LIFECYCLE_BUDGET"] = "1"
    if args.notes:
        env["KINDLE_NOTES_SCENARIO"] = str(assets / "notes.lua")
    if args.translation:
        env["KINDLE_TRANSLATION_SCENARIO"] = str(assets / "translation.lua")
    if args.selection_results or args.translation:
        env["KINDLE_SELECTION_RESULTS_SCENARIO"] = str(assets / "selection-results.lua")


def selection_probes(env, args, assets, workspace):
    if args.epub_selection:
        epub = workspace / "selection.epub"
        write_selection_epub(epub)
        env["KINDLE_SELECTION_EPUB"] = str(epub)
        env["KINDLE_EPUB_SELECTION_SCENARIO"] = str(assets / "epub-selection.lua")
    if args.pdf_write_failure:
        phase, action = args.pdf_write_failure.split("-", 1)
        env["KINDLE_PDF_WRITE_INJECTION"] = phase
        env["KINDLE_PDF_WRITE_FAILURE_CASE"] = action
    if args.pdf_selection:
        pdf = workspace / "selection.pdf"
        write_selection_pdf(pdf)
        env["KINDLE_SELECTION_PDF"] = str(pdf)
        env["KINDLE_PDF_SELECTION_SCENARIO"] = str(assets / "pdf-selection.lua")
    if args.xray:
        env["KINDLE_XRAY_SCENARIO"] = str(assets / "xray.lua")


def library_probe(env, args, assets, workspace, source, pins, home):
    pdf = workspace / ("Title of an original illustrated edition " * 3 + "of the harbour charts.pdf")
    shutil.copyfile(assets / "locked.pdf", pdf)
    env["KINDLE_LOCKED_PDF"] = str(pdf)
    scenario = assets / "library.lua"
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
        (workspace / "squashfs-root" / "fonts/source").symlink_to(home / "fonts/source", target_is_directory=True)


def reader_environment(args, workspace, home, output, source, pins, assets, metadata, environment):
    width, height, dpi = PROFILES[args.profile]
    env = {
        key: value for key, value in environment.items()
        if key not in {"KINDLEHF_UI_CACHE", "APPIMAGE", "KO_MULTIUSER", "FLATPAK", "UBUNTU_APPLICATION_ISOLATION"}
        and not key.startswith(("EMULATE_", "SDL_", "KO_"))
    }
    if metadata["legacy_russian_ui"]:
        env["KINDLE_LEGACY_RUSSIAN_UI"] = "1"
    if args.vocabulary:
        install_vocabulary(env, args.vocabulary, workspace, home, source, assets)
    menu_probes(env, args, assets, workspace, source)
    selection_probes(env, args, assets, workspace)
    if args.library:
        library_probe(env, args, assets, workspace, source, pins, home)
    env.update(
        KINDLE_UI_DIR=str(build.ROOT / "tools/ui"),
        HOME=str(workspace), KO_HOME=str(home), LC_ALL="C.UTF-8", TZ="UTC",
        SDL_VIDEODRIVER="dummy", SDL_RENDER_DRIVER="software",
        EMULATE_READER_W=str(width), EMULATE_READER_H=str(height),
        EMULATE_READER_DPI=str(dpi), EMULATE_BW_SCREEN="1", EMULATE_BB_TYPE="BB8",
        KINDLE_TEST_OUTPUT=str(output), KINDLE_TEST_CYCLES=str(args.cycles), KINDLE_TEST_MENU=args.menu,
        KINDLE_QUOTE_SCROLL_SCENARIO=str(assets / "quote-scroll.lua"),
    )
    if "KINDLE_ACCEPT_GROUP" in env:
        pdf = workspace / "selection.pdf"
        write_selection_pdf(pdf)
        env["KINDLE_ACCEPT_PDF"] = str(pdf)
        env["KINDLE_ACCEPT_DIR"] = str(assets / "acceptance")
        wrapper = str(assets / "acceptance.lua")
        if args.assistant_standalone:
            env["KINDLE_STANDALONE_HISTORY_SCENARIO"] = wrapper
        else:
            env["KINDLE_VOCABULARY_SCENARIO"] = wrapper
    return env
