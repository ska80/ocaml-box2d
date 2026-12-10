# M4: Seeded property tests

Beads issue: `ocaml-box2d-m4.2`.

A property test generates inputs and checks a general rule. The test uses `Random.State` from the
locked OCaml compiler. The default seeds run from `0x5100` through `0x511f`. The same suite and seed
produce the same inputs. The test adds no package dependency and changes no public API.

## What the tests check

| Suite | Rules |
| --- | --- |
| Resources | A model keeps body, shape, and joint identities across two worlds. The test checks direct and cascade destruction, repeated destruction, token uniqueness, foreign lookups, and stale writes. It keeps old handles when slots are reused. Geometry and joint settings stay small so that the test can step the worlds between mutations. |
| Geometry | The tests compare circle mass and inertia and convex polygon area with formulas. They check cyclic vertex order, rejected winding, copied vertices, and endpoint rounding at the native minimum length. They reject nonfinite and out-of-range numbers. An oversized attachment must leave existing body mass and inertia unchanged. |
| Buffers | The tests fill all columns, including unused rows, before attempting a short copy. They check zero, exact, and excess capacity for movement, transform, and ray results. They vary transform order and repeat tokens. They reject an overlapping input slice with live tokens. Debug capacity is checked against the number of drawn shapes. |

These tests supplement the exact [replay comparison](31-m4-deterministic-replay.md) and the existing
native boundary and failure-injection tests. They do not exhaust all resource orders or geometry
inputs.

## Reproduce a failure

The executable reports the suite, seed, and failing rule before it reduces an input. It tries
removing one entry at a time. If a deletion preserves the same failure, the executable restarts from
the shorter list. The result cannot lose one more entry and still fail the same check.  It is not a
guarantee of the globally smallest case. Each attempt starts with fresh worlds.  A native process
abort cannot be reduced by this in-process check.

For example, run one seeded buffer case list from the repository root:

```sh
dune exec ./test/property_smoke.exe -- --suite buffers --seed 0x511f
```

Omit `--suite` and `--seed` to run all default cases. The test also checks the reducer with a
synthetic ordered failure and a different failure. The reducer keeps the ordered failure.

## Test results

Run date: 2026-12-10. Binding source: uncommitted tests on `36240aa`. The reference host used Debian
13 x86-64, Linux `6.12.121+deb13-amd64`, locked OCaml 5.5.2, Dune 3.25.0, and GCC 14.2.0.  The tests
used single-precision Box2D `v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`.  See the
[native build record](15-m0-evidence.md) for the Release and Debug options.

| Suite | Seeds per run | Generated entries per run |
| --- | ---: | ---: |
| Resources | 32 | 4,384 commands, including commands that skip an unavailable slot |
| Geometry | 32 | 1,280 cases |
| Buffers | 32 | 1,280 cases |

`TEST-10` passed in native code and bytecode. No property seed failed. The single-seed command above
ran 40 buffer cases successfully. The full native Debug suite also passed with assertions, ASan,
UBSan, and leak detection enabled (`TEST-11`).

`dune pkg validate-lockdir`, `dune build @all @install @doc`, `dune runtest --force`, and `dune
build --profile sanitize @sanitizer --force` passed locally. Hosted CI did not run here.  Matched
performance tests and release qualification remain in M4.
