from __future__ import annotations

import contextlib
import hashlib
import io
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

# Xcode runs the script by path, so it imports its sibling without the package name.
sys.path.insert(0, str(Path(__file__).resolve().parent))

import bundle_gaussian_model as bundle
import prepare_gaussian_model as prepare

CONTENT = {"Manifest.json": b"manifest", "Data/weight.bin": b"weights"}
FILES = {name: (len(data), hashlib.sha256(data).hexdigest()) for name, data in CONTENT.items()}


def fake_compile(package: Path, output: Path) -> Path:
    compiled = output / bundle.COMPILED_NAME
    compiled.mkdir()
    (compiled / "weight.bin").write_bytes((package / "Data/weight.bin").read_bytes())
    return compiled


class BundleModelTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name).resolve()
        self.source = root / "Models" / prepare.MODEL_NAME
        self.resources = root / "Test.app"
        self.resources.mkdir()
        self.compiled = self.resources / bundle.COMPILED_NAME
        for patch in (
            mock.patch.dict(prepare.FILES, FILES, clear=True),
            mock.patch.object(bundle, "compile_model", side_effect=fake_compile),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def install(self, names=tuple(CONTENT)) -> None:
        for name in names:
            path = self.source / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(CONTENT[name])

    def leave_stale_bundle(self) -> None:
        for name in bundle.REPLACEABLE:
            (self.resources / name).mkdir()
            (self.resources / name / "partial.bin").write_bytes(b"x")
        (self.resources / "Assets.car").write_bytes(b"keep")

    def run_bundle(self) -> bool:
        with contextlib.redirect_stdout(io.StringIO()):
            return bundle.bundle_model(self.source, self.resources)

    def test_model_is_compiled_into_the_bundle(self) -> None:
        self.install()
        self.assertTrue(self.run_bundle())
        self.assertEqual([path.name for path in self.resources.iterdir()], [bundle.COMPILED_NAME])

    def test_leftovers_are_replaced(self) -> None:
        self.install()
        self.leave_stale_bundle()
        self.assertTrue(self.run_bundle())
        self.assertEqual([path.name for path in self.compiled.iterdir()], ["weight.bin"])
        self.assertFalse((self.resources / prepare.MODEL_NAME).exists())
        self.assertTrue((self.resources / "Assets.car").exists())

    def test_build_without_a_model_removes_leftovers_only(self) -> None:
        self.leave_stale_bundle()
        self.assertFalse(self.run_bundle())
        self.assertEqual([path.name for path in self.resources.iterdir()], ["Assets.car"])

    def test_partly_copied_package_counts_as_missing(self) -> None:
        self.install(["Manifest.json"])
        self.assertFalse(self.run_bundle())
        self.assertFalse(self.compiled.exists())

    def test_finder_metadata_is_ignored(self) -> None:
        self.install()
        (self.source / ".DS_Store").write_bytes(b"finder")
        self.assertTrue(self.run_bundle())

    def test_wrong_checksum_still_fails(self) -> None:
        self.install()
        (self.source / "Data/weight.bin").write_bytes(b"WEIGHTS")
        with self.assertRaisesRegex(ValueError, "hash/size mismatch"):
            self.run_bundle()

    def test_only_known_names_inside_an_app_bundle_can_be_removed(self) -> None:
        with mock.patch.object(bundle.shutil, "rmtree") as rmtree:
            for folder, name in (
                (self.resources.parent, bundle.COMPILED_NAME),
                (self.resources, "Assets.car"),
                (self.resources, ".."),
                (self.resources, ""),
            ):
                with self.assertRaisesRegex(ValueError, "Refusing"):
                    bundle.remove_bundled(folder, name)
            rmtree.assert_not_called()


if __name__ == "__main__":
    unittest.main()
