# Implementation roadmap

Each milestone must produce working code, public interfaces and evidence. Do not mark a milestone
complete from a plan alone.

## M0: Build foundation

- Create the Dune project, lock directory, release metadata, and private C stub library.
- Implement native discovery, the ABI probe and runtime version validation.
- Add CI, a minimal native and bytecode consumer, and the coverage matrix.

Exit gate: BUILD-01 through BUILD-06 pass on the reference host. Wrong version and precision tests
reject the input. Record the exact native build.

See the [M0 evidence](15-m0-evidence.md) and [coverage matrix](14-api-coverage.md).

## M1: Safe simulation

- Implement value types, world ownership, body and shape registries, and native stepping.
- Implement scalar body and shape operations, numeric validation and exception-safe cleanup.
- Implement domain ownership, the process gate and native worker configuration.

Exit gate: lifecycle, math, runtime and scalar simulation tests pass. Run a headless falling-body
example. No stale handle reaches a native mutation. Event capture requirements take effect in M2.

The exit checks passed on the reference host. The evidence records cover [worlds and
values](16-m1-worlds.md), [bodies and circles](17-m1-bodies-circles.md),
[geometry](18-m1-geometry.md), [shape properties](19-m1-shape-properties.md), and [body controls and
qualification](20-m1-body-controls.md).

## M2: Events and bulk transfer

- Implement copied movement, sensor and contact snapshots with retained shape mappings.
- Implement typed reusable buffers, bulk transform reads and capacity reporting.
- Add native identity, destruction-event and allocation-failure regression tests.

Exit gate: EVT and BUF requirements pass for M2 event families. Compare scalar and bulk data. Test
the step failure path and report allocation measurements.

The exit checks passed on the reference host. See the evidence for [movement](21-m2-movement.md),
[sensors](22-m2-sensor-events.md), [contacts](23-m2-contact-events.md), and [bulk transform
reads](24-m2-transform-reads.md). Beads epic `ocaml-box2d-5vy` records the M2 work.

## M3: Joints, queries and debug

- Implement the six supported joint types and joint threshold events.
- Implement spatial queries with native collectors and explicit output capacity.
- Implement renderer-independent debug geometry and joint lifetime tests.

Exit gate: all first-release feature rows in the coverage matrix have implementation and
tests. Native assertions and sanitizer jobs pass within their documented scope.

The [distance joint slice](25-m3-distance-joints.md) adds joint ownership and local frames. The
[revolute and prismatic slice](26-m3-axis-joints.md) adds hinges and sliders. The [weld, wheel, and
motor slice](27-m3-weld-wheel-motor.md) adds the last three joint types. [Joint threshold
reports](28-m3-joint-threshold-events.md) now publish with the other event families. The [query
slice](29-m3-spatial-queries.md) adds ray casts, shape casts, and AABB candidates. The [debug
geometry slice](30-m3-debug-geometry.md) adds immutable renderer-independent snapshots.  The M3 exit
checks passed on the reference host. Beads epic `ocaml-box2d-m3` records the work.

## M4: Qualification and release 0.1

- Add reproducible replay fixtures, property tests and matched C benchmarks.
- Test clean installation, native and bytecode consumers, and supported compiler versions.
- Add examples, API documentation, benchmark reports and a change log.

Exit gate: all required correctness and CI jobs pass. Resolve provisional performance
targets. Review opam naming and license. Publish the release only after these gates pass.

The [replay fixture](31-m4-deterministic-replay.md) compares exact state and events at one and four
workers with a direct C run. The [seeded property tests](32-m4-property-tests.md) cover resource
lifetimes, geometry, and buffer boundaries. The [free-motion
benchmark](33-m4-free-motion-benchmark.md) records matched C and OCaml timing and copy
allocation. The [sleeping and worker-count cases](34-m4-sleeping-and-workers.md) measure sparse
movement and scaling. The [stacking benchmark](35-m4-stacking-benchmark.md) measures solver cost and
checks stability. The [contact and sensor benchmark](36-m4-contact-sensor-benchmark.md) measures
steady event capture and transfer. Beads epic `ocaml-box2d-m4` tracks the remaining qualification
work.

## M5: Lamplane adapter (external project)

Implement the optional adapter in Lamplane after release 0.1. Start with a headless scene and a
minimal physical puzzle. Measure synchronization and rendering costs independently.

M5 is not a release gate for the binding. It must not add a Lamplane dependency to `box2d`.

## Deferred work

Consider chain shapes, standalone collision functions, additional platforms and independent-world
parallel calls after 0.1. Review double precision and experimental native features as separate
specifications.

## Evidence record

For each milestone, record the commit, requirement IDs, test commands, host details, actual results,
known limitations and unresolved failures. Store the evidence with the project documentation.
