# M4: Matched stacked columns

Beads issue: `ocaml-box2d-m4.3.2.2`.

The matched C and OCaml benchmark builds columns of five dynamic boxes on one static floor.  The
boxes are 0.875 m square, with 0.03125 m initial gaps. Column centers are 3 m apart.  The world uses
gravity `(0, -10)` m/s². Sleeping and continuous collision are off. Shapes use the native default
material and event flags. Contacts load the solver without generating copied contact or sensor
events. Every dynamic box gives one movement row per measured tick.

At the end of warm-up and at the end of measurement, both drivers check the positions and
orientations from the copied movement rows. A row must name a unique box. A box must stay within
0.10 m of its column center and 0.05 m of its ideal resting height. Its rotation cosine must be
positive and its absolute sine at most 0.05. These checks run outside the timed loops.  They do not
certify stability at every intermediate tick.

## Procedure and reference build

The [driver](../scripts/bench-free-motion.py) uses the same phase timers and paired procedure as
[free motion](33-m4-free-motion-benchmark.md#measurement-procedure). Each process runs 120 warm-up
and 1,000 measured ticks, at 1/60 second with four substeps and one native worker.  Five paired runs
alternate which program goes first. Both run on CPU 0. This fixture uses no random seed.

Run date: 2026-12-10. Binding source: uncommitted benchmark changes on `02d53be`. The reference host
used Debian 13 x86-64, Linux `6.12.121+deb13-amd64`, and an Intel Core i7-1165G7. It used locked
OCaml 5.5.2, Dune 3.25.0, and GCC 14.2.0. Both programs loaded the same Release, single-precision
Box2D 3.2.0 library, with SHA-256
`79bd865259f0e8244a3710bc49dbb6c29091764af9d0c2f65b43e8f7cf4374f8`. The C driver uses C17, `-O3
-DNDEBUG`, and `-ffp-contract=off`. The OCaml driver uses Dune Release and the same stubs and
benchmark instrumentation as the free-motion case.

The C and OCaml checksums and reported stability maxima matched in every paired run. For each size,
the reported maxima after warm-up also matched those at the end of the run.

| Dynamic boxes | Max lateral error (µm) | Max height error (µm) | Max absolute sine (ppm) |
| ---: | ---: | ---: | ---: |
| 1,000 | 3,815 | 7,472 | 51 |
| 5,000 | 3,907 | 7,472 | 51 |
| 10,000 | 3,907 | 7,472 | 51 |

## Step and capture results

| Series | Dynamic boxes | Mode | p50 (µs) | p95 (µs) | p99 (µs) | Max (µs) | Steps/s |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Full | 1,000 | C | 219.837 | 502.072 | 915.132 | 4,483.313 | 3,681.26 |
| Full | 1,000 | OCaml | 208.694 | 567.882 | 948.658 | 1,488.045 | 3,430.55 |
| Full | 5,000 | C | 1,033.229 | 1,194.908 | 1,668.050 | 2,239.684 | 939.36 |
| Full | 5,000 | OCaml | 1,060.795 | 1,221.285 | 1,652.784 | 9,228.457 | 917.15 |
| Full | 10,000 | C | 2,409.834 | 2,918.447 | 4,051.029 | 11,589.846 | 401.88 |
| Full | 10,000 | OCaml | 2,399.504 | 4,758.497 | 6,617.447 | 15,057.147 | 370.79 |
| 10k confirmation | 10,000 | C | 2,541.245 | 6,809.764 | 10,403.489 | 15,113.239 | 320.78 |
| 10k confirmation | 10,000 | OCaml | 2,515.671 | 4,353.089 | 7,718.256 | 13,743.299 | 362.38 |

The full-series OCaml-to-C p95 ratios were 1.131×, 1.022×, and 1.630×. The 10,000-body result
exceeded the provisional 1.10× ceiling. A separate confirmation using the same recipe gave
0.639×. The medians were close in both series. C native-step p95 alone changed from 2,677.107 µs to
6,301.189 µs. The OCaml native-step p95 was 4,212.107 µs and 3,929.379 µs, respectively.

This reversal shows that a large part of the tail difference occurs inside the shared solver call,
not only at the binding boundary. Host scheduling or load variation is a likely factor.  The
measurements do not isolate a cause. The target remains open for a quieter repeat under `PERF-07`;
the confirmation does not replace the first result.

### Components at 10,000 bodies

Full series, times in µs per tick. Component percentiles do not add to the percentile of the sum.

| Phase | C p50 | C p95 | OCaml p50 | OCaml p95 |
| --- | ---: | ---: | ---: | ---: |
| Native step | 2,224.806 | 2,677.107 | 2,178.583 | 4,212.107 |
| Snapshot capture | 179.452 | 266.939 | 217.991 | 516.906 |
| Caller-buffer transfer | 15.235 | 18.625 | 15.692 | 25.061 |
| Application processing | 17.340 | 21.950 | 57.356 | 127.365 |
| Complete tick | 2,443.500 | 2,956.242 | 2,474.149 | 4,918.129 |

### Allocation and memory

Each OCaml timed loop allocated 64,096 bytes over 1,000 ticks. The GC counters reported no
collections or compactions. The copy-only probe allocated 48,096 bytes per 1,000 copies at all
sizes. Both programs grew two staging banks during warm-up and none during measurement.  The banks
requested 57,344, 458,752, and 917,504 bytes for the three sizes. The per-run data records
allocation time separately from the steady loop.

Box2D reported 1,783,800, 11,070,848, and 21,197,144 bytes after warm-up. Those counts stayed
constant through measurement and returned to zero after world close. They do not measure all native
process memory or qualify the sustained run.

## Raw data and verification

The [tick samples](data/m4-stacking-ticks.csv.gz), [run counters](data/m4-stacking-runs.csv), and
[phase statistics](data/m4-stacking-summary.csv) retain both series. The compressed file contains
40,000 timed samples. Run from the repository root with Release Box2D installed:

```sh
python3 scripts/bench-free-motion.py /tmp/stacking --scene stacking
python3 scripts/bench-free-motion.py /tmp/stacking-10k --scene stacking --bodies 10000
```

The build and native and bytecode tests passed locally. Clang 19.1.7 accepted the C benchmark
sources in C17 mode with warnings treated as errors. The first Debug suite could not open its
configured sanitizer log file. A full rerun reported to standard error instead and passed with ASan,
UBSan, native assertions, and leak detection still enabled.

This records `PERF-01` through `PERF-06` evidence for stacked columns. Matched contact and sensor
workloads, the low-noise timing repeats, and release qualification remain open.
