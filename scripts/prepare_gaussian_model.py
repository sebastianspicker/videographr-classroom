"""Install the optional, pinned local perspective models; never used by the app at runtime."""

from __future__ import annotations

import argparse
import hashlib
import tempfile
import urllib.request
from collections.abc import Mapping
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REVISION = "cfef6f6f2a70783dedc0bfae40cecbc2052285d3"
MODEL_NAME = "DepthAnythingV2SmallF16.mlpackage"
BASE_URL = f"https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/{REVISION}/{MODEL_NAME}"
FILES = {
    "Manifest.json": (617, "2883ae290c48fe916dc5ececac03a7d847fa277165a49ef5652fa1d2b9cb55f7"),
    "Data/com.apple.CoreML/model.mlmodel": (399433, "44ac97a3efcfd52113183fb2862ff59cd0368e9ec2e30a90a54980dd11407042"),
    "Data/com.apple.CoreML/weights/weight.bin": (49419072, "fa60d9b6a155734f59029ebb882fd54e549bfaee3539c1a9cbd2cbbab64a0fed"),
}
SHARP_REVISION = "7afd31c9f328428bda221b68ae9702c894f20e72"
SHARP_NAME = "SharpMobile.mlpackage"
SHARP_LICENSE = "SharpMobile-LICENSE.txt"
SHARP_REPOSITORY = f"https://huggingface.co/LiYanan2004/sharp-mobile/resolve/{SHARP_REVISION}"
SHARP_FILES = {
    "Manifest.json": (617, "52536af9b32e23a17f4c5a6f4b5fe2e979bece7407d2980ff907c5559e51644a"),
    "Data/com.apple.CoreML/model.mlmodel": (3710344, "63d3de640975f8b8d03aa9606056b80b97aba255caa5f1806235f61b14740d77"),
    "Data/com.apple.CoreML/weights/1-weight.bin": (133072960, "85d47a9d75549bac64fa430d1b28b8288d9272c3e92cd9830c0bb4f41aa39f31"),
    "Data/com.apple.CoreML/weights/2-weight.bin": (158098944, "26188a46fd859ac75df9893fdf56af053f01e1ef1e0efee92e97f96b5e0aec58"),
    "Data/com.apple.CoreML/weights/3-weight.bin": (53912128, "6cab7151a2fb4ed0c8de2656ee8e316be72b9adce0be58207ea2eb2fe9d8b79a"),
    "Data/com.apple.CoreML/weights/4-weight.bin": (27159872, "84fdce9c9c9c7eabb8d0fb39489e5217666297db91c84c3b6cd391f266c23054"),
}
SHARP_NOTICE = """\
SHARP is a research model. Its weights are licensed for non-commercial scientific research and
academic development only; product development and commercial use are excluded. This download is a
modified third-party version of Apple's model. Do not commit it to this repository. Passing it on is
limited to research and needs the license, the attribution below and a disclosure of the changes. The full terms are installed next to the model as SharpMobile-LICENSE.txt.
Apple Machine Learning Research Model is licensed under the Apple Machine Learning Research Model
License Agreement."""
DOWNLOAD_CHUNK_BYTES = 1024 * 1024


@dataclass(frozen=True)
class PinnedModel:
    """One package with the size and SHA-256 digest of every member."""

    name: str
    base_url: str
    files: Mapping[str, tuple[int, str]]
    notice: str = ""
    # Files installed beside the package: local name to (address, size, digest).
    companions: Mapping[str, tuple[str, int, str]] = field(default_factory=dict)


MODELS = {
    "depth": PinnedModel(MODEL_NAME, BASE_URL, FILES),
    "sharp": PinnedModel(
        SHARP_NAME, f"{SHARP_REPOSITORY}/{SHARP_NAME}", SHARP_FILES, SHARP_NOTICE,
        {SHARP_LICENSE: (f"{SHARP_REPOSITORY}/LICENSE", 34220, "e8c28c0184777a10b0a2cbb91aa4ffb46e2ad905a0cced19b3f9596b501d042e")},
    ),
}


def copy_exact_response(response, output, expected_size: int, relative: str) -> None:
    """Copy exactly the pinned member size without allowing excess disk writes."""
    written = 0
    while True:
        remaining = expected_size - written
        chunk = response.read(min(DOWNLOAD_CHUNK_BYTES, remaining + 1))
        if not chunk:
            break
        if len(chunk) > remaining:
            raise ValueError(f"Model hash/size mismatch: {relative}")
        output.write(chunk)
        written += len(chunk)
    if written != expected_size:
        raise ValueError(f"Model hash/size mismatch: {relative}")


def members(package: Path) -> set[str]:
    """Files of the package; Finder adds .DS_Store when somebody opens the folder."""
    return {
        path.relative_to(package).as_posix()
        for path in package.rglob("*")
        if path.is_file() and path.name != ".DS_Store"
    }


def verify(package: Path, files: Mapping[str, tuple[int, str]] = FILES) -> None:
    if package.is_symlink():
        raise ValueError("Model package must not be a symbolic link.")
    actual = members(package)
    if actual != set(files):
        raise ValueError("Model package membership does not match the pinned package.")
    for relative, (size, digest) in files.items():
        path = package / relative
        if path.is_symlink() or any(parent.is_symlink() for parent in path.parents if parent != package.parent):
            raise ValueError(f"Model member must not be a symbolic link: {relative}")
        verify_file(path, size, digest, relative)


def verify_file(path: Path, size: int, digest: str, relative: str) -> None:
    if path.stat().st_size != size:
        raise ValueError(f"Model hash/size mismatch: {relative}")
    # Xcode runs this with the system Python 3.9, which has no hashlib.file_digest.
    actual = hashlib.sha256()
    with path.open("rb") as content:
        while chunk := content.read(DOWNLOAD_CHUNK_BYTES):
            actual.update(chunk)
    if actual.hexdigest() != digest:
        raise ValueError(f"Model hash/size mismatch: {relative}")


def verify_companions(model: PinnedModel, directory: Path) -> None:
    for name, (_, size, digest) in model.companions.items():
        path = directory / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Model companion file is missing: {name}")
        verify_file(path, size, digest, name)


def download(address: str, destination: Path, size: int, relative: str) -> None:
    print(f"Downloading {relative}", flush=True)
    request = urllib.request.Request(address, headers={"User-Agent": "Videographr-model-setup"})
    with urllib.request.urlopen(request, timeout=120) as response, destination.open("wb") as output:
        copy_exact_response(response, output, size, relative)


def install_companions(model: PinnedModel, directory: Path) -> None:
    directory.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="perspective-model-", dir=directory) as temporary:
        for name, (address, size, digest) in model.companions.items():
            staged = Path(temporary) / name
            download(address, staged, size, name)
            verify_file(staged, size, digest, name)
            staged.replace(directory / name)


def install(model: PinnedModel, directory: Path) -> None:
    package = directory / model.name
    # The licence goes first, so that no installed package lacks its terms.
    install_companions(model, directory)
    with tempfile.TemporaryDirectory(prefix="perspective-model-", dir=directory) as temporary:
        staged = Path(temporary) / model.name
        for relative, (size, _) in model.files.items():
            destination = staged / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            download(f"{model.base_url}/{relative}", destination, size, relative)
        verify(staged, model.files)
        # Do not overwrite an existing installation, including a concurrent setup.
        if package.exists():
            verify(package, model.files)
        else:
            staged.rename(package)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", choices=sorted(MODELS), default="depth",
                        help="depth: small depth model (Apache-2.0, default). sharp: SHARP splat model (non-commercial research only).")
    parser.add_argument("--verify", action="store_true", help="Verify installed files without network access.")
    options = parser.parse_args()
    model = MODELS[options.model]
    directory = ROOT / "Models"
    package = directory / model.name
    if model.notice:
        print(model.notice, flush=True)
    if package.exists() or options.verify:
        verify(package, model.files)
        if not options.verify and any(not (directory / name).exists() for name in model.companions):
            install_companions(model, directory)
        verify_companions(model, directory)
        print(f"Verified {package}")
        return 0
    install(model, directory)
    print(f"Installed and verified {package}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
