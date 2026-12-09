# M3: Revolute and prismatic joints

Beads issue: `ocaml-box2d-m3.2`.

`Joint.Revolute` creates a hinge. A hinge keeps the two frame origins together and lets the frames
rotate relative to each other. Its limits and spring target are angles in radians.
`Joint.Prismatic` creates a slider. A slider moves along the x-axis of frame A and locks relative
rotation. Its limits and spring target are signed translations in meters.

Each module has its own configuration types for limits, spring, and motor. For common operations,
convert a typed handle with `to_joint`. `of_joint` checks the kind of a live joint before it returns
a typed handle. These joints use the same world ownership and body cascade as distance joints.

The binding follows the native single-precision angle bounds. It rejects out-of-range revolute
limits and targets instead of clamping or wrapping them. Prismatic limits must be ordered, but can
span negative and positive translation. See `SIM-12` through `SIM-14` in the [simulation
contract](05-simulation.md).

## Test results

Run date: 2026-12-09. Binding source: uncommitted changes on `e5bb8db`. The reference host used
Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44. Box2D used `v3.2.0`,
commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build record](15-m0-evidence.md)
for Release and Debug options.

| Requirements in this slice | Evidence |
| --- | --- |
| Revolute and prismatic parts of `SIM-12` to `SIM-14`, `MATH-03`, `MATH-05`, `ERR-02`, and `TEST-05` | Settings made a native round trip, including the angular bounds. Tests rejected invalid angles, inverted limits, nonfinite values, negative spring coefficients, and a negative torque limit. The hinge kept its anchors together. The slider moved along a frame rotated by 90 degrees and resisted rotation. Both motor drives reached their two limits without a spring. Both springs settled near their targets with the motor and limits disabled. |
| Joint parts of `LIFE-01`, `LIFE-02`, `LIFE-07` to `LIFE-09`, `LIFE-12`, `LIFE-14`, `LIFE-15`, `RT-01`, `ERR-06`, `TEST-02`, and `TEST-04` | Kind conversion rejected mismatched joint types. Tests rejected same-body, foreign-body, stale-body, and wrong-domain calls. Destroying a body invalidated its hinge and slider while an unrelated distance joint stayed live. Stale setters left a replacement joint unchanged. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and bytecode consumers exercised both joint types. The incompatible-library checks and full native sanitizer suite passed. The Debug run kept native assertions, ASan, UBSan, and leak detection enabled. |

The [simulation fixture](../test/axis_joint_smoke.ml) used 1/60 second steps with four substeps.
The Release native and bytecode runs reported the same values to six decimal places:

| Joint | Lower limit measured (target) | Upper limit measured (target) | Settled spring measured (target) |
| --- | ---: | ---: | ---: |
| Revolute (rad) | -0.376792 (-0.375) | 0.626792 (0.625) | 0.256106 (0.25) |
| Prismatic (m) | -0.750448 (-0.75) | 1.250448 (1.25) | 0.375000 (0.375) |

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
The Debug run used `dune build --profile sanitize @sanitizer --force`. Clang 19.1.7 accepted the
changed C stubs with C17 warnings treated as errors. Hosted CI did not run on this change.
