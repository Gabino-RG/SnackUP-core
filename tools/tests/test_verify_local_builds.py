"""Local build consistency tests, isolated from app data and any database."""
import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("local_builds", ROOT / "tools/verify_local_builds.py")
builds = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(builds)


class BuildConsistencyTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="snackup-build-test-")
        self.addCleanup(self.temporary.cleanup)
        self.repo = Path(self.temporary.name)
        for name in builds.SOURCE_DIRECTORIES:
            directory = self.repo / name
            directory.mkdir(parents=True)
            (directory / "source.txt").write_text("source", encoding="utf-8")
        for name in builds.SOURCE_FILES:
            (self.repo / name).write_text("locked-dependency", encoding="utf-8")
        (self.repo / "deploy").mkdir()
        shutil.copyfile(ROOT / "deploy/check_web_build.py", self.repo / "deploy/check_web_build.py")
        self.snapshot = self.repo / "build/source-snapshot.json"
        builds.snapshot(self.repo, self.snapshot)
        self.staging = self.repo / "build/staging"
        for portal, policy in builds.PORTALS.items():
            directory = self.staging / portal
            (directory / "assets").mkdir(parents=True)
            (directory / "canvaskit").mkdir()
            sources = {
                "index.html": '<base href="/"><script src="flutter_bootstrap.js"></script><script src="snackup-push.js"></script>',
                "flutter_bootstrap.js": 'const config={useLocalCanvasKit:true};load("main.dart.js")',
                "flutter.js": "engine", "main.dart.js": policy["api"],
                "assets/FontManifest.json": "[]", "assets/AssetManifest.bin": "assets",
                "canvaskit/test.wasm": "test-fixture", "snackup-push.js": "bridge", "snackup-push-sw.js": "worker",
            }
            for name, text in sources.items():
                (directory / name).write_text(text, encoding="utf-8")
            builds.record(self.repo, directory, portal, self.snapshot, "test-only")

    def test_same_batch_and_sources_pass(self):
        result = builds.check(self.repo, build_root=self.staging)
        self.assertEqual(result["status"], "passed")
        self.assertEqual(result["scope"], "local-consistency-only")
        self.assertEqual(result["portals"], ["users", "kitchen", "administration"])

    def test_changed_student_source_is_rejected(self):
        (self.repo / "lib/source.txt").write_text("new-code")
        with self.assertRaisesRegex(builds.BuildError, "desactualizado"):
            builds.check(self.repo, build_root=self.staging)

    def test_changed_staff_dependency_is_rejected(self):
        (self.repo / "app/pubspec.lock").write_text("new-version")
        with self.assertRaisesRegex(builds.BuildError, "desactualizado"):
            builds.check(self.repo, build_root=self.staging)

    def test_build_outputs_and_docs_are_not_source_inputs(self):
        (self.repo / "README.md").write_text("documentation")
        (self.repo / "build/runtime.log").write_text("runtime")
        self.assertEqual(builds.check(self.repo, build_root=self.staging)["status"], "passed")

    def test_changed_compiled_asset_is_rejected(self):
        (self.staging / "kitchen/main.dart.js").write_text("/api/legacy/v1/ changed")
        with self.assertRaisesRegex(builds.BuildError, "cambiaron"):
            builds.check(self.repo, build_root=self.staging)

    def test_missing_asset_is_rejected(self):
        (self.staging / "administration/snackup-push.js").unlink()
        with self.assertRaisesRegex(builds.BuildError, "inválido"):
            builds.check(self.repo, build_root=self.staging)

    def test_swapped_portal_is_rejected_even_with_valid_assets(self):
        config = self.repo / "private-config.json"
        config.write_text(json.dumps({"students_web": str(self.staging / "users"),
                                     "kitchen_web": str(self.staging / "administration"),
                                     "administration_web": str(self.staging / "kitchen")}))
        with self.assertRaisesRegex(builds.BuildError, "no corresponde"):
            builds.check(self.repo, config=config)

    def test_mixed_batches_are_rejected(self):
        alternate = self.repo / "build/another-snapshot.json"
        builds.snapshot(self.repo, alternate)
        builds.record(self.repo, self.staging / "users", "users", alternate)
        with self.assertRaisesRegex(builds.BuildError, "lotes diferentes"):
            builds.check(self.repo, build_root=self.staging)

    def test_source_change_during_build_does_not_replace_manifest(self):
        manifest = self.staging / "users" / builds.MANIFEST
        original = manifest.read_bytes()
        (self.repo / "web/source.txt").write_text("changed while compiling")
        with self.assertRaisesRegex(builds.BuildError, "durante la compilación"):
            builds.record(self.repo, self.staging / "users", "users", self.snapshot)
        self.assertEqual(manifest.read_bytes(), original)

    def test_unmanaged_build_requires_recompilation(self):
        (self.staging / "users" / builds.MANIFEST).unlink()
        with self.assertRaisesRegex(builds.BuildError, "build_integrated_local"):
            builds.check(self.repo, build_root=self.staging)

    def test_unknown_config_fields_are_not_echoed_or_required(self):
        config = self.repo / "private-config.json"
        config.write_text(json.dumps({"database_url": "PRIVATE-DSN-DO-NOT-ECHO", **{
            policy["config"]: str(self.staging / portal) for portal, policy in builds.PORTALS.items()}}))
        result = builds.check(self.repo, config=config)
        self.assertNotIn("PRIVATE-DSN", json.dumps(result))

    def test_relative_build_path_is_rejected(self):
        config = self.repo / "private-config.json"
        config.write_text(json.dumps({"students_web": "relative/web"}))
        with self.assertRaisesRegex(builds.BuildError, "absolutas"):
            builds.check(self.repo, config=config)


if __name__ == "__main__":
    unittest.main()
