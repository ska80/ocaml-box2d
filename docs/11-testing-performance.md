# Testing and performance

## Correctness tests

TEST-01. Test value constructors, finite numeric conversion, degenerate geometry and 64-bit filter
masks. Cover limits and invalid input.

TEST-02. Test world creation, body creation, shape creation, joint creation and all destruction
orders. Test repeated destruction, stale handles, foreign handles and exception cleanup.

TEST-03. Test reuse of native IDs and binding token uniqueness. Inject a retained-ID collision and
verify that cleanup remains possible.

TEST-04. Test wrong-domain calls and concurrent entry. Exercise native steps with multiple
workers. Verify gate release on every exception path.

TEST-05. Test free fall, resting contacts, sleeping, impulses, kinematic movement, filters and
sensors. Test each supported joint and continuous collision with controlled fixtures.

TEST-06. Test event order and counts, destroyed-shape end events, manual transform changes and
snapshot lifetime. Compare bulk and convenience readers row for row.

TEST-07. Test zero capacity, exact capacity, insufficient capacity and retry. Test invalid Bigarray
layout and arithmetic overflow at the private C boundary.

TEST-08. Test closest and all-hit casts, initial overlap behavior, AABB candidates, shape casts and
debug collection. Compare results against matched native fixtures.

TEST-09. Test repeated replay, worker counts and canonical state hashes. Report the platform and
native build for each result.

TEST-10. Use deterministic property tests for resource sequences, geometry and buffer
boundaries. Record failing seeds and minimize failures. A property test generates inputs to test a
general rule.

TEST-11. Run native assertions, AddressSanitizer and UndefinedBehaviorSanitizer with compatible
toolchains. Investigate reported errors and document any runtime-tool limitations. Do not suppress
binding defects.

TEST-12. Inject binding allocation failures at creation, registry growth, event capture and query
collection. Test recovery and failed-world cleanup. Use test-only injection hooks.

## Benchmark workloads

| Workload | Initial sizes | Measurements |
| --- | --- | --- |
| Free motion | 1k, 10k, 50k bodies | Step and movement copy |
| Stacking | 1k, 5k, 10k bodies | Solver cost and stability |
| Sleeping | 10k bodies, mixed active ratios | Step and sparse movement copy |
| Resource churn | 100, 1k creations and destructions per tick | Latency and native memory |
| Contact and sensor events | 1k, 10k event-producing shapes | Capture and output transfer |
| Transform reads | 1k, 10k, 50k bodies | Scalar versus bulk |
| Queries | 100, 1k casts per tick | Closest and all-hit cost |
| Parallel scaling | 1, 2, 4, 8 workers where available | Step time and throughput |
| Long simulation | At least 30 minutes | Memory, GC and latency |

PERF-01. Build matched C and OCaml programs with the same native library, definitions, command
order, step duration and workers. Use release builds for timed measurements.

PERF-02. Separate native step time, binding snapshot capture, caller-buffer transfer and application
processing. Include equivalent event copying in the C comparison. Report total time and the
components.

PERF-03. Use at least 120 warm-up ticks and 1,000 measured ticks for steady workloads. Repeat each
case at least five times. Record p50, p95, p99, maximum and throughput.

PERF-04. Record CPU, architecture, operating system, compiler, OCaml version, Box2D version, build
flags, worker count and workload seed. Record OCaml allocation and GC counts. Measure native memory
separately.

PERF-05. Use reusable buffers after warm-up. Measure capacity growth separately. Do not combine a
first allocation with the steady-state copy cost.

## Provisional performance targets

These are design targets, not measured results. Reassess them on documented reference hardware
during M4.

| Metric | Initial target |
| --- | --- |
| Matched step plus event capture, 10k bodies | OCaml p95 no more than 1.10 times matched C p95 |
| Movement copy after warm-up | No per-row OCaml allocation |
| Bulk transfer | At least 2 times scalar throughput for 10k transforms |
| Resource churn | No retained live resource after explicit cleanup |
| Long run | No unbounded binding-owned memory growth after stable capacity |

PERF-06. Publish raw benchmark data and the measurement procedure. Report absolute times as well as
ratios. Do not extrapolate the existing Lamplane motion benchmark to rigid body simulation.

PERF-07. If a target fails, record the workload, measured difference and likely cause. Fix the issue
or obtain an explicit scope decision before release.
