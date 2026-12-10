# Specification index

Version: 0.1 draft. Date: 2026-12-08. Status: M1, M2, and M3 exit checks pass on the reference host.

This specification defines the first release of OCaml Box2D. It defines the binding contract, not a
new physics engine.

## Documents

| File | Scope |
| --- | --- |
| [00-scope.md](00-scope.md) | Goals, baseline, coverage and exclusions |
| [01-architecture.md](01-architecture.md) | Layers, modules and native interface |
| [02-lifecycle.md](02-lifecycle.md) | Ownership, identity and cleanup |
| [03-runtime.md](03-runtime.md) | OCaml domains, native workers and C safety |
| [04-math-geometry.md](04-math-geometry.md) | Units, numeric rules, shapes and filters |
| [05-simulation.md](05-simulation.md) | Worlds, bodies, shapes and joints |
| [06-events-buffers.md](06-events-buffers.md) | Events, bulk transfer and lifetime |
| [07-queries-debug.md](07-queries-debug.md) | Spatial queries and debug data |
| [08-errors.md](08-errors.md) | Validation, failures and recovery |
| [09-determinism-integration.md](09-determinism-integration.md) | Replay and Lamplane integration |
| [10-build-distribution.md](10-build-distribution.md) | Dune, ABI, packages and CI |
| [11-testing-performance.md](11-testing-performance.md) | Tests, benchmarks and release criteria |
| [12-roadmap.md](12-roadmap.md) | Milestones and evidence |
| [13-references.md](13-references.md) | Primary sources and open decisions |
| [14-api-coverage.md](14-api-coverage.md) | Box2D 3.2.0 coverage by milestone |
| [15-m0-evidence.md](15-m0-evidence.md) | M0 test results and native builds |
| [16-m1-worlds.md](16-m1-worlds.md) | M1 world and value validation and test results |
| [17-m1-bodies-circles.md](17-m1-bodies-circles.md) | M1 body and circle validation and test results |
| [18-m1-geometry.md](18-m1-geometry.md) | M1 geometry validation and test results |
| [19-m1-shape-properties.md](19-m1-shape-properties.md) | M1 material, filter, and density tests |
| [20-m1-body-controls.md](20-m1-body-controls.md) | M1 body controls, exit checks, and free-motion smoke benchmark |
| [21-m2-movement.md](21-m2-movement.md) | M2 movement snapshots, buffer validation, and transfer measurements |
| [22-m2-sensor-events.md](22-m2-sensor-events.md) | M2 sensor snapshots, retained shape identities, and transfer measurements |
| [23-m2-contact-events.md](23-m2-contact-events.md) | M2 contact snapshots, atomic publication tests, and transfer measurements |
| [24-m2-transform-reads.md](24-m2-transform-reads.md) | M2 bulk transform reads, exit tests, and scalar comparison |
| [25-m3-distance-joints.md](25-m3-distance-joints.md) | M3 distance joints, ownership, and simulation tests |
| [26-m3-axis-joints.md](26-m3-axis-joints.md) | M3 revolute and prismatic joints, limits, motors, and springs |
| [27-m3-weld-wheel-motor.md](27-m3-weld-wheel-motor.md) | M3 weld, wheel, and motor joints and simulation results |
| [28-m3-joint-threshold-events.md](28-m3-joint-threshold-events.md) | M3 joint thresholds, copied events, and transfer measurements |
| [29-m3-spatial-queries.md](29-m3-spatial-queries.md) | M3 ray casts, AABB candidates, shape casts, and query measurements |
| [30-m3-debug-geometry.md](30-m3-debug-geometry.md) | M3 debug snapshots, capture measurements, and exit checks |
| [31-m4-deterministic-replay.md](31-m4-deterministic-replay.md) | M4 replay fixture, trace format, and direct C comparison |
| [32-m4-property-tests.md](32-m4-property-tests.md) | M4 seeded cases and failure reduction |
| [33-m4-free-motion-benchmark.md](33-m4-free-motion-benchmark.md) | M4 matched free-motion timing, allocation, and raw data |
| [34-m4-sleeping-and-workers.md](34-m4-sleeping-and-workers.md) | M4 sparse movement and native worker scaling |
| [35-m4-stacking-benchmark.md](35-m4-stacking-benchmark.md) | M4 matched stacked columns, stability, and tail latency |
| [36-m4-contact-sensor-benchmark.md](36-m4-contact-sensor-benchmark.md) | M4 matched contact and sensor timing, allocation, and sanitizer evidence |

## Reading rules

Requirements use stable IDs such as `LIFE-01`. The word must identifies a requirement. Examples and
provisional performance targets do not establish measured results.

The tagged Box2D headers define native behavior and signatures. These documents define the stricter
OCaml contract. If the two conflict, stop and record the difference before implementation.

The initial API examples are proposals. Final signatures belong in the public `.mli` files. Update
the specification when a signature changes a contract.
