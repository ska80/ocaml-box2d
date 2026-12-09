# M3: Spatial queries

Beads issue: `ocaml-box2d-m3.5`.

Use `Query.cast_ray_closest` for one native hit. Use `Query.cast_ray_into` or
`Query.cast_shape_into` for all hits. Pass an origin and a displacement, not two
endpoints. `Query.overlap_aabb_into` returns candidates from the shapes' axis-aligned boxes. A
candidate can miss the exact shape.

Use `Query.filter` to set category and mask bits. It keeps all 64 bits of each field. The closest
ray skips fraction-zero hits, as specified by the tagged `b2World_CastRayClosest` function. The
`b2RayResult` type comment also mentions zero-fraction overlap. The test follows the function and
its implementation. The all-hit ray and shape tests both observed fraction-zero reports.

The collectors run entirely in C. They resolve live shape tokens and stage all results before they
can change the destination. Hit rows sort by fraction, then token. Overlap tokens sort by token.  If
the capacity is too small, the destination stays unchanged. Retry without mutating the world.  A
caller copy remains valid after shape or world destruction.

## Test results

Run date: 2026-12-10. Binding source: uncommitted changes on `e0265d9`. The reference host used
Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44. Box2D used `v3.2.0`,
commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build record](15-m0-evidence.md)
for Release and Debug options.

| Requirements in this slice | Evidence |
| --- | --- |
| `QUERY-01` to `QUERY-04`, `MATH-03`, `LIFE-07`, `LIFE-09`, `RT-06`, and query parts of `TEST-08` | Native and bytecode tests passed for initial overlap, equal-fraction ties, 64-bit filters, a broad-phase false positive, and rotating a box before a cast. A native fixture recorded the actual closest, all-hit, shape cast, and overlap outputs. The binding matched the points, normals, fractions, and tokens after the specified sorting. |
| `QUERY-05`, `QUERY-07`, `BUF-03` to `BUF-06`, `BUF-10`, and query parts of `TEST-04` and `TEST-07` | Tests rejected wrong-domain and closed-world calls and calls with the gate held. They also rejected inverted or overflowing bounds, invalid translations and geometry, and invalid buffer layouts. Empty, short, and exact outputs preserved the proper data and metadata. Copied rows survived shape and world destruction. |
| `QUERY-06`, `ERR-04`, `LIFE-17`, and query part of `TEST-12` | A test failed a ray collector growth after 16 valid hits. Another failed overlap allocation. Both left the destination unchanged and the world usable, and retry succeeded. After warming the collectors, 20 queries of each family needed no growth. An unknown shape ID and a nonfinite fraction each failed the world without publishing partial output. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and dynamic bytecode consumers used both ray APIs. The incompatible-library checks passed. The Debug suite exited successfully with native assertions, ASan, UBSan, and leak detection enabled. |

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
The Debug run used `dune build --profile sanitize @sanitizer --force`. Clang 19.1.7 accepted the
changed C stubs in C17 mode with warnings treated as errors.

The initial sanitizer run printed `ERROR: Can't open file:` without a path, then exited zero.  That
text occurs in the sanitizer runtimes. No ASan or UBSan report accompanied it. The full rerun and
fifteen direct runs each of `runtime_smoke` and `query_smoke` did not reproduce it. Hosted CI did
not run here.

The build check also found that the public inline `b2MakeAABB` references an assertion symbol that
the shared library does not export. The binding checks proxy bounds directly instead.  Native
assertions remain enabled in the Debug build.

## Ray cast smoke benchmark

The [driver](../bench/query_casts.ml) casts through 32 static circles in an unchanged world.  The
closest API returns one copied record. The all-hit API collects and sorts 32 results, then copies
them into reusable columns. Each process warms both paths with 120 casts. It times 100,000 casts per
path in batches of 100 or 1,000. The process ran on CPU 0 of an Intel Core i7-1165G7, with the
Release Box2D build and one worker. Times use `gettimeofday`.

| Casts per batch | Operation | Median µs/cast | OCaml allocated bytes/cast |
| ---: | --- | ---: | ---: |
| 100 | Closest hit | 0.380 | 472.001 |
| 100 | All 32 hits | 4.160 | 240.001 |
| 1,000 | Closest hit | 0.376 | 472.001 |
| 1,000 | All 32 hits | 4.172 | 240.001 |

See the [raw data](data/m3-query-casts.csv) from five runs. These times include native traversal and
OCaml call overhead. They exclude setup, stepping, and initial collector growth. This smoke
benchmark does not qualify the M4 matched C targets.

```sh
dune build --profile release bench/query_casts.exe
for round in 1 2 3 4 5; do
  for batch in 100 1000; do
    taskset -c 0 _build/default/bench/query_casts.exe "$batch"
  done
done
```
