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
TERMS = b"research only"
MODELS = {
    "depth": prepare.PinnedModel(prepare.MODEL_NAME, "", FILES),
    "sharp": prepare.PinnedModel(
        prepare.SHARP_NAME, "", FILES,
        companions={prepare.SHARP_LICENSE: ("", len(TERMS), hashlib.sha256(TERMS).hexdigest())},
    ),
}
COMPILED = {key: bundle.compiled_name(model) for key, model in MODELS.items()}


def fake_compile(package: Path, output: Path, deployment_target: str) -> Path:
    compiled = output / f"{package.stem}.mlmodelc"
    compiled.mkdir()
    (compiled / "weight.bin").write_bytes((package / "Data/weight.bin").read_bytes())
    return compiled


class BundleModelTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name).resolve()
        self.models = root / "Models"
        self.resources = root / "Test.app"
        self.resources.mkdir()
        patches = (
            mock.patch.dict(bundle.MODELS, MODELS, clear=True),
            mock.patch.object(bundle, "compile_model", side_effect=fake_compile),
        )
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)

    def install(self, key: str = "depth", names=tuple(CONTENT), *, terms: bool = True) -> Path:
        package = self.models / MODELS[key].name
        for name in names:
            path = package / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(CONTENT[name])
        if terms:
            for name in MODELS[key].companions:
                (self.models / name).write_bytes(TERMS)
        return package

    def leave_stale_bundle(self) -> None:
        for name in bundle.REPLACEABLE:
            (self.resources / name).mkdir()
            (self.resources / name / "partial.bin").write_bytes(b"x")
        (self.resources / "Assets.car").write_bytes(b"keep")

    def run_bundle(self, key: str = "depth") -> bool:
        with contextlib.redirect_stdout(io.StringIO()):
            return bundle.bundle_model(key, self.models, self.resources)

    def bundled(self) -> set[str]:
        return {path.name for path in self.resources.iterdir()}

    def test_every_replaceable_name_belongs_to_a_pinned_model(self) -> None:
        expected = {name for model in MODELS.values() for name in (model.name, bundle.compiled_name(model))}
        self.assertEqual(set(bundle.REPLACEABLE), expected)
        self.assertEqual(set(bundle.DEPLOYMENT_TARGETS), set(MODELS))

    def test_model_is_compiled_into_the_bundle(self) -> None:
        self.install()
        self.assertTrue(self.run_bundle())
        self.assertEqual(self.bundled(), {COMPILED["depth"]})

    def test_sharp_is_bundled_with_its_terms(self) -> None:
        self.install("sharp")
        self.assertTrue(self.run_bundle("sharp"))
        self.assertEqual(self.bundled(), {COMPILED["sharp"], prepare.SHARP_LICENSE})

    def test_sharp_without_its_terms_fails(self) -> None:
        self.install("sharp", terms=False)
        with self.assertRaisesRegex(ValueError, "companion file is missing"):
            self.run_bundle("sharp")
        self.assertEqual(self.bundled(), set())

    def test_leftovers_are_replaced(self) -> None:
        self.install()
        self.leave_stale_bundle()
        self.assertTrue(self.run_bundle())
        self.assertEqual([path.name for path in (self.resources / COMPILED["depth"]).iterdir()], ["weight.bin"])
        self.assertFalse((self.resources / prepare.MODEL_NAME).exists())
        self.assertTrue((self.resources / "Assets.car").exists())

    def test_build_without_models_removes_leftovers_only(self) -> None:
        self.leave_stale_bundle()
        self.assertFalse(self.run_bundle("depth"))
        self.assertEqual(self.bundled(), {prepare.SHARP_NAME, COMPILED["sharp"], "Assets.car"})
        self.assertFalse(self.run_bundle("sharp"))
        self.assertEqual(self.bundled(), {"Assets.car"})

    def test_partly_copied_package_counts_as_missing(self) -> None:
        self.install(names=["Manifest.json"])
        self.assertFalse(self.run_bundle())
        self.assertEqual(self.bundled(), set())

    def test_finder_metadata_is_ignored(self) -> None:
        (self.install() / ".DS_Store").write_bytes(b"finder")
        self.assertTrue(self.run_bundle())

    def test_wrong_checksum_still_fails(self) -> None:
        (self.install() / "Data/weight.bin").write_bytes(b"WEIGHTS")
        with self.assertRaisesRegex(ValueError, "hash/size mismatch"):
            self.run_bundle()

    def test_only_known_names_inside_an_app_bundle_can_be_removed(self) -> None:
        with mock.patch.object(bundle.shutil, "rmtree") as rmtree:
            for folder, name in (
                (self.resources.parent, COMPILED["depth"]),
                (self.resources.parent, COMPILED["sharp"]),
                (self.resources, "Assets.car"),
                (self.resources, prepare.SHARP_LICENSE),
                (self.resources, ".."),
                (self.resources, ""),
            ):
                with self.assertRaisesRegex(ValueError, "Refusing"):
                    bundle.remove_bundled(folder, name)
            rmtree.assert_not_called()


if __name__ == "__main__":
    unittest.main()
