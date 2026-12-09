# M3: Debug geometry and exit checks

Beads issues: `ocaml-box2d-m3.6` and `ocaml-box2d-m3`.

`Debug.capture` copies Box2D's drawing geometry into an immutable snapshot. It does not draw or
advance the world. Shapes are enabled by default. The application can request joints, bounds,
contact markers, and center-of-mass geometry. It can read the resulting primitives after the world
closes or from a different domain. The snapshot retains its source world token and the step sequence
at capture time.

The caller supplies a capacity in primitives. If it is too small, `Need_capacity` gives the required
count without returning a partial snapshot. A capacity of zero counts nonempty geometry without
allocating staging rows. All callbacks stay in C. After `b2World_Draw` returns, the binding copies
the staged rows into OCaml and releases the staging storage. It does not copy text.

## Test results

Run date: 2026-12-10. Binding source: uncommitted changes on `fa5c2fc`. The reference host used
Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44. Box2D used `v3.2.0`,
commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build record](15-m0-evidence.md)
for Release and Debug options.

| Requirements in this slice | Evidence |
| --- | --- |
| `DEBUG-01` to `DEBUG-03`, `RT-06`, and the debug part of `TEST-08` | Tests covered lines, circles, capsules, polygons, points, transforms, and bounds. A native fixture compared a rotated circle with Box2D's callback. Injected callbacks tested the exact order, colors, fill flags, and a nonzero polygon radius. A test replaced the native vertex array after its callback. The snapshot retained the original vertices, and the text callback did not add a row. |
| `DEBUG-04`, `DEBUG-05`, `RT-01` to `RT-03`, `TEST-04`, `TEST-07`, and the debug part of `TEST-12` | Tests passed for empty, exact, and short capacities, and rejected invalid capacity, busy, wrong-domain, and closed-world calls. A snapshot survived body and world destruction and was readable on another domain. `World.step` made no draw call. Allocation failure and an invalid polygon after a valid row returned no snapshot. The world remained usable, and cleanup returned the live-world count to zero. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and dynamic bytecode consumers captured four shapes. The incompatible-library checks passed. The full Debug suite passed with native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
The Debug run used `dune build --profile sanitize @sanitizer --force`. Clang 19.1.7 accepted the
changed C stubs in C17 mode with warnings treated as errors. Hosted CI did not run here.

The M3 exit checks passed on the reference host. The full suite reran tests for all six joint types,
joint threshold events, and [spatial queries](29-m3-spatial-queries.md). The [coverage
matrix](14-api-coverage.md) links each feature to its test evidence. Release qualification and
matched C performance tests remain in M4.

## Capture smoke benchmark

The [driver](../bench/debug_capture.ml) uses one Box2D worker and one or 1,000 static circles. It
warms both operations with 20 calls. It then times count-only calls and full immutable captures.
The process ran on CPU 0 of an Intel Core i7-1165G7 with the Release Box2D build. The table shows
medians from five runs. See the [raw data](data/m3-debug-capture.csv).

| Primitives | Operation | µs/call | OCaml allocated bytes/call |
| ---: | --- | ---: | ---: |
| 1 | Count only | 0.117 | 88.001 |
| 1 | Full capture | 0.259 | 552.001 |
| 1,000 | Count only | 28.961 | 88.960 |
| 1,000 | Full capture | 135.119 | 232320.960 |

Times use `gettimeofday` and include native drawing traversal. Full capture also includes native
staging growth and copying to OCaml. OCaml byte counts exclude native allocations. No rendering or
stepping occurs in the timed loops. These are smoke measurements, not M4 qualification.

```sh
dune build --profile release bench/debug_capture.exe
for round in 1 2 3 4 5; do
  for rows in 1 1000; do
    taskset -c 0 _build/default/bench/debug_capture.exe "$rows"
  done
done
```
