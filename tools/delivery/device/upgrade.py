"""Deployment conflicts, release precedence and USB adoption."""

from hashlib import sha256
from pathlib import Path

from .update_data import PACKAGE, LEGACY_PACKAGE, MANUAL_STATE, FIRST, SECOND, RETIRED, USER_FILES, BASE, lines, write, archive, expect


def verify_font_diagnostic(work, fixture, payload):
    font_path = "koreader/fonts/noto/NotoSansCJKsc-Regular.otf"
    font_conflict = fixture(work / "font-conflict")
    font_conflict.serve(payload | {font_path: b"release font"})
    write(font_conflict.storage / font_path, b"local font")
    write(font_conflict.storage / "extensions/koreader/bin/libkohelper.sh", b'''has_fbink() { return 0; }
eips_print_bottom_centered() {
    printf '%s' "$1" > "$TEST_ROOT/screen"
    printf '%s' "$2" > "$TEST_ROOT/screen-offset"
}
''')
    outcome = font_conflict.run()
    expect(outcome, 1, f"Local file differs from the release: {font_path}")
    screen = (font_conflict.base / "screen").read_text().splitlines()
    assert "Local file differs" in " ".join(screen), screen
    assert font_path in "".join(line.strip() for line in screen), screen
    assert len(screen) == 6 and all(0 < len(line) <= 32 for line in screen), screen
    assert (font_conflict.base / "screen-offset").read_text() == "5"
    assert (font_conflict.storage / font_path).read_bytes() == b"local font"
    font_conflict.old()

    # With no FBInk, eips draws the same six lines at explicit row offsets.
    (font_conflict.storage / "extensions/koreader/bin/libkohelper.sh").unlink()
    font_conflict.tool("eips", '''
printf '%s|%s\n' "$2" "$3" >> "$TEST_ROOT/eips-screen"
''')
    expect(font_conflict.run(), 1, f"Local file differs from the release: {font_path}")
    final_rows = (font_conflict.base / "eips-screen").read_text().splitlines()[-6:]
    for row, text in enumerate(screen):
        assert final_rows[row] == f"{row}|{text:<32}", final_rows
    font_conflict.old()


def failures(work, fixture, payload):
    for fault, message in (("offline", "Download failed"), ("write", "Restoring replaced files"),
                           ("state", "Restoring replaced files"), ("running", "Exit KOReader"),
                           ("no-space", "Insufficient space")):
        case = fixture(work / fault)
        case.serve()
        expect(case.run(fault), 1, message)
        case.old()

    bad_sum = fixture(work / "bad-sum")
    bad_sum.serve()
    (bad_sum.assets / "SHA256SUMS").write_text(f"{'0' * 64}  {PACKAGE}\n")
    expect(bad_sum.run(), 1, "ZIP checksum did not match")
    bad_sum.old()

    for i, protected in enumerate((*USER_FILES[:-2], "koreader/.sdr", "koreader/ota/project-release")):
        case = fixture(work / f"protected-{i}")
        case.serve(payload | {protected: b"blocked"})
        expect(case.run(), 1, "package rejected")
        case.old()

    verify_font_diagnostic(work, fixture, payload)

    for name in ("koreader/patches/2-local.lua", "koreader/icons/local.png"):
        case = fixture(work / Path(name).name)
        case.serve(payload | {name: b"new project bytes"})
        expect(case.run(), 1, f"Local file differs from the release: {name}")
        case.old()

    casing = fixture(work / "case-only-rename")
    # Remove the old spelling from the release (leave its installed entry).
    renamed = payload | {"koreader/FIRST.lua": BASE[FIRST]}
    del renamed[FIRST]
    casing.serve(renamed)
    expect(casing.run(), 1, "A managed path changed letter case")
    casing.old()


def keep_newer(work, fixture):
    historical = fixture(work / "historical")
    (historical.assets / "SHA256SUMS").write_text(
        f"041f017cdd32b07fe276dad92f0b5ada9bfde72247ff6573c23fd19ee06d9d38  {LEGACY_PACKAGE}\n")
    expect(historical.run(), 1, "no project release with Wi-Fi update support")
    historical.old()

    stale = fixture(work / "stale")
    stale.serve()
    stale.state.write_bytes(stale.original_state.replace(b"2025.10-3", b"2025.10-10"))
    newer_state = stale.state.read_bytes()
    expect(stale.run(), 0, "Keeping installed KOReader 2025.10-10")
    assert stale.state.read_bytes() == newer_state
    assert (stale.storage / FIRST).read_bytes() == BASE[FIRST]
    stale.clean()


def usb_adoption(work, fixture):
    for established in (False, True):
        # The newer USB record wins even if the device has an older Wi-Fi state.
        manual = fixture(work / f"manual-{established}", established=established)
        usb_files = BASE | {FIRST: b"first from USB"}
        for name, data in usb_files.items():
            write(manual.storage / name, data)
        usb_release = f"{'1' * 64}  koreader-kindlehf-v2025.10-6.zip\n"
        write(manual.storage / MANUAL_STATE, usb_release.encode() + lines(usb_files).encode())
        manual.serve()
        expect(manual.run(), 0, "Keeping installed KOReader 2025.10-6")
        assert (manual.storage / FIRST).read_bytes() == usb_files[FIRST]
        manual.serve(package="koreader-kindlehf-v2025.10-7.zip")
        expect(manual.run(), 0, "KOReader 2025.10-7 installed")
        expect(manual.run(), 0, "KOReader 2025.10-7 is already installed")
        assert not (manual.storage / RETIRED).exists()
        manual.clean()


def usb_rollback(work, fixture):
    usb_rollback = fixture(work / "usb-rollback")
    usb_files = BASE | {FIRST: b"first from rolled back USB release"}
    usb_release = f"{'1' * 64}  koreader-kindlehf-v2025.10-8.zip\n"
    usb_record = usb_release.encode() + lines(usb_files).encode()
    usb_rollback.state.write_bytes(usb_rollback.original_state.replace(b"2025.10-3", b"2025.10-9"))
    write(usb_rollback.storage / MANUAL_STATE, usb_record)
    for name, data in usb_files.items():
        write(usb_rollback.storage / name, data)
    usb_rollback.serve(package="koreader-kindlehf-v2025.10-7.zip")
    expect(usb_rollback.run(), 0, "Keeping installed KOReader 2025.10-8")
    assert (usb_rollback.storage / FIRST).read_bytes() == usb_files[FIRST]
    usb_rollback.serve(package="koreader-kindlehf-v2025.10-10.zip")
    expect(usb_rollback.run(), 0, "KOReader 2025.10-10 installed")
    expect(usb_rollback.run(), 0, "KOReader 2025.10-10 is already installed")
    assert not (usb_rollback.storage / RETIRED).exists()
    usb_rollback.clean()

    stale_usb = fixture(work / "stale-usb-after-wifi")
    stale_usb.state.write_bytes(stale_usb.original_state.replace(b"2025.10-3", b"2025.10-9"))
    write(stale_usb.storage / MANUAL_STATE, usb_record)
    stale_usb.serve(package="koreader-kindlehf-v2025.10-8.zip")
    expect(stale_usb.run(), 0, "Keeping installed KOReader 2025.10-9")
    assert (stale_usb.storage / FIRST).read_bytes() == BASE[FIRST]

    # One matching file is insufficient to adopt the older USB release.
    write(stale_usb.storage / FIRST, usb_files[FIRST])
    write(stale_usb.storage / SECOND, b"local modification")
    stale_usb.serve(package="koreader-kindlehf-v2025.10-10.zip")
    expect(stale_usb.run(), 1, f"Local file differs from the release: {FIRST}")
    assert (stale_usb.storage / FIRST).read_bytes() == usb_files[FIRST]
    assert (stale_usb.storage / SECOND).read_bytes() == b"local modification"
    stale_usb.clean()


def legacy_manifest(work, fixture, payload):
    # Older USB installs have no installed release record or copied manifest. Only
    # bytes in a verified released manifest can be adopted in that case.
    legacy_hash = "400394bcfffb2ed882fc28baf4b87d3f6956a79d497538b295d1bc52bc1a0efc"
    untracked = fixture(work / "manual-before-manifest", established=False)
    write(untracked.storage / FIRST, BASE[FIRST])
    known_zip = untracked.assets / "koreader-kindlehf-v2025.10-6.zip"
    archive(known_zip, {FIRST: BASE[FIRST]})
    untracked.driver.write_text(untracked.driver.read_text().replace(
        legacy_hash, sha256(known_zip.read_bytes()).hexdigest()))
    untracked.serve(package="koreader-kindlehf-v2025.10-7.zip")
    expect(untracked.run(), 0, "KOReader 2025.10-7 installed")
    assert (untracked.storage / FIRST).read_bytes() == payload[FIRST]
    untracked.clean()
