# M2: Bulk transform reads and exit checks

Beads issues: `ocaml-box2d-5vy.3` and `ocaml-box2d-5vy`.

`Transform_buffer.read_into` reads current poses in input token order. A pose is a position and
rotation. Repeated tokens produce repeated rows. The buffer records the source world and the last
step sequence, but it is not an event snapshot. It reflects manual pose changes between steps.

Pass a C-layout `int64` Bigarray for the tokens. To read a prefix, pass a slice of that Bigarray.
Do not modify the input or access the destination during the read. If `read_into` returns
`Need_capacity n`, allocate a buffer of capacity `n` and retry. A refused read leaves rows and
metadata unchanged.  Use `Transform_buffer.read` to obtain an array of records instead of reusing a
buffer.

The binding resolves all body tokens before any Box2D read, as specified by `SIM-16` and `LIFE-15`.
It uses private per-world storage to stage the poses. This lets it reject an invalid native pose
without publishing part of the batch. Staging growth can fail with `Out_of_memory` and leave the
world usable. A native inconsistency fails the world. Neither failure advances the sequence.

## Test results

Run date: 2026-12-09. Binding source: uncommitted changes on `9714de4`. The host used Debian 13
x86-64, Linux 6.12.121, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44. Box2D used
`v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build
record](15-m0-evidence.md) for Release and Debug options.

| Requirements in this slice | Evidence |
| --- | --- |
| `SIM-16`, `LIFE-15`, `ARCH-08`, `BUF-01`, `BUF-02`, `BUF-04`, `BUF-08` | Native and bytecode tests compared bulk positions exactly with scalar poses. They compared rotations by cosine and sine because the scalar API returns an angle. Tests covered repeated tokens, disabled bodies, changes before and after stepping, empty reads, and copies after world destruction. |
| `BUF-03`, `BUF-05`, `BUF-06`, `BUF-10`, `TEST-07` | Capacity retries kept the sequence and did not change earlier rows. A full column and a slice of an unused tail both failed the overlap test. Private checks rejected invalid kinds, dimensions, layout, size, and overflow. The public interface states the access restrictions during a read. |
| `BUF-07`, `RT-01` to `RT-03`, `ERR-04`, `TEST-04`, `TEST-12` | Busy, closed-world, and wrong-domain reads failed. A bad token after a valid token made no native transform read. A test forced staging growth to fail. The world and destination remained unchanged, retry succeeded, and 20 reads at that size needed no growth. An invalid second native pose failed the world without publishing any row. Cleanup returned the live-world count to zero. |
| `BUILD-04`, `BUILD-06`, `TEST-11` | Installed native and bytecode consumers read a bulk pose. Incompatible headers and libraries were rejected. The Debug `@sanitizer` suite passed with native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
The Debug run used `dune build --profile sanitize @sanitizer --force`. Clang 19.1.7 accepted the
changed C stubs with C17 warnings treated as errors. Hosted CI did not run on this change.

The M2 exit checks passed locally. The [movement](21-m2-movement.md),
[sensor](22-m2-sensor-events.md), and [contact](23-m2-contact-events.md) records cover the six event
families. The full suite reran those tests, including retained identities and step failure. The
transform results below complete the scalar comparison and allocation evidence for M2. Joint
threshold events belong to M3.

## Scalar and bulk read benchmark

The [driver](../bench/transform_reads.ml) reads the same static bodies through two public APIs.  The
scalar loop uses existing body handles and calls `Body.transform` for each. It allocates a pose with
an angle. The bulk path uses prefilled tokens and writes cosine and sine into reusable
columns. These are the normal costs of each interface, not a matched C comparison.

Each process warms both paths with 20 batches. It then times batches that read two million poses per
path. The benchmark used the Release Box2D build and CPU 0 of an Intel Core i7-1165G7. The table
shows medians of five runs. See the [raw data](data/m2-transform-reads.csv).

| Bodies | Scalar µs/batch | Bulk µs/batch | Throughput ratio | Scalar OCaml bytes/batch | Bulk OCaml bytes/batch |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | 96.245 | 22.484 | 4.28× | 160000.048 | 48.048 |
| 10,000 | 1159.620 | 287.460 | 4.03× | 1600000.480 | 48.480 |
| 50,000 | 8237.773 | 2580.202 | 3.19× | 8000002.400 | 50.400 |

Bulk OCaml allocation stayed about 48 bytes per batch plus measurement overhead. Native allocation
is not part of the byte counts. Buffer creation and native staging growth take place outside the
timed loop. This smoke benchmark does not qualify the M4 latency or matched C targets.

To repeat the measurement with the Release Box2D install, run from the repository root:

```sh
dune build --profile release bench/transform_reads.exe
for round in 1 2 3 4 5; do
  for bodies in 1000 10000 50000; do
    taskset -c 0 _build/default/bench/transform_reads.exe "$bodies"
  done
done
```
