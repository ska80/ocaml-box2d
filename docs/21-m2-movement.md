# M2: Movement snapshots

`World.step` copies body movement events before it releases the native gate. A snapshot contains the
body token, position, rotation as cosine and sine, and the native sleep flag. The rows keep Box2D's
order. They do not borrow Box2D memory.

The binding fills staging storage and swaps it with the live snapshot after a successful capture.
Both allocations can be reused. If capture fails, the previous completed snapshot stays intact and
the binding marks the world failed. `World.step_sequence` still counts the native advance. The owner
can read the sequence and destroy the world, but cannot read its events after a failure.

## Copy and lifetime

Use `Event.Movement.copy_into` to fill a reusable buffer. If the capacity is too small, allocate a
larger buffer and retry without another simulation step:

```ocaml
let rec copy_movement world buffer =
  match Box2d.Event.Movement.copy_into world buffer with
  | Copied _ -> buffer
  | Need_capacity capacity ->
      copy_movement world (Box2d.Event.Movement.create ~capacity)
```

Read only indices below `Event.Movement.length buffer`. The buffer also records the source world and
step. A successful empty copy before the first step has a world token but no step sequence.  A
completed empty step has both. The caller keeps all copied data after closing the world.

The binding checks capacities, kinds, dimensions, lengths, and C layout at the native boundary.  It
allocates each column separately, so the buffer does not accept caller-supplied arrays. Do not
access the buffer while a native copy uses it. `Event.Movement.read` provides a record array when a
reusable buffer is not needed.

## Test results

Run date: 2026-12-09. Binding source: uncommitted M2 changes on base commit `1643f5c`.  The host
used Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44.  Box2D used tag
`v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build
record](15-m0-evidence.md) for Release and Debug build details.

| Requirements in this slice | Evidence |
| --- | --- |
| Movement parts of `SIM-04`, `EVT-01` to `EVT-06`, `EVT-08`, and `TEST-06` | Native and bytecode tests passed for counts, sleep flags, body tokens, rotation, and lifetime. A matched C fixture confirmed the native order C, B, D after replacing a body in the awake set. Mutating or destroying bodies did not change the previous snapshot. |
| Movement parts of `BUF-01` to `BUF-08`, `BUF-10`, and `TEST-07` | Tests compared record and bulk rows, checked empty and exact capacity, retried a short copy, and reused a buffer across worlds. The native boundary rejected wrong kinds, layout, dimensions, lengths, metadata length, and overflowing capacity. |
| `RT-01` to `RT-03` and movement part of `TEST-04` | Wrong-domain and busy-gate calls failed without changing the caller's copy. |
| `BUF-07`, `BUF-09`, and movement part of `TEST-12` | The native test observed two staging allocations and no growth in the next 20 equal-size steps. Test-only wrappers forced an allocation failure and an unknown body ID. Each advanced the step sequence, failed the world, and preserved the previous caller copy. Cleanup returned the live-world count to zero. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and bytecode consumers and incompatible-library checks passed. `dune build --profile sanitize @sanitizer --force` passed with native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install`, and `dune runtest --force` passed. Clang
19.1.7 passed a C17 syntax check with warnings treated as errors. The rotation test compares the
geometry, not exact trigonometric results. For the rotated fixture, the tagged C library and the
copied row gave `cosine = 0.877261877, sine = 0.480012089`.

## Transfer smoke benchmark

The Dune Release consumer used one Box2D worker, gravity off, sleep off, and continuous collision
off. It used one or 1,000 separated dynamic circles with equal velocity. It ran 120 warm-up steps
and 100 warm-up copies. Each of five runs timed 1,000 steps, 20,000 copies of the prepared snapshot,
and 1,000 record-array reads of the filled buffer. The process ran on CPU 0 of an Intel Core
i7-1165G7. The table reports medians across runs. Times use `gettimeofday`.

| Rows | Operation | µs/call | OCaml allocated bytes/call |
| ---: | --- | ---: | ---: |
| 1 | Step and capture | 1.233 | 0.096 |
| 1 | Copy to reusable columns | 0.049 | 48.005 |
| 1 | Allocate record array | 0.023 | 192.096 |
| 1,000 | Step and capture | 74.036 | 0.096 |
| 1,000 | Copy to reusable columns | 0.536 | 48.005 |
| 1,000 | Allocate record array | 88.355 | 152040.096 |

The copy allocation stayed constant with row count. The measurement includes the result and the
measurement code. The scratch drivers and samples are in `/tmp/ocaml-box2d-m2-movement.kDGu6DxR/` on
the reference host. This smoke benchmark does not compare matched C capture or qualify release
performance targets.

## Remaining M2 work

Sensor and contact snapshots still need retained shape identities and destruction tests. Bulk
transform reads and buffer coverage for the other event families are also pending. Hosted CI has not
run with this change.
