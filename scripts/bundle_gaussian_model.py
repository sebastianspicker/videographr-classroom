"""Xcode resource phase: optionally compile and bundle the verified models, with no network access."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

from prepare_gaussian_model import MODELS, ROOT, PinnedModel, members, verify, verify_companions

# SHARP needs a newer Core ML format than the app's own minimum; the app checks this at run time.
DEPLOYMENT_TARGETS = {"depth": "17.0", "sharp": "18.0"}
# The only names this script ever removes. Earlier builds bundled the package itself.
REPLACEABLE = (
    "DepthAnythingV2SmallF16.mlpackage", "DepthAnythingV2SmallF16.mlmodelc",
    "SharpMobile.mlpackage", "SharpMobile.mlmodelc",
)


def compiled_name(model: PinnedModel) -> str:
    return f"{Path(model.name).stem}.mlmodelc"


def remove_bundled(resources: Path, name: str) -> None:
    """Remove one known model entry from a built app bundle, and nothing else."""
    if name not in REPLACEABLE or not any(part.endswith(".app") for part in resources.parts):
        raise ValueError(f"Refusing to remove {resources / name}")
    target = resources / name
    if target.is_symlink():
        target.unlink()
    elif target.exists():
        shutil.rmtree(target)


def installed_model(key: str, directory: Path) -> Path | None:
    """The verified package, or None when it is absent or only partly copied."""
    model = MODELS[key]
    source = directory / model.name
    if not source.exists() and not source.is_symlink():
        return None
    if not source.is_symlink() and set(model.files) - members(source):
        print(f"warning: {source} is incomplete and will not be bundled. Remove it and run python3 scripts/prepare_gaussian_model.py --model {key}.")
        return None
    verify(source, model.files)
    try:
        verify_companions(model, directory)
    except ValueError as error:
        raise ValueError(f"{error}. Run python3 scripts/prepare_gaussian_model.py --model {key}.") from error
    return source


def compile_model(package: Path, output: Path, deployment_target: str) -> Path:
    subprocess.run(
        ["xcrun", "coremlcompiler", "compile", str(package), str(output), "--platform", "iOS", "--deployment-target", deployment_target],
        check=True, stdout=subprocess.DEVNULL,
    )
    return output / f"{package.stem}.mlmodelc"


def bundle_model(key: str, directory: Path, resources: Path) -> bool:
    """Replace whatever an earlier or interrupted build left. Returns whether the bundle has this model."""
    model = MODELS[key]
    names = (model.name, compiled_name(model))
    package = installed_model(key, directory)
    if package is None:
        for name in names:
            remove_bundled(resources, name)
        return False
    with tempfile.TemporaryDirectory(prefix="videographr-model-") as temporary:
        compiled = compile_model(package, Path(temporary), DEPLOYMENT_TARGETS[key])
        for name in names:
            remove_bundled(resources, name)
        # The terms go first, so that no bundled model lacks them.
        for companion in model.companions:
            shutil.copyfile(directory / companion, resources / companion)
        shutil.copytree(compiled, resources / compiled_name(model))
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("resources", type=Path, help="App bundle resource directory supplied by Xcode.")
    options = parser.parse_args()
    resources = options.resources.resolve()
    if not any(part.endswith(".app") for part in resources.parts):
        raise ValueError("Resource destination must be inside a built .app bundle.")
    resources.mkdir(parents=True, exist_ok=True)
    if bundle_model("depth", ROOT / "Models", resources):
        print("Compiled and bundled the verified local depth model.")
    else:
        print("warning: Local depth model missing; devices that cannot run SHARP have no perspective view. Run python3 scripts/prepare_gaussian_model.py before building to include it.")
    if bundle_model("sharp", ROOT / "Models", resources):
        print("warning: This build contains SHARP, which is licensed for non-commercial research only. Before passing it on, read the SHARP section in RELEASING.md.")
    for filename in ("DepthAnythingV2-LICENSE.txt", "DepthAnythingV2-NOTICE.txt"):
        shutil.copyfile(ROOT / "App" / "Unterrichtsvideographie" / "Resources" / filename, resources / filename)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
