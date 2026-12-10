# M4: Sleeping bodies and native worker scaling

Beads issue: `ocaml-box2d-m4.3.2.1`.

The matched benchmark creates 10,000 dynamic circles. It places the moving bodies in one grid and
the idle bodies in a second grid 2,048 m away along the y-axis. The grids do not interact.  Both
programs set idle bodies asleep after attaching their shapes. They disable sleep for the moving
bodies. Each measured tick must report exactly one movement row per active body.

`--active-percent` selects the active fraction. The driver rounds down to a whole body. The fully
active case remains the original [free-motion fixture](33-m4-free-motion-benchmark.md).  A smoke run
with no active bodies returned zero movement rows and grew no native snapshot bank.

The main runs use the [same procedure and phase
boundaries](33-m4-free-motion-benchmark.md#measurement-procedure) as free motion: 120 warm-up ticks,
1,000 measured ticks, and five alternating paired runs per case. Both programs use the same eight
logical CPUs: 0 through 7. The worker threads can run on any CPU in that set. The set is unchanged
at every worker count, including one worker.

## Reference build and results

Run date: 2026-12-10. Binding source: uncommitted benchmark changes on `a02a967`. The reference host
used Debian 13 x86-64, Linux `6.12.121+deb13-amd64`, and an Intel Core i7-1165G7 with four physical
cores and eight logical CPUs. It used locked OCaml 5.5.2, Dune 3.25.0, and GCC 14.2.0.  Both
programs loaded the same single-precision Release Box2D 3.2.0 shared library and used the
[free-motion build flags](33-m4-free-motion-benchmark.md#reference-build-and-results).  The native
library's SHA-256 remains `79bd865259f0e8244a3710bc49dbb6c29091764af9d0c2f65b43e8f7cf4374f8`.

Each C checksum matched the corresponding OCaml checksum. The 50% scene also gave the same checksum
at all four worker counts. This comparison checks the application sum, not complete simulation
state.

### Sparse movement at one worker

| Active bodies | Program | Native step p50 (µs) | Capture p50 (µs) | Copy p50 (µs) | Step + capture p95 (µs) | Complete ticks/s |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 1,000 | C | 268.811 | 17.156 | 1.878 | 555.716 | 3,095.51 |
| 1,000 | OCaml | 242.119 | 15.945 | 1.893 | 544.669 | 3,480.14 |
| 5,000 | C | 800.582 | 76.338 | 8.957 | 1,801.548 | 1,000.59 |
| 5,000 | OCaml | 768.562 | 80.530 | 8.439 | 1,693.813 | 1,000.41 |

The two cases have the same total body count. The 10% case transfers one fifth as many movement rows
as the 50% case. The full benchmark sample set separates native step, capture, transfer, and
application costs. Do not compare these times directly to the previous single-CPU free-motion
series. That series used a different affinity mask and no sleeping population.

### Worker scaling at 50% active

| Workers | C native step p50 (µs) | OCaml native step p50 (µs) | C step + capture p95 (µs) | OCaml step + capture p95 (µs) | C complete ticks/s | OCaml complete ticks/s |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 800.582 | 768.562 | 1,801.548 | 1,693.813 | 1,000.59 | 1,000.41 |
| 2 | 640.870 | 644.992 | 2,440.087 | 2,433.047 | 953.01 | 863.77 |
| 4 | 540.108 | 560.193 | 1,119.395 | 1,174.196 | 1,444.36 | 1,316.03 |
| 8 | 1,010.819 | 1,073.595 | 3,755.570 | 3,915.346 | 680.85 | 606.17 |

Four workers gave the highest measured throughput in both programs. Relative to one worker, the
complete tick rate was 1.44× in C and 1.32× in OCaml. Two workers reduced the native-step median but
increased the step and capture p95. Eight workers were slower than one in this fixture. These
results describe this CPU set and load. They do not resolve the quiet-host 10,000-body free-motion
target.

### Allocation and native memory

Each timed OCaml loop allocated 64,096 bytes over 1,000 ticks. The GC counters reported no
collections or compactions. The copy-only probe allocated 48,096 bytes over 1,000 calls in every
case. All cases grew two snapshot banks during warm-up and none during measurement. The banks
requested 57,344 bytes for 1,000 active bodies and 458,752 bytes for 5,000 active bodies.

The 10% scene used 13,189,872 Box2D bytes after warm-up. At 50%, the one- and eight-worker cases
used 13,064,656 and 13,089,552 bytes. The native counter did not change in the timed loops and
returned to zero after each close. It excludes binding registry allocations and is not a long-run
memory measurement.

## Raw data and reproduction

The [tick samples](data/m4-sleeping-ticks.csv.gz), [run counters](data/m4-sleeping-runs.csv), and
[phase statistics](data/m4-sleeping-summary.csv) contain all five cases. The compressed file
contains 50,000 timed samples. The driver writes a new directory for each case. From the repository
root, with the normal Release Box2D install:

```sh
out=$(mktemp -d)
cpus=0,1,2,3,4,5,6,7
python3 scripts/bench-free-motion.py "$out/active10-w1" \
  --bodies 10000 --active-percent 10 --workers 1 --cpus "$cpus"
for workers in 1 2 4 8; do
  python3 scripts/bench-free-motion.py "$out/active50-w$workers" \
    --bodies 10000 --active-percent 50 --workers "$workers" --cpus "$cpus"
done
```

The build, native and bytecode tests, and sanitizer suite passed locally. Clang 19.1.7 accepted the
benchmark C sources in C17 mode with warnings treated as errors. This adds `PERF-01` through
`PERF-06` evidence for sleeping and worker counts. Stacking, contact and sensor loads, and other
release qualification work remain open.
