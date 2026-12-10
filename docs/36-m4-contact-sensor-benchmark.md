# M4: Matched contact and sensor event transfer

Beads issue: `ocaml-box2d-m4.3.2.3`.

The matched scene puts one static target and one dynamic visitor in each cell. Each body has one
circle of radius 0.5 m. Half the targets are solid and half are sensors. The two measured cases have
1,000 and 10,000 shapes in total, with 500 and 5,000 visitors respectively.

Before each step, the fixture places each visitor at either 0.875 m or 2 m above its target. The
positions alternate each tick. Half the solid visitors and half the sensor visitors start in
range. A visitor entering a solid target moves down at 4 m/s to produce a hit report. Gravity,
sleep, and continuous collision are off. Every measured tick produces 125 or 1,250 rows in each of
the five contact and sensor families. It also produces one movement row per visitor.

The C driver resolves native IDs to local labels and stages the same columns as the binding.  Both
drivers copy the movement, sensor begin and end, contact begin and end, and hit families into
reusable output buffers. The application checks the copied identities and sums the report counts and
numeric fields. At warm-up and finish, it fingerprints the ordered shape-event rows using local
shape labels and the copied hit float bits. These fingerprints and the measured-loop checksums match
between the programs. The fingerprints do not replace the exact [replay
test](31-m4-deterministic-replay.md).

## Procedure and results

Run date: 2026-12-10. Binding source: uncommitted benchmark changes on `80cd6ac`. The drivers used
120 warm-up ticks, 1,000 measured ticks, and five paired runs per size. Each step is 1/60 second
with four substeps. Both programs ran with one worker on CPU 0. They used no random seed.

The host was Debian 13 x86-64, Linux `6.12.121+deb13-amd64`, with an Intel Core i7-1165G7, locked
OCaml 5.5.2, Dune 3.25.0, and GCC 14.2.0. Both loaded the same Release, single-precision Box2D 3.2.0
library, SHA-256 `79bd865259f0e8244a3710bc49dbb6c29091764af9d0c2f65b43e8f7cf4374f8`.  They used the
[free-motion build flags and timers](33-m4-free-motion-benchmark.md#measurement-procedure).

The phase timers start after each placement and velocity command. They measure the solver, snapshot
capture, output copies, and application processing. The OCaml allocation and GC counters include the
command loop, even though the timers exclude its duration. The separate copy-only probe repeats all
six copies without stepping or placing bodies.

| Shapes | Program | Step + capture p50 (µs) | p95 (µs) | p99 (µs) | Max (µs) | Complete timed ticks/s |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 1,000 | C | 274.419 | 729.953 | 845.088 | 1,616.141 | 2,812.34 |
| 1,000 | OCaml | 284.210 | 478.801 | 589.825 | 4,777.419 | 3,160.19 |
| 10,000 | C | 3,182.342 | 7,413.675 | 10,776.999 | 17,817.594 | 255.62 |
| 10,000 | OCaml | 3,351.550 | 8,549.625 | 11,438.493 | 24,517.424 | 230.87 |

The OCaml-to-C step and capture p95 ratios were 0.656× and 1.153×. The larger scene has 10,000
bodies in total, but only half move. Its measured ratio exceeds 1.10×. It does not replace the
10,000-moving-body free-motion target or close the quiet-host follow-up. At 10,000 shapes, the
native-step p95 was 6,449.781 µs in C and 7,068.239 µs in OCaml. Capture p95 was 1,071.599 µs and
1,491.596 µs. The measured gap includes both phases. The result does not isolate an FFI cost.

| Shapes | Program | Capture p50 (µs) | Copy p50 (µs) | Copy p95 (µs) | Application p50 (µs) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1,000 | C | 29.232 | 1.238 | 3.517 | 2.308 |
| 1,000 | OCaml | 35.708 | 2.435 | 4.746 | 8.641 |
| 10,000 | C | 424.082 | 17.521 | 31.837 | 17.723 |
| 10,000 | OCaml | 528.978 | 21.242 | 40.902 | 66.778 |

### Allocation and output checks

| Shapes | OCaml bytes per 1,000 measured iterations | Minor collections | Staging bytes requested during warm-up | Box2D bytes after warm-up | Copied event fingerprint |
| ---: | ---: | ---: | ---: | ---: | --- |
| 1,000 | 218,448,096 | 104 | 54,272 | 1,130,032 | `36ae0b51` |
| 10,000 | 2,180,448,096 | 1,039 | 868,352 | 14,970,080 | `2ce23cf3` |

The GC counters reported no major collections or compactions in these windows. Both programs made 12
staging growth calls during warm-up and none during measurement. Box2D's byte count stayed constant
in the timed loop and returned to zero after close. The probe allocated 288,096 OCaml bytes for
1,000 groups of six copies at either shape count. This includes probe overhead and shows no per-row
allocation in the copy operations.

## Raw data and reproduction

The [tick samples](data/m4-event-ticks.csv.gz), [run counters](data/m4-event-runs.csv), and [phase
statistics](data/m4-event-summary.csv) contain both cases. The compressed CSV has 20,000
samples. The `bodies` column counts visitors; `shapes` counts both visitors and targets.  Run this
command from the repository root with Release Box2D installed:

```sh
python3 scripts/bench-free-motion.py /tmp/contact-sensor --scene events
```

The script defaults to 500 and 5,000 visitors for this scene. It requires a multiple of four
visitors so that each family has both alternating phases. The script creates a new output directory
with raw timing and build metadata.

## Build and sanitizer evidence

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
Clang 19.1.7 accepted the C benchmark sources in C17 mode with warnings treated as errors.

The first Debug suite failed with an ASan invalid free during OCaml domain shutdown. The trace
showed `caml_skiplist_remove` under `free_domain_ml_values` on a child thread. The main thread had
freed the containing allocation in `caml_stat_destroy_pool`. The locked runtime unlocks the join
mutex before the child removes those roots. This ordering fits a shutdown race but does not prove
the cause of the local failure.

A full rerun and 30 direct runs of the sanitized joint-event test passed with `OCAMLRUNPARAM=c=1`
and leak detection enabled. The following standalone program did not reproduce the report:

```ocaml
let () = Domain.join (Domain.spawn (fun () -> ()))
```

The standalone executable linked ASan and UBSan using `ocamlopt -ccopt
-fsanitize=address,undefined`.  It did not link Box2D. It passed 1,000 runs with `c=1` under the
normal CPU affinity. It passed another 1,000 with `c=1,d=2` pinned to CPU 0. Beads issue
`ocaml-box2d-m4.4.1` tracks the unresolved sanitizer finding. No check was disabled.

This slice records `PERF-01` through `PERF-06` for the contact and sensor workload. The findings and
the remaining work do not qualify the release.
