"""Launch a single worktree scenario using the already installed Linux renderer."""

import os
from pathlib import Path
import platform
import subprocess

from delivery.desktop.options import PROFILES
import dependencies


SCENARIOS = {
    "highlight": (),
    "assistant": ("--assistant-chat", "en", "--chat-only"),
    "assistant-chat": ("--assistant-chat", "en", "--chat-only"),
    "assistant-chat-en": ("--assistant-chat", "en", "--chat-only"),
    "assistant-chat-ru": ("--assistant-chat", "ru", "--chat-only"),
    "assistant-settings": ("--menu-design", "project"),
    "assistant-stream": ("--assistant-stream",),
    "notes": ("--notes",),
    "translation": ("--translation",),
    "selection-results": ("--selection-results",),
    "epub-selection": ("--epub-selection",),
    "pdf-selection": ("--pdf-selection",),
    "library": ("--library",),
    "xray": ("--xray",),
    "vocabulary": ("--vocabulary", "manual"),
}
for mode in ("manual", "manual-legacy", "capture", "definition", "pencil", "bootstrap", "words-boundary"):
    SCENARIOS[f"vocabulary-{mode}"] = ("--vocabulary", mode)


def select(scenario, profile):
    if scenario not in SCENARIOS:
        raise ValueError(f"Unknown SCENARIO={scenario}. Choose from {', '.join(SCENARIOS)}")
    if profile not in PROFILES:
        raise ValueError(f"Unknown PROFILE={profile}. Choose from {', '.join(PROFILES)}")
    return ["--worktree", "--cycles", "1", "--profile", profile, *SCENARIOS[scenario]]


def appimage(root, common, env):
    if env.get("APPIMAGE"):
        return Path(env["APPIMAGE"]).expanduser().resolve()
    version = dependencies.read_lock(root)["kindlehf"]["version"]
    arch = platform.machine().replace("arm64", "aarch64")
    filename = f"koreader-appimage-{arch}-{version}.AppImage"
    if env.get("KINDLE_UI_CACHE"):
        return Path(env["KINDLE_UI_CACHE"]).expanduser().resolve() / filename
    local = root / "builds/ui-cache" / filename
    return local if local.is_file() else common.parent / "builds/ui-cache" / filename


def docker_command(root, gitdir, common, image, cidfile):
    # Linked worktrees have a different HEAD and index from the primary checkout.
    location = Path("/git") / gitdir.relative_to(common)
    return [
        "docker", "run", "--rm", "--pull=never", "--init", "--network", "none",
        "--cidfile", str(cidfile), "--tmpfs", "/tmp:exec,size=650m",
        "--user", f"{os.getuid()}:{os.getgid()}", "-w", "/repo",
        "-v", f"{root}:/repo:ro", "-v", f"{common}:/git:ro", "-v", f"{image}:/appimage:ro",
        "-e", "GIT_CONFIG_COUNT=1", "-e", "GIT_CONFIG_KEY_0=safe.directory",
        "-e", "GIT_CONFIG_VALUE_0=/repo", "-e", "GIT_WORK_TREE=/repo",
        "-e", f"GIT_DIR={location}", "-e", "GIT_COMMON_DIR=/git", "-e", "GIT_OPTIONAL_LOCKS=0",
        "-e", "PYTHONDONTWRITEBYTECODE=1", "koreader-ui-test",
        "python3", "-B", "tools/ui_test.py", "--appimage", "/appimage", "--output", "/tmp/results",
    ]


def launch(root, scratch, env, run, git):
    scenario = env.get("SCENARIO") or "highlight"
    profile = env.get("PROFILE") or "paperwhite12"
    options = select(scenario, profile)
    runner = env.get("UI_RUNNER") or ("native" if platform.system() == "Linux" else "docker")
    if runner not in ("native", "docker"):
        raise ValueError("UI_RUNNER must be native (Linux) or docker")
    gitdir, common = map(Path, git("rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir").splitlines())
    image = appimage(root, common, env)
    if not image.is_file():
        raise ValueError(f"Missing AppImage {image}. Set APPIMAGE to a local file, see docs/local-development.md")
    print(f"UI {scenario} / {profile} from the worktree ({runner}, temporary results)", flush=True)
    if runner == "native":
        run(["python3", "-B", "tools/ui_test.py", "--appimage", str(image),
             "--output", str(scratch / "results"), *options])
        return
    cidfile = scratch / "container.id"
    command = docker_command(root, gitdir, common, image, cidfile)
    try:
        run([*command, *options])
    except KeyboardInterrupt:
        if cidfile.is_file() and (identifier := cidfile.read_text().strip()):
            subprocess.run(["docker", "rm", "-f", identifier], check=False)
        raise
