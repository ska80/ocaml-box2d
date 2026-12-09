# M3: Distance joints and joint lifetime

Beads issue: `ocaml-box2d-m3.1`.

Use `Joint.Distance.create` to connect two distinct bodies in one world. Its typed handle gives
access to rest length, spring settings, limits, and motor settings. Use `Joint.Distance.to_joint`
for common operations such as frame changes, collision permission, and destruction.

A frame is a position and rotation in a body's coordinates. The anchor of a distance joint is that
frame's position. For example, `Transform.identity` puts the anchor at the body origin.  Frame
angles do not affect the distance constraint. The native rotation conversion is approximate: for a
0.2 radian input, the native read returned about 0.201655 radians in the reference fixture.  Frame
tests compare that result with the scalar `Body.transform` path, which uses the same native rotation
conversion.

A joint belongs to the world. The binding records a link to it on each attached body. If you destroy
one body, Box2D destroys its joints. The binding removes each joint from both bodies and invalidates
its token. Explicit joint destruction does not destroy either body. The binding never calls
`b2DestroyJoint` for a joint that the body cascade already destroyed.

## Test results

Run date: 2026-12-09. Binding source: uncommitted changes on `5219543`. The reference host used
Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44. Box2D used `v3.2.0`,
commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build record](15-m0-evidence.md)
for Release and Debug options.

| Requirements in this slice | Evidence |
| --- | --- |
| Joint parts of `LIFE-01`, `LIFE-02`, `LIFE-06` to `LIFE-09`, `LIFE-12` to `LIFE-15`, and `TEST-02` to `TEST-03` | Native and bytecode tests passed for token lookup, body order, explicit and repeated destruction, both cascade directions, and world cleanup. In 256 create-and-destroy cycles, a stale joint could not affect the replacement. A separate joint survived the body cascade. |
| Distance parts of `SIM-12` to `SIM-14`, `MATH-03`, `MATH-05`, `ERR-02`, and `TEST-05` | Tests passed for frame and setting round trips, the length endpoints, and rejection of invalid length, force, damping, and speed. A spring settled near 2 m. The motor reached the 2.5 m upper and 1.25 m lower limits. After spring disable, the rigid constraint restored 2 m. Each simulated length was within 0.02 m of the expected value. Contact begin and end events confirmed the collision permission. |
| `RT-01` to `RT-03`, joint parts of `LIFE-16`, `LIFE-17`, `ERR-04`, `ERR-06`, `ERR-07`, `TEST-04`, and `TEST-12` | Tests rejected wrong-domain, busy, same-body, foreign-body, and stale-body calls. Native fault tests forced registry allocation failure, null creation, and reuse of a registered ID. An allocation failure made no native creation call. The ID collision failed the world. Cleanup returned the live-world count to zero. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and bytecode consumers created, read, and destroyed a distance joint. Incompatible headers and libraries were rejected. The full native suite passed with assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
The Debug run used `dune build --profile sanitize @sanitizer --force`. Clang 19.1.7 accepted the
changed C stubs with C17 warnings treated as errors. Hosted CI did not run on this change.

This record covers the first joint type only. M3 remains open for the other joint types, joint
threshold events, queries, and debug geometry.
