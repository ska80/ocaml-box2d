#!/usr/bin/env python3
"""Measure matched motion, active stacks, or contact and sensor reports."""

import argparse
import csv
import hashlib
import json
import math
import os
import platform
import shlex
import subprocess
import tempfile
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PHASES = (
    "native_ns",
    "capture_ns",
    "step_capture_ns",
    "copy_ns",
    "application_ns",
    "total_ns",
)
STABILITY_FIELDS = (
    "warm_drift_um",
    "warm_height_um",
    "warm_sine_ppm",
    "end_drift_um",
    "end_height_um",
    "end_sine_ppm",
)
RUN_FIELDS = (
    "checksum",
    "box2d_warm_bytes",
    "box2d_end_bytes",
    "snapshot_grows",
    "snapshot_requested_bytes",
    "snapshot_growth_ns",
    "output_create_ns",
    "ocaml_bytes",
    "minor_collections",
    "major_collections",
    "compactions",
    "copy_probe_calls",
    "copy_probe_bytes",
    "box2d_closed_bytes",
    *STABILITY_FIELDS,
    "warm_event_fingerprint",
    "end_event_fingerprint",
)
KEY = ("bodies", "mode", "run")


def run(argv, env, capture=False):
    return subprocess.run(
        [str(x) for x in argv],
        cwd=ROOT,
        env=env,
        check=True,
        text=True,
        capture_output=capture,
    )


def text(argv, env):
    return run(argv, env, capture=True).stdout.strip()


def linked_box2d(executable, env):
    for line in text(["ldd", executable], env).splitlines():
        words = line.split()
        if words and words[0].startswith("libbox2d.so") and words[1] == "=>":
            return Path(words[2]).resolve(strict=True)
    raise ValueError(f"{executable} does not load the Release Box2D shared library")


def cpu_list(text):
    try:
        cpus = [int(part) for part in text.split(",")]
    except ValueError as error:
        raise argparse.ArgumentTypeError(
            "use a comma-separated list of CPUs"
        ) from error
    if min(cpus) < 0 or len(cpus) != len(set(cpus)):
        raise argparse.ArgumentTypeError("CPU numbers must be nonnegative and distinct")
    return sorted(cpus)


def read_run(executable, args, count, env):
    process = run(
        [
            "taskset",
            "-c",
            ",".join(map(str, args.cpus)),
            executable,
            count,
            args.warmup,
            args.ticks,
            args.workers,
            args.active_percent,
            args.scene,
        ],
        env,
        capture=True,
    )
    if process.stderr:
        raise ValueError(f"Unexpected benchmark stderr: {process.stderr}")
    summary, *rows = csv.reader(process.stdout.splitlines())
    if (
        summary[0] != "summary"
        or len(summary) != 1 + len(RUN_FIELDS)
        or len(rows) != args.ticks
    ):
        raise ValueError(f"Malformed output from {executable}")
    samples = [tuple(int(n) for n in row) for row in rows]
    for row in samples:
        native, capture, step, copy, app, total = row
        if min(row) <= 0 or native + capture > step or step + copy + app != total:
            raise ValueError(f"Inconsistent timing from {executable}: {row}")
    return dict(zip(RUN_FIELDS, summary[1:])), samples


def cpu_model():
    for line in Path("/proc/cpuinfo").read_text().splitlines():
        if line.startswith("model name"):
            return line.partition(":")[2].strip()
    return platform.processor()


def write_statistics(path, samples):
    results = {}
    with path.open("w", newline="") as stream:
        output = csv.writer(stream)
        output.writerow(
            [
                "bodies",
                "mode",
                "phase",
                "samples",
                "p50_us",
                "p95_us",
                "p99_us",
                "max_us",
                "steps_per_second",
            ]
        )
        for (count, mode, phase), values in sorted(samples.items()):
            ordered = sorted(values)
            n = len(values)
            percentiles = [ordered[math.ceil(p * n / 100) - 1] for p in (50, 95, 99)]
            rates = n * 1e9 / sum(values)
            output.writerow(
                [
                    count,
                    mode,
                    phase,
                    n,
                    *(f"{v / 1000:.3f}" for v in percentiles),
                    f"{ordered[-1] / 1000:.3f}",
                    f"{rates:.2f}",
                ]
            )
            if phase == "step_capture_ns":
                results[count, mode] = percentiles[1]
    for count in sorted({key[0] for key in results}):
        ratio = results[count, "ocaml"] / results[count, "c"]
        print(f"{count} bodies: OCaml / C step + capture p95 = {ratio:.3f}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "output", type=Path, help="new directory for raw data and summary"
    )
    parser.add_argument("--box2d-prefix", type=Path, default=ROOT / ".box2d")
    affinity = parser.add_mutually_exclusive_group()
    affinity.add_argument("--cpu", type=int, help="single CPU (default 0)")
    affinity.add_argument("--cpus", type=cpu_list, help="comma-separated CPU set")
    parser.add_argument(
        "--scene", choices=("motion", "stacking", "events"), default="motion"
    )
    parser.add_argument("--workers", type=int, default=1)
    parser.add_argument("--active-percent", type=int, default=100)
    parser.add_argument("--bodies", type=int, nargs="+")
    parser.add_argument("--warmup", type=int, default=120)
    parser.add_argument("--ticks", type=int, default=1000)
    parser.add_argument("--runs", type=int, default=5)
    args = parser.parse_args()
    if args.bodies is None:
        args.bodies = {
            "motion": [1000, 10000, 50000],
            "stacking": [1000, 5000, 10000],
            "events": [500, 5000],
        }[args.scene]
    if (
        min(args.bodies) < 1
        or max(args.bodies) > 100000
        or len(set(args.bodies)) != len(args.bodies)
        or args.warmup < 2
        or args.ticks < 1
        or args.runs < 1
    ):
        parser.error("invalid benchmark sizes")
    if args.cpus is None:
        args.cpus = [0 if args.cpu is None else args.cpu]
    if not set(args.cpus) <= os.sched_getaffinity(0):
        parser.error("requested CPUs are not available")
    if not 1 <= args.workers <= min(32, len(args.cpus)):
        parser.error("workers must fit the selected CPU set and Box2D's worker limit")
    if not 0 <= args.active_percent <= 100:
        parser.error("active percent must be between 0 and 100")
    if args.scene != "motion" and args.active_percent != 100:
        parser.error("stacking and events require every dynamic body to be active")
    if args.scene == "events" and any(count % 4 for count in args.bodies):
        parser.error("the event scene needs a multiple of four visitors")
    prefix = args.box2d_prefix.resolve(strict=True)
    env = os.environ.copy()
    for key in (
        "PKG_CONFIG_LIBDIR",
        "PKG_CONFIG_SYSROOT_DIR",
        "PKG_CONFIG_ARGN",
        "LD_PRELOAD",
    ):
        env.pop(key, None)
    env.update(
        PKG_CONFIG_PATH=str(prefix / "lib/pkgconfig"),
        LD_LIBRARY_PATH=str(prefix / "lib"),
        LC_ALL="C",
    )
    pkg = env.get("PKG_CONFIG", "pkg-config")
    version = text([pkg, "--modversion", "box2d"], env)
    if (
        version != "3.2.0"
        or Path(text([pkg, "--variable=libdir", "box2d"], env)).resolve()
        != prefix / "lib"
    ):
        parser.error("expected the Box2D 3.2.0 Release install at --box2d-prefix")
    cflags = shlex.split(text([pkg, "--cflags", "box2d"], env))
    libs = shlex.split(text([pkg, "--libs", "box2d"], env))
    compiler = shlex.split(
        text(["dune", "exec", "--", "ocamlc", "-config-var", "c_compiler"], env)
    )
    native_flags = [
        "-std=c17",
        "-O3",
        "-DNDEBUG",
        "-ffp-contract=off",
        "-Wall",
        "-Wextra",
        "-Werror",
    ]
    run(["dune", "build", "--profile", "release", "@performance"], env)
    ocaml = ROOT / env.get("DUNE_BUILD_DIR", "_build") / "default/bench/free_motion.exe"
    args.output.mkdir(parents=True, exist_ok=False)
    measurements = defaultdict(list)
    reference = {}
    with tempfile.TemporaryDirectory(prefix="box2d-free-motion-") as build:
        c = Path(build) / "free_motion_native"
        run(
            [
                *compiler,
                *native_flags,
                *cflags,
                "-Isrc",
                "bench/free_motion_native.c",
                "src/registry.c",
                *libs,
                "-lm",
                "-o",
                c,
            ],
            env,
        )
        library = linked_box2d(c, env)
        if library != linked_box2d(ocaml, env) or library.parent != prefix / "lib":
            raise ValueError("the two drivers load different Box2D libraries")
        host = platform.uname()._asdict()
        host.pop("node", None)
        metadata = {
            "host": host,
            "cpu": cpu_model(),
            "pinned_cpus": args.cpus,
            "ocaml": text(["dune", "exec", "--", "ocamlc", "-version"], env),
            "dune": text(["dune", "--version"], env),
            "compiler": text([*compiler, "--version"], env),
            "ocamlc_cflags": text(
                ["dune", "exec", "--", "ocamlc", "-config-var", "ocamlc_cflags"], env
            ),
            "c_flags": native_flags + cflags,
            "c_link_flags": libs,
            "box2d": version,
            "library": str(library),
            "library_sha256": hashlib.sha256(library.read_bytes()).hexdigest(),
            "ocaml_profile": "release",
            "scene": args.scene,
            "workers": args.workers,
            "active_percent": args.active_percent,
            "movement_rows": {
                count: count * args.active_percent // 100 for count in args.bodies
            },
            "substeps": 4,
            "dt": "1/60",
            "seed": None,
            "bodies": args.bodies,
            "warmup": args.warmup,
            "ticks": args.ticks,
            "runs": args.runs,
        }
        if args.scene == "events":
            metadata["shape_count"] = {count: 2 * count for count in args.bodies}
            metadata["rows_per_sensor_or_contact_family"] = {
                count: count // 4 for count in args.bodies
            }
        (args.output / "build.json").write_text(json.dumps(metadata, indent=2) + "\n")
        with (
            (args.output / "ticks.csv").open("w", newline="") as ticks_file,
            (args.output / "runs.csv").open("w", newline="") as runs_file,
        ):
            ticks_output = csv.writer(ticks_file)
            runs_output = csv.writer(runs_file)
            ticks_output.writerow([*KEY, "tick", *PHASES])
            runs_output.writerow([*KEY, *RUN_FIELDS])
            modes = [("c", c), ("ocaml", ocaml)]
            for count in args.bodies:
                for iteration in range(1, args.runs + 1):
                    order = modes if iteration % 2 else reversed(modes)
                    for mode, executable in order:
                        print(
                            f"{count} bodies, run {iteration}/{args.runs}: {mode}",
                            flush=True,
                        )
                        summary, rows = read_run(executable, args, count, env)
                        checksum = float(summary["checksum"])
                        stability = tuple(int(summary[key]) for key in STABILITY_FIELDS)
                        outcome = (
                            checksum,
                            stability,
                            summary["warm_event_fingerprint"],
                            summary["end_event_fingerprint"],
                        )
                        if not math.isfinite(
                            checksum
                        ) or outcome != reference.setdefault(count, outcome):
                            raise ValueError(
                                f"Fixture mismatch at {count} bodies in {mode}"
                            )
                        runs_output.writerow(
                            [
                                count,
                                mode,
                                iteration,
                                *(summary[field] for field in RUN_FIELDS),
                            ]
                        )
                        for tick, row in enumerate(rows, 1):
                            ticks_output.writerow([count, mode, iteration, tick, *row])
                        for phase, values in zip(PHASES, zip(*rows)):
                            measurements[count, mode, phase].extend(values)
    write_statistics(args.output / "summary.csv", measurements)


if __name__ == "__main__":
    main()
