"""Map protected UI states to their independently required observations."""

from delivery.proof.contracts import catalog_keys
from validate_ui_registry import CHECKS


CONTRACT = "ui.surface-coverage"


def states_of(registry):
    return {f"{surface['id']}/{state['id']}": state for surface in registry["surfaces"] for state in surface["states"]}


def validate_assurance(catalog, registry, assurance):
    if set(assurance) != {"version", "requiredStates", "bindings"} or assurance["version"] != 1:
        raise ValueError("Unsupported UI assurance registry")
    registered = states_of(registry)
    protected = assurance["requiredStates"]
    if not isinstance(protected, dict):
        raise ValueError("UI state assurance needs an independent required-check inventory")
    missing = protected.keys() - registered.keys()
    unexpected = registered.keys() - protected.keys()
    if missing or unexpected:
        raise ValueError(f"UI state inventory changed. Missing {sorted(missing)}. Unreviewed {sorted(unexpected)}.")
    for key, checks in protected.items():
        required = {"semantic"}.union(*(proof["checks"] for proof in registered[key]["evidence"]))
        if set(checks) != required or len(checks) != len(required) or required - CHECKS:
            raise ValueError(f"UI state required checks changed for {key}")
    profiles = {}
    for contract, case, profile in catalog_keys(catalog, []):
        profiles.setdefault(f"{contract}/{case}", set()).add(profile)
    for state, bindings in assurance["bindings"].items():
        if state not in registered or not bindings:
            raise ValueError(f"Unknown or empty UI evidence bindings for {state}")
        cases = set()
        for binding in bindings:
            case, checks = binding["case"], binding["checks"]
            if (set(binding) != {"case", "checks"} or case not in profiles or case in cases
                    or case.startswith(CONTRACT + "/") or not checks or set(checks) - CHECKS
                    or len(checks) != len(set(checks))):
                raise ValueError(f"Invalid UI evidence binding {state}: {binding}")
            cases.add(case)
    return registered, profiles


def blockers(report):
    return {
        profile: [state for state, finding in states.items() if finding["missing_checks"] or finding["gaps"]]
        for profile, states in report["profiles"].items()
    }
