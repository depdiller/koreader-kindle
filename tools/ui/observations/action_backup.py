"""Action backup observations for KindleHF regression tests."""



from ui.observations.action_settings import identity, verify_pinned
from ui.observations.evidence import require


BACKUP_ERRORS = {
    "mixed": "BACKUP_REPLACE_LOST_OPTED_OUT_KEY",
    "missing": "BACKUP_MISSING_CHAT_SILENT",
    "partial": "BACKUP_PARTIAL_REPORTED_AS_SUCCESS",
}


def backup_observations(path, scenario, regression):
    lines = path.read_text().splitlines()
    prefix = "BACKUP_RESTORE\t" + scenario + "\t"
    values = {}
    for line in lines:
        if line.startswith(prefix):
            key, value = line[len(prefix):].split("\t", 1)
            require(key not in values, f"{path}: duplicate {key}")
            values[key] = value
    require({"result", "profile", "settings-key", "index-present-book", "index-missing-book"} <= values.keys(),
            f"{path}: missing restore measurements")
    marker = "BACKUP_SAFE_OK\t" + scenario
    if regression:
        require(sum(line.endswith(": " + BACKUP_ERRORS[scenario]) for line in lines) == 1 and marker not in lines,
                f"{path}: incorrect historical failure")
        return BACKUP_ERRORS[scenario]
    require(lines.count(marker) == 1 and "stack traceback:" not in lines, f"{path}: restore incomplete")
    if scenario == "partial":
        require(values["result"] == "false" and values["rolled-back"] == "true"
                and int(values["write-failure-count"]) > 0 and values["first-durable"] != values["failing-location"]
                and values["profile"] == "current" and values["index-present-book"] == "current-present-book"
                and values["settings-key"] == "current-fake-key", f"{path}: invalid rollback")
    elif scenario == "mixed":
        require(values["result"] == "true" and values["settings-key"] == "current-fake-key"
                and values["config-key"] == "current-file-fake-key" and values["profile"] == "archive",
                f"{path}: incorrect restore or excluded keys")
    else:
        require(values["result"] == "true" and "Skipped chats for missing document: " in values["warnings"]
                and values["missing-sidecar-unchanged"] == "true", f"{path}: missing document handling")
    return "PASS"


def compact_evidence(directory, side, ref, archive, environment):
    pinned = directory / ("pinned-" + side)
    regression = side == "base"
    metadata = identity(pinned, "compact", ref, archive)
    require(all(metadata.get(k) == v for k, v in environment.items()), "Wrong pinned action renderer")
    verify_pinned(pinned, "compact", regression)
    paths = [pinned / name for name in ("runner.json", "profile.json", "run.log", "write.tsv", "read.tsv",
                                        "delete-action.png", "assistant-settings.png")]
    backup = directory.parents[1] / "assistant-backup"
    archive_name = "checked-baseline" if regression else "checked-package"
    report = backup / "distributions.txt"
    lines = [line.split(maxsplit=1) for line in report.read_text().splitlines()]
    require(len(lines) == 2 and sum(digest == metadata["distribution_sha256"]
            and name.endswith("/" + archive_name + "/kindle.zip") for digest, name in lines) == 1,
            f"{archive_name}: invalid backup source")
    paths.append(report)
    outcomes = {"pinned": "WRONG_PINNED_ACTION" if regression else "PASS"}
    for scenario in BACKUP_ERRORS:
        path = backup / f"{archive_name}-{scenario}.log"
        outcomes[scenario] = backup_observations(path, scenario, regression)
        paths.append(path)
    return outcomes, paths
