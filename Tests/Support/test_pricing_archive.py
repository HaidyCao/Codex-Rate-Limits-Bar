"""Behavioral regressions for archive corruption and misleading provenance."""
import copy
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Integration"))
from verify_pricing_archive import ARCHIVE, REPOSITORY, SOURCE_PATH, validate_archive


class PricingArchiveTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="codex-archive-tests-")
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.archive = self.root / "archive"
        shutil.copytree(ARCHIVE, self.archive)
        self.builtin = self.root / "pricing.json"
        shutil.copyfile(REPOSITORY / SOURCE_PATH, self.builtin)
        self.manifest_path = self.archive / "manifest.json"
        self.manifest = json.loads(self.manifest_path.read_text())

    def save(self):
        self.manifest_path.write_text(json.dumps(self.manifest))

    def validate(self):
        return validate_archive(self.archive, self.builtin)

    def keepOnlySnapshot(self, entry):
        for older in self.manifest["snapshots"]:
            if older["id"] == entry["id"]:
                continue
            (self.archive / older["file"]).unlink()
            for evidence in older.get("evidenceFiles", {}).values():
                (self.archive / evidence["file"]).unlink()
        self.manifest.update(current=entry["id"], snapshots=[entry])
        self.builtin.write_bytes((self.archive / entry["file"]).read_bytes())

    def addContentSnapshot(self):
        """Prepare a new rate and its review in one uncommitted fixture tree."""
        entry = copy.deepcopy(self.manifest["snapshots"][-1])
        document = json.loads(self.builtin.read_text())
        document["api"]["version"] = "2026-10-07.2"
        document["api"]["models"]["gpt-6.1-sol"]["input"] = 3
        entry["api"]["version"] = document["api"]["version"]
        entry["id"] = f"api-{document['api']['version']}_credits-{document['credits']['version']}"
        entry["file"] = f"cards/{entry['id']}.json"
        raw = (json.dumps(document, indent=2) + "\n").encode()
        (self.archive / entry["file"]).write_bytes(raw)
        self.builtin.write_bytes(raw)
        entry["sha256"] = hashlib.sha256(raw).hexdigest()
        entry["sourceCommit"] = None
        entry["evidenceFiles"] = {}
        for source in entry["repositoryEvidence"]:
            relative = f"evidence/{entry['id']}/{source.replace('/', '__')}.txt"
            path = self.archive / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(f"Synthetic review of {entry['id']} in {source}; not official price evidence.\n")
            entry["evidenceFiles"][source] = {"file": relative, "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
        self.manifest["schemaVersion"] = 2
        self.manifest["snapshots"].append(entry)
        self.manifest["current"] = entry["id"]
        self.save()
        return entry

    def testPriceAndReviewCanValidateTogetherBeforeTheirFirstCommit(self):
        entry = self.addContentSnapshot()
        before = {str(p): p.read_bytes() for p in self.root.rglob("*") if p.is_file()}
        result = self.validate()
        self.assertEqual(result[-1][0], entry["id"])
        self.assertIsNone(entry["sourceCommit"])
        self.assertFalse((self.root / ".git").exists())
        self.assertEqual(before, {str(p): p.read_bytes() for p in self.root.rglob("*") if p.is_file()})

    def testCapturedReviewCannotChangeAfterArchival(self):
        entry = self.addContentSnapshot()
        path = self.archive / entry["evidenceFiles"]["docs/pricing.md"]["file"]
        path.write_text("Different conclusion\n")
        with self.assertRaisesRegex(ValueError, "Evidence SHA-256 mismatch"):
            self.validate()

    def testUncommittedSnapshotRequiresCompleteCapturedEvidence(self):
        entry = self.addContentSnapshot()
        del entry["evidenceFiles"]["TODO.md"]
        self.save()
        with self.assertRaisesRegex(ValueError, "Evidence inventory mismatch"):
            self.validate()

    def testLegacySchemaCannotSilentlyLoseCommitProvenance(self):
        entry = next(entry for entry in self.manifest["snapshots"] if entry["sourceCommit"] is not None)
        self.keepOnlySnapshot(entry)
        self.manifest["schemaVersion"] = 1
        self.save()
        self.validate()
        entry["sourceCommit"] = None
        self.save()
        with self.assertRaisesRegex(ValueError, "Invalid commit"):
            self.validate()

    def testVersionTwoRetainsCommitRequirementsForHistoricalEntries(self):
        self.addContentSnapshot()
        self.manifest["snapshots"][0]["sourceCommit"] = "not-a-commit"
        self.save()
        with self.assertRaisesRegex(ValueError, "Invalid commit"):
            self.validate()

    def testCapturedEvidenceRejectsMissingFilesSymlinksAndCrossSnapshotPaths(self):
        entry = self.addContentSnapshot()
        captured = entry["evidenceFiles"]["TODO.md"]
        path = self.archive / captured["file"]
        original = path.read_bytes()
        path.unlink()
        with self.assertRaisesRegex(ValueError, "Missing archive file"):
            self.validate()
        outside = self.root / "review.txt"
        outside.write_bytes(original)
        path.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, "Symlink"):
            self.validate()
        path.unlink()
        path.write_bytes(original)
        captured["file"] = "../review.txt"
        self.save()
        with self.assertRaisesRegex(ValueError, "Evidence path mismatch"):
            self.validate()

    def testUnlistedEvidenceIsRejected(self):
        entry = self.addContentSnapshot()
        (self.archive / f"evidence/{entry['id']}/extra.txt").write_text("Unlisted review")
        with self.assertRaisesRegex(ValueError, "evidence inventory differs"):
            self.validate()

    def testContentSnapshotSurvivesNewerReviewAndRollback(self):
        self.addContentSnapshot()
        # The working documents can evolve; the archived review must stay frozen.
        (self.root / "TODO.md").write_text("A later working review\n")
        self.validate()
        old = self.manifest["snapshots"][0]
        self.manifest["current"] = old["id"]
        self.builtin.write_bytes((self.archive / old["file"]).read_bytes())
        self.save()
        result = self.validate()
        self.assertEqual(len(result), len(self.manifest["snapshots"]))

    def testCLIReportsContentIntegrityWithoutClaimingGitProvenance(self):
        entry = self.addContentSnapshot()
        # A source-only fixture has no .git, and needs no invented commit hash.
        self.keepOnlySnapshot(entry)
        self.save()
        result = subprocess.run([sys.executable, str(Path(__file__).resolve().parents[1] / "Integration/verify_pricing_archive.py"),
                                 "--archive", str(self.archive), "--builtin", str(self.builtin)],
                                text=True, capture_output=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("0 with source commits, 1 content snapshots", result.stdout)
        self.assertIn("Git provenance not checked", result.stdout)

    def testValidArchiveIsReadOnlyAndKeepsUnknownEffectiveDates(self):
        before = {str(p): p.read_bytes() for p in self.root.rglob("*") if p.is_file()}
        result = self.validate()
        self.assertEqual(len(result), len(self.manifest["snapshots"]))
        for entry in self.manifest["snapshots"]:
            for kind in ("api", "credits"):
                self.assertIsNone(entry[kind]["effectiveFrom"])
                self.assertIsNone(entry[kind]["effectiveTo"])
        self.assertEqual(before, {str(p): p.read_bytes() for p in self.root.rglob("*") if p.is_file()})

    def testChangedHistoricalPriceFailsItsFingerprint(self):
        entry = self.manifest["snapshots"][0]
        path = self.archive / entry["file"]
        document = json.loads(path.read_text())
        next(iter(document["api"]["models"].values()))["input"] += 1
        path.write_text(json.dumps(document))
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            self.validate()

    def testRepeatedCreditVersionCannotHideDifferentPricesBehindNewHash(self):
        versions = {}
        for entry in self.manifest["snapshots"]:
            version = entry["credits"]["version"]
            if version in versions:
                break
            versions[version] = entry
        else:
            self.fail("Fixture must retain at least one repeated credit version")
        path = self.archive / entry["file"]
        document = json.loads(path.read_text())
        next(iter(document["credits"]["models"].values()))["output"] += 1
        path.write_text(json.dumps(document))
        entry["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
        self.save()
        with self.assertRaisesRegex(ValueError, "Conflicting credits version"):
            self.validate()

    def testBuiltinEditNeedsAnArchivedCurrentSnapshot(self):
        self.builtin.write_bytes(self.builtin.read_bytes() + b"\n")
        with self.assertRaisesRegex(ValueError, "Current archive differs"):
            self.validate()

    def testDuplicateSnapshotsAreRejected(self):
        self.manifest["snapshots"].append(self.manifest["snapshots"][0])
        self.save()
        with self.assertRaisesRegex(ValueError, "Duplicate snapshot"):
            self.validate()

    def testMissingCardIsRejected(self):
        (self.archive / self.manifest["snapshots"][0]["file"]).unlink()
        with self.assertRaisesRegex(ValueError, "Missing archive file"):
            self.validate()

    def testUnlistedCardIsRejected(self):
        (self.archive / "cards/orphan.json").write_text("{}")
        with self.assertRaisesRegex(ValueError, "inventory differs"):
            self.validate()

    def testSymlinkCannotSubstituteAnArchivedCard(self):
        card = self.archive / self.manifest["snapshots"][0]["file"]
        outside = self.root / "outside.json"
        card.rename(outside)
        card.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, "Symlink"):
            self.validate()

    def testMisleadingMetadataIsRejected(self):
        changes = [
            ("version", "2099-01-01.1", "version mismatch"),
            ("verifiedAt", "2000-01-01", "verifiedAt mismatch"),
            ("effectiveFrom", "2026-10-07", "unknown effective periods"),
            ("effectiveTo", "2027-01-01", "unknown effective periods"),
        ]
        original = self.manifest_path.read_text()
        for key, value, message in changes:
            with self.subTest(field=key):
                self.manifest = json.loads(original)
                self.manifest["snapshots"][0]["api"][key] = value
                self.save()
                with self.assertRaisesRegex(ValueError, message):
                    self.validate()

    def testEvidenceCannotInventReviewOrChangeSource(self):
        for key, value, message in [
            ("reviewedOn", "2026-10-07", "cannot claim a review date"),
            ("sources", ["https://example.com/unsupported"], "Sources mismatch"),
            ("summary", "", "Missing evidence summary"),
        ]:
            with self.subTest(field=key):
                evidence = self.manifest["snapshots"][0]["api"]["evidence"]
                before = evidence[key]
                evidence[key] = value
                self.save()
                with self.assertRaisesRegex(ValueError, message):
                    self.validate()
                evidence[key] = before

    def testInvalidDatesAndUnknownFieldsFailClosed(self):
        self.manifest["snapshots"][0]["archivedOn"] = "2026-02-30"
        self.save()
        with self.assertRaises(ValueError):
            self.validate()
        self.manifest["unexpected"] = True
        self.save()
        with self.assertRaisesRegex(ValueError, "Invalid fields: manifest"):
            self.validate()

    def testCurrentMustReferenceAnEntry(self):
        self.manifest["current"] = "missing"
        self.save()
        with self.assertRaisesRegex(ValueError, "Current snapshot is missing"):
            self.validate()

    def testDuplicateJSONKeysAndNonfiniteValuesAreRejected(self):
        for text, message in [(' {"schemaVersion":1,"schemaVersion":2}', "Duplicate JSON key"),
                              (' {"schemaVersion":NaN}', "Non-finite JSON")]:
            with self.subTest(text=text):
                self.manifest_path.write_text(text)
                with self.assertRaisesRegex(ValueError, message):
                    self.validate()

    def testCLIReportsFailureWithoutTraceback(self):
        self.manifest["current"] = "missing"
        self.save()
        result = subprocess.run([sys.executable, str(Path(__file__).resolve().parents[1] / "Integration/verify_pricing_archive.py"),
                                 "--archive", str(self.archive), "--builtin", str(self.builtin)],
                                text=True, capture_output=True, timeout=15)
        self.assertEqual(result.returncode, 1)
        self.assertIn("Current snapshot is missing", result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
