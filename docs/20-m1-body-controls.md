# M1: Body controls and exit checks

The [public interface](../src/box2d.mli) includes damping, gravity scale, motion locks, sleep,
enabled state, the bullet flag, and body kind changes. Torque and angular impulse take explicit wake
flags.

## Validation

| Operations | Rule |
| --- | --- |
| Body configuration and scalar setters | Keep native defaults for omitted options. Require finite single-precision values. Nonzero scalars must stay nonzero when converted. Damping is nonnegative. Gravity scale can be negative. |
| Kind and enabled state | Require a live body on the owner domain. Changing kind can remove contacts and recalculate mass. Disabling removes the body from simulation. Both operations preserve body and shape identity. |
| Motion locks | Set the native x, y, and rotation locks. Box2D updates mass properties. The rotation lock makes rotational inertia zero. |
| Awake and sleep state | Keep the Box2D rules for the connected group of bodies. Changing awake state does not act on static or disabled bodies. Disabling sleep wakes a sleeping body. |
| Torque and angular impulse | Take a finite signed value around the z-axis and an explicit wake flag. Box2D ignores these operations on static, kinematic, or disabled bodies. A sleeping body ignores them unless the caller requests waking. |
| Bullet flag | Keep the flag on the body. It affects only dynamic bodies and adds continuous collision against kinematic or dynamic bodies that are not bullets. |

These calls use the same owner, registry, and process gate checks as other body operations.  A stale
handle cannot reach a native mutation.

## Test results

Run date: 2026-12-09. Binding source: uncommitted M1 changes on base commit `3228458`.  The
reference host used Debian 13 x86-64 on an Intel Core i7-1165G7, locked OCaml 5.5.2, Dune 3.25.0,
GCC 14.2.0, and GNU ld 2.44. The native builds used Box2D tag `v3.2.0`, commit
`178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build record](15-m0-evidence.md).

| Requirements in this slice | Evidence |
| --- | --- |
| Body-control parts of `MATH-02`, `MATH-03`, `SIM-06`, `SIM-07`, `SIM-09`, `TEST-01`, and `TEST-05` | Native and bytecode tests passed for default and explicit controls, invalid input, damping, reversed gravity, rotation locks, sleep, angular impulses, and torque clearing. |
| `LIFE-08`, `LIFE-12`, `RT-01` to `RT-04`, and M1 parts of `TEST-02` and `TEST-04` | Tests rejected wrong-domain, busy-gate, and stale operations. Kind and enabled changes retained body and shape identities. Final positions of 128 free-falling bodies agreed at one and four workers. |
| Continuous collision part of `TEST-05` | With a thin static barrier at x = 0, the circle reached x = 1.833 m with continuous collision off and x = -0.145 m with it on. With a kinematic barrier, it reached x = 1.833 m without the bullet flag and x = -0.145 m with it. These results agreed in native and bytecode tests and in Debug. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and bytecode consumers and incompatible-library checks passed. The Debug library passed `dune build --profile sanitize @sanitizer --force` with native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install`, and `dune runtest --force` passed. The
[falling-body example](../examples/falling_body.ml) reported `y = 5.075 m, vy = -9.810 m/s` after
one second. Clang 19.1.7 passed a C17 syntax check of `body_stubs.c` with warnings treated as
errors.

## Free-motion smoke benchmark

The Release C and OCaml programs used the same shared Box2D library and one worker. They created
1,000 dynamic circles of radius 0.25 m and density 1. The bodies occupied a grid with 3 m spacing.
They all started at velocity `(1.5, 0.25)` m/s. Gravity, sleeping, and continuous collision were
off.  The programs used 60 Hz and four substeps. They timed 1,000 steps after 120 warm-up steps in
each of five processes, pinned to CPU 0. The timer was `gettimeofday`. The programs printed samples
after the timed loop. OCaml timed the public `World.step`, including its native call gate.

| Program | p50 (µs) | p95 (µs) | p99 (µs) | Max (µs) | Steps/s |
| --- | ---: | ---: | ---: | ---: | ---: |
| C17, GCC `-O3` | 331.163 | 576.019 | 705.004 | 6985.903 | 2794.3 |
| OCaml, Dune Release | 332.117 | 573.874 | 632.048 | 1955.986 | 2889.6 |

The percentiles use the pooled 5,000 samples per program. The first body's final position matched at
`(27.999716, 4.666638)` m in all ten runs. A separate OCaml run recorded 96 allocated bytes and no
collections during the 1,000-step timing loop. This count includes the timing and measurement code.
The drivers and samples from this run are in `/tmp/ocaml-box2d-m1-bench.bBVkIKjp/` on the reference
host. This is a smoke check, not release performance qualification. It does not measure event
copying.

## Exit scope

The M1 exit checks pass on the reference host. Hosted CI has not run on this change. Event capture,
retained shape identities, and allocation-failure regression tests are next in M2. Full replay and
benchmark qualification remain in M4.
