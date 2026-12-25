"""Reproducible local checks of the perspective view; synthetic pictures only, no downloads.

Checks package geometry, AVFoundation/Core ML generation, the production Metal renderer against a
CPU reference and, with --quality, moved views against ray-traced ground truth. MTKView lifecycle
and the iOS app remain separate checks.
"""

from __future__ import annotations

import argparse
import platform
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from prepare_gaussian_model import MODELS, ROOT, verify

CHECKS = ROOT / "scripts" / "gaussian_checks"
APP = ROOT / "App" / "Unterrichtsvideographie" / "Reflect"
FLAGS = ["-target", f"{platform.machine()}-apple-macos15.0",
         "-strict-concurrency=complete", "-warnings-as-errors"]
GENERATOR = [APP / "GaussianFrameGenerator.swift", APP / "GaussianInference.swift"]
RENDERER = [APP / "GaussianShaders.swift", APP / "GaussianRenderer.swift"]
# Kept between runs, so that only changed sources are built again.
PACKAGE_BUILD = ROOT / ".build" / "gaussian-checks"
ROOMS = ("classroom", "seminar", "hall")
BENCH = [CHECKS / name for name in ("ClassroomFixture.swift", "SplatRasterizer.swift", "SplatScenes.swift", "BenchViews.swift")]


def run(arguments: list[str], *, allowed: tuple[int, ...] = (0,), capture: bool = False) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(arguments, check=False, cwd=ROOT, text=True, capture_output=capture, timeout=240)
    if result.returncode not in allowed:
        if capture:
            print(result.stdout, end="")
            print(result.stderr, end="")
        raise subprocess.CalledProcessError(result.returncode, arguments)
    return result


def compile_model(package: Path, output: Path) -> str:
    run(["xcrun", "coremlcompiler", "compile", str(package), str(output), "--platform", "macOS", "--deployment-target", "15.0"], capture=True)
    return str(output / f"{package.stem}.mlmodelc")


def build_package() -> tuple[Path, list[str]]:
    """Builds the real package. Returns the folder of its modules and its object files."""
    build = ["swift", "build", "--disable-sandbox", "--scratch-path", str(PACKAGE_BUILD),
             "--target", "ExperimentalResearch", "-Xswiftc", "-strict-concurrency=complete", "-Xswiftc", "-warnings-as-errors"]
    run(build)
    products = Path(run([*build, "--show-bin-path"], capture=True).stdout.strip())
    objects: list[str] = []
    for target in ("GuidanceEngine", "SessionCore", "ExperimentalResearch"):
        aggregate = products / f"{target}.o"
        target_objects = [aggregate] if aggregate.exists() else sorted((products / f"{target}.build").glob("*.o"))
        if not target_objects:
            raise RuntimeError(f"No linkable SwiftPM object files for {target}")
        objects.extend(str(path) for path in target_objects)
    return (products / "Modules" if (products / "Modules").exists() else products), objects


def check(options: argparse.Namespace, present: dict[str, Path], scratch: Path) -> None:
    print("Checking real package modules and production sources.", flush=True)
    modules, objects = build_package()

    def compile_check(name: str, sources: list[Path]) -> str:
        executable, main_file = scratch / name, CHECKS / f"{name}.swift"
        # Whole pictures on the processor need it; it drops the messages of failed preconditions.
        optimize = ["-O"] if name in ("QualityBench", "RenderSmoke") else []
        library = ["-parse-as-library"] if "@main" in main_file.read_text() else []
        run(["swiftc", *FLAGS, *optimize, *library, "-I", str(modules), *map(str, sources), str(main_file), *objects, "-o", str(executable)])
        return str(executable)

    playback_core = scratch / "PlaybackCore.swift"
    playback_core.write_text((APP / "ReflectionPlaybackModel.swift").read_text().split("func reflectionTimecode", 1)[0])
    checks: dict[str, list[Path]] = {
        "GeometrySmoke": [], "CreateVideo": [], "LaunchSmoke": GENERATOR, "PlaybackSmoke": [playback_core],
        "MetalSmoke": RENDERER, "PipelineSmoke": GENERATOR, "RenderSmoke": GENERATOR + RENDERER + BENCH,
    }
    if options.quality:
        checks = {"QualityBench": GENERATOR + BENCH}
    # Independent compilers; a few at a time keep the computer usable.
    with ThreadPoolExecutor(max_workers=3) as pool:
        programs = {name: pool.submit(compile_check, name, sources) for name, sources in checks.items()}
        models = {name: pool.submit(compile_model, package, scratch) for name, package in present.items()}
        program = {name: job.result() for name, job in programs.items()}
        model = {name: job.result() for name, job in models.items()}
    if "sharp" not in model:
        print("SKIP: SHARP; optional pinned model absent or --skip-model selected.", flush=True)
    bench = [model.get("depth", "-"), model.get("sharp", "-"), str(scratch) if options.keep_artifacts else "-"]
    processor = ["processor"] if options.processor_only else []
    if options.quality:
        # One process per room: SHARP needs about 1.6 GB in each.
        with ThreadPoolExecutor(max_workers=len(ROOMS)) as pool:
            jobs = [pool.submit(run, [program["QualityBench"], *bench, room, *processor], capture=True) for room in ROOMS]
        # Every room reports before a failure ends the run; run() prints the output of a failed one.
        for job in jobs:
            if job.exception() is None:
                print(job.result().stdout, end="", flush=True)
        for job in jobs:
            job.result()
        return

    run([program["GeometrySmoke"]])
    run([program["LaunchSmoke"]])
    video = scratch / "synthetic-rotated.mp4"
    run([program["CreateVideo"], str(video)])
    run([program["PlaybackSmoke"], str(video)])
    metal = run([program["MetalSmoke"]], allowed=(0, 2))
    if metal.returncode == 2 and options.require_metal:
        raise RuntimeError("Metal device required but unavailable.")
    if "depth" in model:
        landscape, widescreen = scratch / "synthetic-landscape.mp4", scratch / "synthetic-widescreen.mp4"
        lens = scratch / "synthetic-lens.mov"
        run([program["CreateVideo"], str(landscape), "320", "240", "unrotated"])
        run([program["CreateVideo"], str(widescreen), "384", "216", "unrotated"])
        run([program["CreateVideo"], str(lens), "320", "240", "unrotated", "24"])
        run([program["PipelineSmoke"], model["depth"], str(video), str(landscape), str(widescreen), str(lens), *processor])
        if metal.returncode == 0:
            run([program["RenderSmoke"], *bench, *processor])
    else:
        print("SKIP: model inference and rendered source comparison; optional pinned model absent or --skip-model selected.")
    print("Gaussian checks passed; this does not prove UIKit/iOS integration.", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--require-model", action="store_true", help="Fail rather than skip inference if the depth model is absent.")
    group.add_argument("--skip-model", action="store_true", help="Run geometry, launch/missing-model and shader checks only.")
    parser.add_argument("--require-metal", action="store_true", help="Fail if there is no GPU instead of explicitly skipping render checks.")
    parser.add_argument("--quality", action="store_true", help="Only measure moved views of synthetic rooms; needs no GPU and no video encoder.")
    parser.add_argument("--processor-only", action="store_true", help="Run the models without GPU and Neural Engine, for example in a sandbox.")
    parser.add_argument("--keep-artifacts", action="store_true", help="Retain synthetic videos, PNGs and binaries in the reported temporary directory.")
    options = parser.parse_args()
    if platform.system() != "Darwin":
        parser.error("Apple AVFoundation/Core ML/Metal checks require macOS.")
    present = {name: ROOT / "Models" / model.name for name, model in MODELS.items()}
    present = {name: package for name, package in present.items() if package.exists() and not options.skip_model}
    if (options.require_model or options.quality) and "depth" not in present:
        parser.error("Pinned depth model missing; run scripts/prepare_gaussian_model.py separately.")
    for name, package in present.items():
        verify(package, MODELS[name].files)
    if options.keep_artifacts:
        scratch = Path(tempfile.mkdtemp(prefix="videographr-gaussian-checks-"))
        try:
            check(options, present, scratch)
        finally:
            print(f"Synthetic artifacts retained: {scratch}")
    else:
        with tempfile.TemporaryDirectory(prefix="videographr-gaussian-checks-") as temporary:
            check(options, present, Path(temporary))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired, RuntimeError, ValueError) as error:
        print(f"Gaussian checks FAILED: {error}")
        raise SystemExit(1)
