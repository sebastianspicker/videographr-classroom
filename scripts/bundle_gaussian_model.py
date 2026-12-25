"""Xcode resource phase: optionally compile and bundle a verified model, with no network access."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

from prepare_gaussian_model import FILES, MODEL_NAME, ROOT, members, verify

COMPILED_NAME = f"{Path(MODEL_NAME).stem}.mlmodelc"
# The only names this script ever removes. Earlier builds bundled the package itself.
REPLACEABLE = (MODEL_NAME, COMPILED_NAME)


def remove_bundled(resources: Path, name: str) -> None:
    """Remove one known model entry from a built app bundle, and nothing else."""
    if name not in REPLACEABLE or not any(part.endswith(".app") for part in resources.parts):
        raise ValueError(f"Refusing to remove {resources / name}")
    target = resources / name
    if target.is_symlink():
        target.unlink()
    elif target.exists():
        shutil.rmtree(target)


def installed_model(source: Path) -> Path | None:
    """The verified package, or None when it is absent or only partly copied."""
    if not source.exists() and not source.is_symlink():
        return None
    if not source.is_symlink() and set(FILES) - members(source):
        print(f"warning: {source} is incomplete and will not be bundled. Remove it and run python3 scripts/prepare_gaussian_model.py.")
        return None
    verify(source)
    return source


def compile_model(package: Path, output: Path) -> Path:
    subprocess.run(
        ["xcrun", "coremlcompiler", "compile", str(package), str(output), "--platform", "iOS", "--deployment-target", "17.0"],
        check=True, stdout=subprocess.DEVNULL,
    )
    return output / COMPILED_NAME


def bundle_model(source: Path, resources: Path) -> bool:
    """Replace whatever an earlier or interrupted build left. Returns whether the bundle has a model."""
    model = installed_model(source)
    if model is None:
        for name in REPLACEABLE:
            remove_bundled(resources, name)
        return False
    with tempfile.TemporaryDirectory(prefix="videographr-model-") as temporary:
        compiled = compile_model(model, Path(temporary))
        for name in REPLACEABLE:
            remove_bundled(resources, name)
        shutil.copytree(compiled, resources / COMPILED_NAME)
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("resources", type=Path, help="App bundle resource directory supplied by Xcode.")
    options = parser.parse_args()
    resources = options.resources.resolve()
    if not any(part.endswith(".app") for part in resources.parts):
        raise ValueError("Resource destination must be inside a built .app bundle.")
    resources.mkdir(parents=True, exist_ok=True)
    if bundle_model(ROOT / "Models" / MODEL_NAME, resources):
        print("Compiled and bundled the verified local perspective model.")
    else:
        print("warning: Local perspective model missing; experimental Gaussian generation will be unavailable. Run python3 scripts/prepare_gaussian_model.py before building to include it.")
    for filename in ("DepthAnythingV2-LICENSE.txt", "DepthAnythingV2-NOTICE.txt"):
        shutil.copyfile(ROOT / "App" / "Unterrichtsvideographie" / "Resources" / filename, resources / filename)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
