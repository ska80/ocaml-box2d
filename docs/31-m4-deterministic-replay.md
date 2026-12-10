# M4: Deterministic replay fixture

Beads issue: `ocaml-box2d-m4.1`.

The [replay fixture](../test/replay_fixture.ml) runs 128 independent lanes for 144 ticks. A lane
contains a falling disk, a floor with a sensor, and a disk tethered by a distance joint. The world
uses gravity `(0, -10)` m/s², no sleeping, and no continuous collision. Each step is 1/60 second
with four substeps. The recipe uses no random inputs.

At tick 18, the fixture applies a fixed lateral impulse to each tethered disk. At tick 72, it
replaces each fallen disk's shape and resets the body pose and velocities. At tick 108, it removes
every fourth joint. Each command runs before its step in lane order. The replacement check requires
the old disk identity in each contact end and sensor end report.

The [direct C fixture](../test/replay_native_stubs.c) uses the same ordered recipe, worker count,
and Box2D library. It runs in a separate world after the binding world closes. It uses only the
public Box2D API. The native comparator is test code, not a second simulation API.

## Canonical trace

A canonical trace is an ordered copy of the selected state and events. It encodes 32-bit words in
little-endian order. Floats use their IEEE 754 single-precision bit patterns. The fixture preserves
signed zero and applies no numerical tolerance.

Each frame starts with its byte length, tick number, and body count. It then records the bodies in
creation order. Each body row contains a logical ID, position, rotation cosine and sine, linear and
angular velocity, and awake flag. The OCaml fixture reads the rotation columns directly.  It does
not convert through the scalar angle API.

After the body rows, each event family has a count followed by its rows in native order:

| Family | Rows in one reference trace |
| --- | ---: |
| Movement | 36,864 |
| Sensor begin | 256 |
| Sensor end | 128 |
| Contact begin | 256 |
| Contact end | 128 |
| Contact hit | 256 |
| Joint threshold | 17,248 |

A logical ID identifies a resource within the fixture. Old and replacement shapes have different
logical IDs. The trace never includes a binding token, native ID, or pointer. The test compares all
trace bytes. It reports the first differing tick and byte if the traces diverge. The printed MD5
digest identifies the tested trace but does not replace the byte comparison.

## Test results

Run date: 2026-12-10. Binding source: uncommitted tests on `e3b97fa`. The reference host used Debian
13 x86-64, Linux `6.12.121+deb13-amd64`, an Intel Core i7-1165G7, locked OCaml 5.5.2, Dune 3.25.0,
GCC 14.2.0, and GNU ld 2.44. Both programs loaded single-precision Box2D `v3.2.0`, commit
`178495ba35695aefe9c321e569d2277f06db3b90`. The Release library used `-O3 -DNDEBUG`.  The Debug
library used native assertions and `BOX2D_SANITIZE=ON`. See the [build record](15-m0-evidence.md)
for the native options. The builds and C fixture used `-ffp-contract=off` and no fast-math.

| Requirement | Local evidence |
| --- | --- |
| `DET-01` to `DET-04`, `TEST-09` | Native and bytecode each compared two one-worker and two four-worker runs byte for byte. All seven event families produced rows. The replacement checks found all 128 old disk identities in both end-event families. |
| `DET-05` | The native OCaml trace matched the direct C traces at one and four workers. The match covered all 144 frames, not only the final body state. |
| `DET-06`, `DET-07` | The observed result applies to this fixture and the named Linux builds. It does not qualify other platforms, rollback, or complete Box2D state. |
| `TEST-11` | The full native Debug suite passed with assertions, ASan, UBSan, and leak detection. Clang 19.1.7 accepted the C fixture in C17 mode with warnings treated as errors. |

The regular suite, Dune Release runs, and native Debug runs reported the same reference trace:
`3,627,008` bytes with digest `b785d9ebab95ac685e9a339c3ba167da`. The test does not pin this digest
as a cross-build requirement. The same-run byte comparisons provide the acceptance check.

`dune pkg validate-lockdir`, `dune build @all @install @doc`, and `dune runtest --force` passed.
Run the following commands from the repository root with the Release Box2D install:

```sh
dune exec --profile release ./test/replay_smoke.exe
CAML_LD_LIBRARY_PATH="$PWD/_build/default/src" \
  dune exec --profile release ./test/replay_smoke.bc
dune exec --profile release ./test/replay_native_smoke.exe
```

Hosted CI did not run on this change. Property tests, matched timing benchmarks, and release
qualification remain in M4.
