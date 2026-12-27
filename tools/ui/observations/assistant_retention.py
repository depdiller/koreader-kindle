"""Assistant retention observations for KindleHF regression tests."""

from pathlib import Path
from typing import TypedDict

from ui.observations.evidence import require


Record = tuple[str, ...]


class RenderEnvironment(TypedDict):
    profile: str
    width: int
    height: int
    dpi: int
    arch: str
    appimage_sha256: str
    core: str


class Observation(TypedDict):
    revision: str
    distribution_sha256: str
    environment: RenderEnvironment
    states: dict[str, list[Record]]


def read_trace(path: Path) -> dict[str, list[Record]]:
    trace: dict[str, list[Record]] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        event, *fields = line.split("\t")
        require(bool(event and fields), f"Invalid startup observation: {line!r}")
        trace.setdefault(event, []).append(tuple(fields))
    return trace


def check_trace(path: Path, failing: bool) -> dict[str, list[Record]]:
    trace = read_trace(path)
    schedules = trace.pop("schedule")
    require(schedules == [(owner, delay) for owner in ("direct", "manager", "ordinary", "manager-after-ordinary")
                          for delay in ("0.5", "2", "5")],
            f"Missing or reordered file registration deadlines: {schedules}")
    routes = trace.pop("reader")
    require(routes == [("direct", "true"), ("ordinary", "true")], f"Both open routes must reach a real Reader: {routes}")
    before = trace.pop("before-close")
    require(before == [("direct", "5"), ("ordinary", "0.5,2,5")],
            f"Close must exercise queued work after a retry and before the first attempt: {before}")
    after = trace.pop("after-close")
    pending = dict(before)
    require(after == [(route, pending[route] if failing else "", "true", "true")
                      for route in ("direct", "ordinary")],
            f"Reader close did not detach the UI and {'reproduce' if failing else 'cancel'} its queued work: {after}")
    attempts = trace.pop("attempt")
    expected_attempts = {
        "direct": [("1", "true", "false", "true"), ("2", "true", "true", "true")],
        "ordinary": [],
    }
    if failing:
        expected_attempts["direct"].append(("3", "false", "true", "true"))
        expected_attempts["ordinary"] = [("1", "false", "false", "true"),
                                        ("2", "false", "true", "true"), ("3", "false", "true", "true")]
    for manager in ("manager", "manager-after-ordinary"):
        expected_attempts[manager] = [("1", "true", "false", "true"),
                                      ("2", "true", "true", "true"), ("3", "true", "true", "true")]
    for owner, expected in expected_attempts.items():
        require([entry[1:] for entry in attempts if entry[0] == owner] == expected,
                f"Unexpected registration attempts for {owner}: {attempts}")
    require(len(attempts) == sum(map(len, expected_attempts.values())), f"Unexpected registration owner: {attempts}")
    collections = trace.pop("collect")
    expected_gc = [(route, checkpoint, retained, retained, pending[route] if failing and checkpoint == "early" else "")
                   for route in ("direct", "ordinary") for checkpoint in ("early", "late")
                   for retained in (str(failing and (checkpoint == "early" or route == "direct")).lower(),)]
    require(collections == expected_gc, f"Closed Reader or plugin has unexpected retained state: {collections}")
    history = trace.pop("history")
    require(history == [("direct", "true", "true")], f"The active Reader lost its History action or file: {history}")
    file_dialog = trace.pop("file-dialog")
    owner = "closed-direct-reader" if failing else "active-manager"
    require(file_dialog == [(owner, "true")], f"Unexpected owner or file for the FileManager action: {file_dialog}")
    multi_select = trace.pop("multi-select")
    require(multi_select == [(owner, "2", "true")],
            f"The multi-select callback lost its active FileManager or selected files: {multi_select}")
    require(not trace, f"Unexpected startup observations: {sorted(trace)}")
    return {"schedules": schedules, "reader_routes": routes, "before_close": before, "after_close": after,
            "attempts": attempts, "collected_state": collections, "reader_history": history,
            "file_dialog": file_dialog, "multi_select": multi_select}
