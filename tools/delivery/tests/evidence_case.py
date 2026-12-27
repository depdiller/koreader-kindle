from pathlib import Path
import tempfile
import unittest

import dependencies
import regression_evidence as evidence


class EvidenceCase(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.catalog = evidence.read_json(evidence.CATALOG)
        self.schema = evidence.read_json(evidence.SCHEMA)
        self.artifacts = evidence.Artifacts(self.root)
        log = self.root / "host.log"
        log.write_text("test fixture\n")
        descriptor = self.descriptor(log)
        self.scope = ["runtime.module-install"]
        self.row = {
            "contract": self.scope[0],
            "case": "failed-bootstrap",
            "profile": "host",
            "mode": "candidate-only",
            "base": None,
            "input": {"fixture_sha256": "a" * 64},
            "candidate": {
                "status": "pass",
                "log": descriptor,
                "observables": [descriptor],
                "environment": "test fixture",
                "koreader_version": "v2025.10",
                "command_or_steps": "exercise missing module",
            },
            "comparison": descriptor,
            "oracle_version": "1",
            "normalization": [],
            "allowed_deltas": [],
            "base_absence_reason": "Vocabulary query module is introduced by this change",
        }

    def descriptor(self, path):
        return {"sha256": dependencies.sha256(path), "path": path.relative_to(self.root).as_posix()}

    def report(self, *rows, scope=None):
        scope = scope or self.scope
        keys = evidence.catalog_keys(self.catalog, scope)
        revision = {"commit": "b" * 40, "tree": "c" * 40, "dependency_lock_sha256": "d" * 64}
        return {
            "base": revision,
            "candidate": revision,
            "harness_commit": "e" * 40,
            "catalog_sha256": "f" * 64,
            "impact": {"method": "scoped", "contracts": scope,
                       "expected_keys_sha256": evidence.key_digest(keys), "reason": "test fixture"},
            "rows": list(rows),
            "version": 3,
            "phase": "pr",
        }

    def verify_rows(self, report, digests=None):
        evidence.verify_rows(report, self.catalog, self.artifacts, digests or {})
