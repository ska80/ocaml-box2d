# M2: Sensor snapshots and retained shape identities

Beads issue: `ocaml-box2d-5vy.1`.

`Event.Sensor_begin` and `Event.Sensor_end` copy pairs of sensor and visitor tokens. Each family has
its own reusable buffer, with two `int64` columns and source world and step metadata. The binding
keeps native order. It does not borrow Box2D arrays.

A tombstone is a record for a destroyed shape. Direct and cascade destruction remove live token
access and leave the existing entry indexed by native ID. This does not allocate a new entry.  Only
end events can use a tombstone. A begin event must resolve both shapes to live entries.

The step stages movement and both sensor families before publishing any of them. The binding then
clears the tombstones. If capture fails, the world keeps its previous completed snapshot and becomes
failed. The owner can still read the sequence and close the world. Old caller copies remain
usable. If Box2D reuses a retained shape ID, the binding marks the world failed and reports the
collision instead of registering the new shape.

## Copy rules

| Operation | Rule |
| --- | --- |
| `Sensor_begin.count`, `Sensor_end.count` | Require an open world on its owner domain and take the native gate. Count only the requested family. |
| `Sensor_begin.copy_into`, `Sensor_end.copy_into` | Use C-layout `int64` columns and checked capacity. A refused copy leaves rows and metadata unchanged. Do not access the destination during a native copy. |
| `rows`, `read` | Allocate event records in snapshot order. They carry binding tokens, not native IDs. `Shape.find` returns `None` for destroyed shapes in an open world. |

## Test results

Run date: 2026-12-09. Binding source: uncommitted M2 changes on base commit `32d6781`.  The
reference host used Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld
2.44. Box2D used tag `v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native
build record](15-m0-evidence.md) for Release and Debug build options.

| Requirements in this slice | Evidence |
| --- | --- |
| `LIFE-10`, `LIFE-11`, `LIFE-12`, sensor portions of `EVT-01` to `EVT-06`, `EVT-08`, `TEST-03`, and `TEST-06` | Native and bytecode tests passed for event flags, direct replacement, cascade destruction of both shapes, old snapshot lifetime, and native order. A C fixture confirmed begin and end order B, A after native slot reuse. A native wrapper forced a retained-ID collision. The binding reported it, failed the world, and closed it without leaking the new native shape. |
| Sensor portions of `BUF-01` to `BUF-08`, `BUF-10`, and `TEST-07` | Tests compared record and column results, checked empty metadata, and retried short buffers without advancing the world. Neither a zero-capacity refusal nor a refusal of a filled buffer changed its data or metadata. Common native buffer validation remains covered by the movement tests. |
| `RT-01` to `RT-03`, sensor portions of `SIM-04`, `BUF-09`, and `TEST-04` and `TEST-12` | Busy and wrong-domain reads failed. Native wrappers injected sensor allocation failure, a retired ID in a begin event, and an expired ID in a replayed end event. Failed captures retained the advanced sequence and refused all event reads. The earlier caller copy survived, and cleanup returned the live-world count to zero. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and bytecode consumers and incompatible-library checks passed. The Debug build passed `dune build --profile sanitize @sanitizer --force` with native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install`, and `dune runtest --force` passed. Clang
accepted the changed C stubs in a C17 syntax check with warnings treated as errors.

## Transfer smoke benchmark

The Release consumer used one Box2D worker and an Intel Core i7-1165G7 on CPU 0. The scene had one
or 1,000 separated sensor and visitor pairs. It made one step to prepare the begin snapshot and
warmed the destination with 100 copies. Each of five runs timed 20,000 copies of that prepared
snapshot and 1,000 record-array reads. Times use `gettimeofday`. The table reports medians.

| Pairs | Operation | µs/call | OCaml allocated bytes/call |
| ---: | --- | ---: | ---: |
| 1 | Copy to reusable columns | 0.039 | 48.005 |
| 1 | Allocate record array | 0.020 | 120.096 |
| 1,000 | Copy to reusable columns | 0.149 | 48.005 |
| 1,000 | Allocate record array | 47.674 | 80040.096 |

Copy allocation stayed constant with row count. This smoke test does not time stepping, native
capture, or different sensor counts per step. The scratch drivers and samples are in
`/tmp/ocaml-box2d-m2-sensors.lD2SIzVm/` on the reference host. Hosted CI has not run on this change.
