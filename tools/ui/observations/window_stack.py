"""Window stack observations for KindleHF regression tests."""

from pathlib import Path

from ui.observations.evidence import require


STACKS = {"translate": ("translation", "original", "menu", "find"),
          "dictionary": ("dictionary", "card", "passage"),
          "assistant": ("assistant", "selection")}


Record = tuple[str, ...]


def check_trace(path: Path, width: int, height: int, startup_probe: bool = False) -> dict[str, object]:
    trace: dict[str, list[Record]] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        event, *fields = line.split("\t")
        require(bool(event and fields), f"Invalid stack observation {line!r}")
        trace.setdefault(event, []).append(tuple(fields))

    def single(event: str) -> Record:
        rows = trace.pop(event)
        require(len(rows) == 1, f"Expected one stack observation for {event}, got {len(rows)}")
        return rows[0]

    closes = trace.pop("close")
    require(len(closes) == 9, f"Missing or repeated route: {closes}")
    expected_cases = [(route, str(i), "manager" if i % 2 == 0 else "owner")
                      for route in STACKS for i in range(1, 4)]
    reading_position = None
    for (route, index, mode), observation in zip(expected_cases, closes, strict=True):
        require(observation[:3] == (route, index, mode), f"Unexpected close entry {observation}")
        opened, closed, remaining, reader_on_top, before, after, history, final_history = observation[3:]
        expected = STACKS[route]
        require(tuple(opened.split(",")) == expected and tuple(closed.split(",")) == expected[::-1]
                and remaining == "" and reader_on_top == "true", f"Wrong removal order or detached modal: {observation}")
        require(bool(before) and before == after and int(history) >= 0 and history == final_history,
                f"Window cascade changed reading position or navigation history: {observation}")
        if reading_position is None:
            reading_position = (before, history)
        require((before, history) == reading_position, f"Reading position drifted between routes: {observation}")
    cleanup = trace.pop("cleanup")
    require(cleanup == [("dictionary", str(i), "0", "true", "true", "true", "true") for i in range(1, 4)]
            + [("assistant", str(i), "true", "true") for i in range(1, 4)],
            f"Lookup or Assistant retained window slots, a preview request or a preview image: {cleanup}")
    transient, names = single("retained-results")
    early_windows = names.split(",") if names else []
    expected_early = {f"assistant-{window}-{i}" for window in STACKS["assistant"] for i in range(1, 4)}
    require(len(set(early_windows)) == int(transient) == len(early_windows)
            and set(early_windows) <= expected_early,
            f"Unexpected translation, Dictionary or Assistant windows survived closing: {names}")
    require(single("retained-results-late") == ("0", ""), "Closed result windows remain after deferred callbacks")

    rotation = single("rotation")
    require(rotation == (*map(str, (width, height, height, width, height, width, height, width)), "true", "true"),
            f"Rotation replaced or misplaced X-Ray windows: {rotation}")
    restored = single("restored")
    xray_position = single("xray-position")
    require(restored[:2] == (str(width), str(height)) and restored[2:] == xray_position and xray_position != reading_position,
            f"Expected a different page before rotation and the same page after restoring orientation: {restored}")
    xray = single("xray-close")
    require(xray[:4] == ("reader,xray,detail", "detail,xray,reader", "", "true") and xray[4] in ("true", "false")
            and xray[5:] == ("true", "true"),
            f"Reader close retained X-Ray windows or changed position: {xray}")
    xray_path, other_tasks = single("xray-task-reader-path")
    late = single("xray-after-deadline")
    after_tasks, = single("xray-reader-tasks")
    require(xray_path == "" and late[0] == "false" and late[2] in ("true", "false") and late[3:] == ("false", "true"),
            f"X-Ray still reaches the closed Reader, queued an action, or reopened a window: {xray_path}, {late}")
    startup = {}
    if startup_probe:
        require(other_tasks.startswith("main.lua:310:root.self.") and after_tasks.startswith("main.lua:310:root.self.")
                and late[1] == "true", f"KOAssistant startup callback did not retain the closed Reader: {other_tasks}, {late}")
        callback = single("startup-callback")
        require(callback == ("true", "true", "true"), f"Startup job did not finish on the detached Reader: {callback}")
        require(single("startup-post-deadline") == ("false", ""), "Reader was still held after the startup callback ran")
        startup = {"task_path_after_close": other_tasks, "task_path_after_xray_deadline": after_tasks,
                   "callback": {"closed_reader": True, "already_registered": True, "returned_success": True}}
    else:
        require(other_tasks == after_tasks == "" and late[1] == "false",
                f"{path}: Scheduled work or another owner retained the closed Reader: "
                f"at close {other_tasks!r}, after deadline {after_tasks!r}, state {late}")
    reopened = single("reopened")
    require(reopened == restored[2:], f"Reopening the book lost position or navigation history: {reopened}")
    require(not trace, f"Unexpected stack observations: {sorted(trace)}")
    return {"closed": closes, "cleanup": cleanup, "retained_results": 0, "rotation": rotation, "restored": restored,
            "xray_close": {"opened": xray[0], "closed": xray[1], "action_pending_before_close": True, "reader_detached": True},
            "xray_after_deadline": {"action_pending": False, "reader_retained": startup_probe, "browser_detached": True},
            "reopened": reopened, **startup}
