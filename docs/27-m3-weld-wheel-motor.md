# M3: Weld, wheel, and motor joints

Beads issue: `ocaml-box2d-m3.3`.

`Joint.Weld` keeps the two local frames together. It can use different spring frequencies and
damping ratios for translation and rotation. `Joint.Wheel` allows rotation and travel along frame
A's x-axis. Its suspension spring, travel limits, and rotational motor are independent.

`Joint.Motor` controls relative velocity, frame alignment, or both. Its linear velocity target uses
world axes. Its linear and angular springs have separate force and torque limits from the velocity
controls. These are the Box2D 3.2 motor settings, not the older offset and correction factor
interface. See `SIM-12` through `SIM-14` in the [simulation contract](05-simulation.md).

All three types use the shared joint registry and body cascade. Use `to_joint` for common frame,
collision, token, and destruction operations. A checked `of_joint` returns a typed handle only if
the live joint has the requested kind.

## Test results

Run date: 2026-12-09. Binding source: uncommitted changes on `6b0ca89`. The reference host used
Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44. Box2D used `v3.2.0`,
commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build record](15-m0-evidence.md)
for Release and Debug options.

| Requirements in this slice | Evidence |
| --- | --- |
| Weld, wheel, and motor parts of `SIM-12` to `SIM-14`, `MATH-03`, `ERR-02`, and `TEST-05` | The tests read back each configuration and its updates. They rejected inverted limits, out-of-range numbers, and negative tuning or effort limits. The wheel retained the native suspension defaults when omitted. The motor test rotated body A to distinguish world axes from body-local axes. |
| Joint parts of `LIFE-01`, `LIFE-02`, `LIFE-07` to `LIFE-09`, `LIFE-12`, `LIFE-14`, `LIFE-15`, `RT-01`, `ERR-06`, `TEST-02`, and `TEST-04` | Cross-kind conversions returned `None`. Tests rejected calls with the same body twice, a foreign or stale body, or the wrong domain. Destroying a shared body closed all three types. Stale setters left the replacement and an unrelated joint unchanged. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and bytecode consumers created and read all three joint types. Incompatible-library tests and the full Debug sanitizer suite passed. The Debug run kept native assertions, ASan, UBSan, and leak detection enabled. |

The [simulation fixture](../test/weld_wheel_motor_smoke.ml) used 1/60 second steps with four
substeps and zero gravity. Native and bytecode runs with Release Box2D reported the same values to
six decimal places.

| Case | Measured result |
| --- | --- |
| Rigid weld after a velocity disturbance | Frame errors: 0.000000 m and 0.000000 rad to six decimal places. |
| Damped weld after a pose change | Frame errors: 0.001180 m and 0.002570 rad. |
| Wheel along a rotated local axis | Lower limit: -0.500179 m (target -0.5 m). Upper limit: 0.750179 m (target 0.75 m). Suspension settled near 0 m. The motor reached 3 rad/s within 0.02 rad/s. |
| Motor velocity control | Linear velocity (2.000000, -0.500000) m/s and angular velocity 1.250000 rad/s matched the targets. |
| Motor spring control | Frame errors: 0.000007 m and 0.001889 rad. |

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
The Debug run used `dune build --profile sanitize @sanitizer --force`. Clang 19.1.7 accepted the
changed C stubs with C17 warnings treated as errors. Hosted CI did not run on this change.

All six planned joint types are now available. Joint threshold events, queries, and debug geometry
remain in M3.
