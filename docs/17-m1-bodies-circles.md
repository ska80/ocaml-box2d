# M1: Bodies and circle shapes

This slice adds bodies and circle shapes to the world API. See the [public
interface](../src/box2d.mli) and the [falling-body example](../examples/falling_body.ml).

## Ownership

Each world keeps separate body and shape registries. A registry maps a binding token to a live
entry. A second index maps the native ID back to that entry. Both indices use the same native gate
as world stepping. A handle holds its world and token, not an address into an index.

The binding reserves index capacity and result storage before native creation. It checks that both
indices agree before it uses a native ID. If the indices disagree, it marks the world failed.
`World.destroy` can still close that world.

Each body tracks its shapes. `Body.destroy` calls the native cascade once, then removes the body and
all its shapes from both indices. `Shape.destroy` removes only that shape and updates body mass.
Closing the world removes both registries. Token lookup requires an open world on its owner domain.
Destroyed and foreign tokens return `None` in that world. Tokens remain available for identity
comparisons on the owner domain after destruction.

## Input checks

| Operations | Rule and failure |
| --- | --- |
| Body and shape creation, reads, and mutations | Require the owner domain, an open world, and a live entry where applicable. Raise `Invalid_argument` if the gate is busy or the handle is stale. A native creation failure or ID inconsistency raises `Box2d.Error`. |
| `Body.config`, `Body.set_transform`, velocity setters | Positions and velocities must be finite and fit in single precision. Wrap angles as in `Transform.v`. Box2D ignores velocity setters on static bodies. |
| `Body.apply_force`, `Body.apply_linear_impulse` | Take a finite vector and a world point. The caller chooses whether to wake the body. Box2D ignores these operations on static, kinematic, and disabled bodies. |
| `Geometry.circle` | Take a body-local center and a radius that stays positive in single precision. Reject invalid input with `Invalid_argument`. |
| `Shape.config`, `Shape.create` | Reject invalid density, bounds, and circle mass properties before attachment. Positive density must stay positive in single precision. Check reciprocals for positive mass and inertia. Bound the terms that Box2D uses to combine circle masses. |
| `Body.destroy`, `Shape.destroy`, `World.destroy` | Repeat destruction safely on the owner domain. The binding does not call native destruction for a stale entry. If the world failed, close it through `World.destroy`. |

## Test results

Run date: 2026-12-09. Binding source: uncommitted M1 changes on base commit `6813f29`.  The
reference host used Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld
2.44. The native build was Box2D tag `v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`.
See the [native build record](15-m0-evidence.md) for the Release, Debug, and double-precision
builds.

| Requirements in this slice | Evidence |
| --- | --- |
| Body and circle parts of `LIFE-01`, `LIFE-02`, `LIFE-04`, `LIFE-06` to `LIFE-09`, `LIFE-12` to `LIFE-14`, `TEST-02`, and `TEST-03` | `dune runtest` passed in native code and bytecode. The registry test retained 128 bodies and shapes while it added and destroyed another 768 of each. Other tests covered individual and cascade destruction, stale mutations, foreign tokens, and retained handles after world cleanup and a major collection. |
| `RT-01` to `RT-03` and world and resource parts of `TEST-04` | Cross-domain calls failed without changing the live entries. The native test held the process gate and confirmed that body and shape reads and destruction rejected concurrent entry. |
| Circle parts of `MATH-02`, `MATH-03`, `GEOM-01` to `GEOM-03`, `GEOM-09`, and `TEST-01` | Tests rejected nonfinite inputs, radii and density that round to zero, extreme center offsets, and invalid mass or inertia. Rejection of an overflowing aggregate mass left the existing shape live and its body mass unchanged. |
| Implemented parts of `SIM-06`, `SIM-07`, `SIM-09`, `SIM-10`, and `TEST-05` | Tests passed for kinematic motion, static velocity no-ops, dynamic free fall, force, impulse, resting circle contact, and a fall through a sensor. The falling-body example reported `y = 5.075 m, vy = -9.810 m/s` one second after release from 10 meters. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | The installed native and dynamic bytecode consumers and the incompatible-library checks passed. The Debug build passed `dune build --profile sanitize @sanitizer --force` with native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir` and `dune build @all @install` passed. Clang 19.1.7 passed a C17 syntax
check of the new stubs with warnings treated as errors.

## Remaining work

The [next geometry slice](18-m1-geometry.md) adds the other shape types. Editable materials and
filters and the remaining body controls are still part of M1. No performance benchmark or
allocation-failure injection ran in this slice. Native ID rollover and failed-world recovery have
not been forced. M2 adds event snapshots and retains removed shape identities for end events.
