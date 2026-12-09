# M3: Joint threshold events

Beads issue: `ocaml-box2d-m3.4`.

Set `Joint.set_force_threshold` in newtons or `Joint.set_torque_threshold` in newton-meters.  Both
thresholds default to `None`. A report identifies a joint. It does not break the joint.  Box2D can
report the same joint again on the next step. To check a sleeping joint, call `Joint.wake_bodies`
before the step. See [SIM-15](05-simulation.md#joints).

`Event.Joint_threshold` copies joint tokens in native order. Box2D does not provide the measured
load or the reason for a report. The binding resolves each joint while it is live, before it
publishes any event family. If you destroy a joint after the step, the copied token stays readable
but `Joint.find` no longer resolves it. No retired-joint mapping is needed.

Use `copy_into` to reuse a buffer. If it returns `Need_capacity n`, allocate capacity `n` and retry
without another step. The buffer records the source world and step sequence. It belongs to the
caller and does not depend on the world's lifetime.

## Test results

Run date: 2026-12-09. Binding source: uncommitted changes on `be50f64`. The reference host used
Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44. Box2D used `v3.2.0`,
commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build record](15-m0-evidence.md)
for Release and Debug options.

| Requirements in this slice | Evidence |
| --- | --- |
| `SIM-15`, `MATH-03`, `ERR-02`, and joint parts of `EVT-01`, `EVT-02`, `EVT-04`, `EVT-05`, `EVT-08`, `LIFE-14`, and `TEST-06` | Native and bytecode tests passed for threshold validation, force and torque reports, consecutive reports, and sleep and wake behavior. Joint lookup still worked after a report. Explicit and cascade destruction left earlier tokens readable. The native order test reused a slot and compared each row with the actual Box2D array. |
| Joint parts of `BUF-01` to `BUF-08`, `BUF-10`, and `TEST-07` | Empty copies and exact retries preserved the correct metadata. Refused copies left earlier rows and metadata unchanged. The C validator rejected the wrong kind, dimension, layout, length, metadata size, and overflowing capacity. After warming both banks, 20 steps with steady counts required no snapshot growth. |
| `RT-01` to `RT-03`, joint parts of `SIM-04`, `EVT-03`, `EVT-06`, `BUF-09`, `LIFE-17`, `TEST-04`, and `TEST-12` | Busy, wrong-domain, and closed-world calls failed. A native test replayed a destroyed joint ID after a valid row. Other tests supplied a missing event array or failed snapshot allocation. No family published on failure. The sequence advanced, the earlier caller copy stayed intact, and cleanup returned the live-world count to zero. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | The installed native and dynamic bytecode consumers copied a threshold report from a motor joint. Incompatible-library checks passed. The Debug suite passed with native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
The Debug run used `dune build --profile sanitize @sanitizer --force`. Clang 19.1.7 accepted the
changed C stubs in C17 mode with warnings treated as errors. Hosted CI did not run on this change.

## Transfer smoke benchmark

The [driver](../bench/joint_threshold_transfer.ml) uses one Box2D worker and one or 1,000 separate
awake distance joints. Each joint has a zero force threshold. One step prepares the snapshot. Each
process warms the destination with 100 copies, then times 200,000 copies and 1,000 allocating reads.
The process ran on CPU 0 of an Intel Core i7-1165G7. Times use `gettimeofday`. The table shows
medians from five runs. See the [raw data](data/m3-joint-threshold-transfer.csv).

| Reports | Operation | µs/call | OCaml allocated bytes/call |
| ---: | --- | ---: | ---: |
| 1 | Copy into reusable buffer | 0.052 | 48.000 |
| 1 | Allocate buffer and read records | 0.410 | 384.096 |
| 1,000 | Copy into reusable buffer | 0.219 | 48.000 |
| 1,000 | Allocate buffer and read records | 44.641 | 48336.096 |

Copy allocation stayed constant with row count. These measurements exclude stepping, native snapshot
capture, and staging growth. They do not qualify the M4 performance targets.  To repeat the
measurement with the Release Box2D install, run from the repository root:

```sh
dune build --profile release bench/joint_threshold_transfer.exe
for round in 1 2 3 4 5; do
  for rows in 1 1000; do
    taskset -c 0 _build/default/bench/joint_threshold_transfer.exe "$rows"
  done
done
```
