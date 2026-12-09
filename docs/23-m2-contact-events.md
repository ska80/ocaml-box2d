# M2: Contact snapshots

Beads issue: `ocaml-box2d-5vy.2`.

`Event.Contact_begin` and `Event.Contact_end` copy the two shape tokens in native A and B order.
`Event.Contact_hit` also copies the point, normal, and approach speed. It preserves the native
values. The binding does not read, retain, or expose contact IDs. Box2D can invalidate a contact ID
without destroying either shape. See `EVT-07` in the [event contract](06-events-buffers.md).

The binding resolves the original shape tokens for an end event, even if both shapes are gone.  A
begin or hit event needs live shapes at capture time. The world publishes the six event families
together after capture succeeds. Only then does it clear the retained identities of destroyed
shapes. If any capture fails, the prior snapshot stays intact and the world becomes failed.

Each family has a typed reusable buffer. It stores the source world token and step sequence.  If
`copy_into` returns `Need_capacity n`, allocate a buffer of capacity `n` and retry without stepping
again. Do not access a buffer while a copy uses it. Earlier copies remain readable after world
destruction.

## Test results

Run date: 2026-12-09. Binding source: uncommitted changes on `785e308`. The host used Debian 13
x86-64, Linux 6.12.121, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44.  Box2D used
`v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build
record](15-m0-evidence.md) for the Release and Debug options.

| Requirements in this slice | Evidence |
| --- | --- |
| Contact parts of `SIM-04`, `SIM-10`, `LIFE-10`, `EVT-01` to `EVT-05`, `EVT-07`, `EVT-08`, and `TEST-06` | Native and bytecode tests passed for contact and hit flags, a begin without a hit, and end events after filtering and destruction. Contact and sensor end events kept the same destroyed shape token in one step. The native test compared every row with the C arrays in order, including a non-horizontal hit normal. It cleared the contact IDs and added a duplicate hit. The copies retained every row and payload field. |
| Contact parts of `BUF-01` to `BUF-08`, `BUF-10`, and `TEST-07` | Empty and exact copies passed. Refused copies left previous rows and metadata unchanged. Capacity retry did not advance the world. The C validator rejected the wrong layout, kind, dimension, length, metadata size, and overflowing capacity. After warming both banks of snapshot storage, 20 steps with stable counts needed no snapshot growth. |
| `RT-01` to `RT-03`, `EVT-03`, `EVT-06`, `BUF-09`, and contact parts of `TEST-04` and `TEST-12` | Busy, foreign-domain, and closed-world reads failed. Native tests injected a hit allocation failure, an expired end identity, a retired hit identity, a nonfinite normal, and a missing array. Each failure kept the advanced sequence and published no family. Failed worlds refused event reads and closed without leaking a world. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | Installed native and dynamic bytecode consumers copied a hit. Incompatible headers and libraries were rejected. The Debug build passed the full native `@sanitizer` suite with assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install`, `dune runtest --force`, and `dune build
@doc` passed. The sanitizer run used `dune build --profile sanitize @sanitizer --force`. Clang
19.1.7 accepted the changed C stubs with C17 warnings treated as errors. Hosted CI did not run on
this change. Bulk transform reads remain part of M2.

## Transfer smoke benchmark

The [driver](../bench/contact_transfer.ml) starts one or 1,000 separated circle pairs and takes one
step with one worker. Each pair produces one hit. Each run warms the destination with 100 copies,
then times 200,000 copies into reusable columns and 1,000 allocating `read` calls.  The process ran
on CPU 0 of an Intel Core i7-1165G7. Times use `gettimeofday`.  The table shows medians of five
runs. See the [raw data](data/m2-contact-transfer.csv).

| Hits | Operation | µs/call | OCaml allocated bytes/call |
| ---: | --- | ---: | ---: |
| 1 | Copy to reusable columns | 0.130 | 48.000 |
| 1 | Allocate buffer and read records | 1.056 | 1016.096 |
| 1,000 | Copy to reusable columns | 1.471 | 48.000 |
| 1,000 | Allocate buffer and read records | 238.639 | 200816.096 |

Copy allocation stayed constant with row count. These measurements exclude the solver and snapshot
capture. They do not report native allocations separately or qualify the M4 performance targets.  To
repeat the measurement with the Release Box2D install, run from the repository root:

```sh
dune build --profile release bench/contact_transfer.exe
for round in 1 2 3 4 5; do
  for pairs in 1 1000; do
    taskset -c 0 _build/default/bench/contact_transfer.exe "$pairs"
  done
done
```
