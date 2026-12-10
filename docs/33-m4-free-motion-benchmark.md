# M4: Matched C and OCaml free motion

Beads issue: `ocaml-box2d-m4.3.1`.

The [driver](../scripts/bench-free-motion.py) runs separate [C](../bench/free_motion_native.c) and
[OCaml](../bench/free_motion.ml) programs against the same shared Box2D library. It verifies the
loaded library paths and compares the application checksum from every run of a given size.

Both programs build the same 1,000, 10,000, or 50,000 dynamic circles in the same order. The circles
have radius 0.25 m and density 1. They start on a grid with 3 m spacing and move at `(1.5, 0.25)`
m/s. The world uses one worker. Gravity, sleeping, and continuous collision are off.  Each step is
1/60 second with four substeps. This fixture uses no random seed and produces only movement events.

The C program copies the same fields through a reusable staging bank and into caller columns.  It
uses the same native-key registry implementation to resolve equivalent local body identities.  It
checks the other event families for emptiness. It does not use the binding's world or OCaml copy
entry points. Both application loops read each output row, check its identity, and sum the pose and
sleep fields. The resulting sums match; this is not a full-state comparison.

## Measurement procedure

Each process runs 120 warm-up ticks and 1,000 measured ticks. It does not write samples during the
timed loop. Five paired runs alternate which program goes first. Both processes run on CPU 0.  The
`CLOCK_MONOTONIC` clock measures native stepping, event capture, transfer, and application
processing. The complete tick includes all four phases.

The [benchmark-only wrappers](../bench/free_motion_probe.c) in the OCaml executable time the native
step and the time from the end of that step through publication and retired-shape cleanup. The outer
`World.step` measurement also includes validation, the gate, and runtime transitions. The C `step +
capture` measurement encloses the native step and its matching snapshot capture. Percentiles use the
nearest rank of 5,000 pooled samples per case.  Throughput divides the tick count by the total time
for that phase.

Box2D bytes come from `b2GetByteCount`. The drivers record native staging growth separately.  The
OCaml program records byte allocation with `Gc.allocated_bytes` and collection counts with
`Gc.quick_stat`. It also measures 1,000 copies of an already captured snapshot. These counters
exclude native `malloc` storage. The native counters do not represent total process memory.

## Reference build and results

Run date: 2026-12-10. Binding source: uncommitted benchmark files on `967e04c`. The host used Debian
13 x86-64, Linux `6.12.121+deb13-amd64`, an Intel Core i7-1165G7, locked OCaml 5.5.2, Dune 3.25.0,
and GCC 14.2.0. Both programs loaded single-precision Release Box2D `v3.2.0`, commit
`178495ba35695aefe9c321e569d2277f06db3b90`. The shared library's SHA-256 was
`79bd865259f0e8244a3710bc49dbb6c29091764af9d0c2f65b43e8f7cf4374f8`.

The [native build record](15-m0-evidence.md) describes the Release native flags. The C comparator
uses C17, `-O3 -DNDEBUG`, and `-ffp-contract=off`. The OCaml driver uses the Dune Release profile.
Its C compilation uses the locked compiler's `-O2 -fno-strict-aliasing -fwrapv -fPIC -pthread`
flags, C17, and `-ffp-contract=off` for the stubs. The driver records these details with each run.

### Step and capture

| Series | Bodies | Program | p50 (µs) | p95 (µs) | p99 (µs) | Max (µs) | Steps/s |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full | 1,000 | C | 167.155 | 453.593 | 609.467 | 1,726.878 | 4,805.50 |
| Full | 1,000 | OCaml | 173.858 | 465.699 | 575.562 | 2,722.631 | 4,569.58 |
| Full | 10,000 | C | 1,792.402 | 4,462.863 | 6,946.273 | 12,549.681 | 457.34 |
| Full | 10,000 | OCaml | 1,686.800 | 2,531.094 | 3,459.176 | 11,576.089 | 566.89 |
| Full | 50,000 | C | 9,364.269 | 14,215.429 | 20,564.868 | 59,373.684 | 103.83 |
| Full | 50,000 | OCaml | 9,675.146 | 15,333.493 | 22,132.588 | 32,053.048 | 100.89 |
| 10k confirmation | 10,000 | C | 2,823.857 | 6,113.047 | 8,621.373 | 21,244.810 | 306.51 |
| 10k confirmation | 10,000 | OCaml | 1,967.548 | 3,821.718 | 5,110.789 | 14,565.275 | 459.67 |

The full series gives OCaml-to-C p95 ratios of **1.027×**, **0.567×**, and **1.079×** across the
three sizes. The 10,000-body confirmation gives **0.625×**. Both final 10,000-body series are below
the provisional **1.10×** ceiling. Do not interpret these ratios as a solver speedup. The C
native-step p95 alone varied from 3,829 to 5,286 µs across the two final 10,000-body series.

The first development run used sampled GC counters, which did not report current allocation.  Its
time-only 10,000-body ratio was 1.1004×. The final series use live byte counts and include both
final measurements, not only the faster one. Tail latency varied even inside the native step. This
is not stable enough to resolve the release target without a quieter repeat.

### Components at 10,000 bodies

Full series, times in µs per tick. The percentile of a sum need not equal the sum of percentiles.

| Phase | C p50 | C p95 | OCaml p50 | OCaml p95 |
| --- | ---: | ---: | ---: | ---: |
| Native step | 1,570.946 | 3,829.394 | 1,434.884 | 2,087.668 |
| Snapshot capture | 228.025 | 659.096 | 254.401 | 541.300 |
| Caller-buffer transfer | 17.749 | 37.964 | 17.182 | 26.290 |
| Application processing | 19.480 | 47.549 | 68.779 | 116.033 |
| Complete tick | 1,831.818 | 4,546.879 | 1,777.313 | 2,644.227 |

### Allocation and warm-up

Every OCaml timed loop allocated 64,096 bytes over 1,000 ticks. The GC counters reported no minor or
major collections and no compactions in the measured interval. The 1,000-copy probe allocated 48,096
bytes for each row count. This includes measurement overhead and shows no allocation per movement
row.

| Bodies | Box2D bytes after warm-up | Bytes requested for two banks | C growth median (µs) | OCaml growth median (µs) |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 1,067,120 | 57,344 | 5.940 | 11.059 |
| 10,000 | 12,989,120 | 917,504 | 21.575 | 25.287 |
| 50,000 | 54,927,288 | 3,670,016 | 30.620 | 33.181 |

Both banks grow during warm-up. No bank grows during measurement. Box2D's byte count is unchanged at
the end of the loop and returns to zero after close. That is evidence for this fixture, not a
resource-churn or long-run memory result.

## Raw data and reproduction

The [timed samples](data/m4-free-motion-ticks.csv.gz), [per-run
counters](data/m4-free-motion-runs.csv), and [phase statistics](data/m4-free-motion-summary.csv)
include the full and confirmation series.  The compressed CSV contains 40,000 samples. The script
creates a new output directory with the raw CSV files and exact build metadata. From the repository
root, run it without another Dune build or benchmark active:

```sh
python3 scripts/bench-free-motion.py /tmp/free-motion
python3 scripts/bench-free-motion.py /tmp/free-motion-10k --bodies 10000
```

Use `--box2d-prefix` to select another Box2D 3.2.0 Release install and `--cpu` to select an
available CPU. The same driver supports [sleeping and worker-count
cases](34-m4-sleeping-and-workers.md), [stacking](35-m4-stacking-benchmark.md), and [contact and
sensor events](36-m4-contact-sensor-benchmark.md). `dune build --profile release @performance`
builds the OCaml driver without timing it in the test runner. The script builds the C comparator
with the locked compiler's C compiler.

`dune pkg validate-lockdir`, `dune build @all @install @doc`, `dune runtest --force`, and the native
sanitizer suite passed locally. This slice records `PERF-01` through `PERF-06` for free motion only.
The quieter repeat, other workloads, and sustained qualification remain open under M4.
