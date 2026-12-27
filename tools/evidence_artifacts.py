"""Resolve exact artifact IDs per producing job, including partial Actions reruns."""
import json
import os
import subprocess

PROFILES = ("compact", "paperwhite12", "paperwhite12-landscape")
UI = "Interface"
STATE = "Saved state and dialog transitions"
REPLAY = "ui-replay-evidence"


def records(endpoint, key):
    pages = json.loads(subprocess.check_output([
        "gh", "api", "--paginate", "--slurp", endpoint + "?per_page=100",
    ]))
    return [record for page in pages for record in page[key]]


def resolve(run, attempt, groups, fetch=records):
    # Walk back by job, never by file. A missing upload from a rerun is fatal.
    pending = {f"{job} ({profile})" for job in (UI, STATE) for profile in PROFILES}
    attempts = {}
    for number in range(attempt, 0, -1):
        seen = set()
        for job in fetch(f"{run}/attempts/{number}/jobs", "jobs"):
            # Reusable workflows prepend the caller job name.
            name = job["name"].split(" / ")[-1]
            if name in seen:
                raise ValueError(f"duplicate producer {name}")
            if name not in pending:
                continue
            if job["conclusion"] != "success":
                raise ValueError(f"unsuccessful producer {name} in attempt {number}")
            seen.add(name)
            attempts[name] = job.get("run_attempt", number)
            pending.remove(name)
        if not pending:
            break
    if pending:
        raise ValueError(f"missing producers: {sorted(pending)}")

    artifacts = {}
    for item in fetch(f"{run}/artifacts", "artifacts"):
        artifacts.setdefault(item["name"], []).append(item)
    result = {}
    for group in groups:
        # Replay and Review come from Interface, even though the archive joins
        # them with the retained state of the other job for each profile.
        producer = STATE if group == "ui-state-evidence" else UI
        ids = []
        # The 110-cycle budget is defined for the two Paperwhite orientations.
        profiles = PROFILES[1:] if group == "window-budget-evidence" else PROFILES
        for profile in profiles:
            number = attempts[f"{producer} ({profile})"]
            name = f"{group}-{profile}-{number}"
            matches = artifacts.get(name, [])
            if len(matches) != 1 or matches[0]["expired"]:
                raise ValueError(f"missing, expired or ambiguous artifact: {name}")
            ids.append(str(int(matches[0]["id"])))
        result[group] = ",".join(ids)
    return result


if __name__ == "__main__":
    import sys

    run = f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/runs/{int(os.environ['GITHUB_RUN_ID'])}"
    outputs = resolve(run, int(os.environ["GITHUB_RUN_ATTEMPT"]), sys.argv[1:])
    with open(os.environ["GITHUB_OUTPUT"], "a") as stream:
        for key, value in outputs.items():
            print(f"{key}={value}", file=stream)
