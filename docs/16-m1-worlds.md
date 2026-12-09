# M1: World and value foundation

This slice implements `Vec2`, `Transform`, and `World`. It can create and step an empty world.
Bodies, shapes, and collision tests remain in M1. See the [public interface](../src/box2d.mli).

## Validation

| Operation | Rule and failure |
| --- | --- |
| `Vec2.v`, `add`, `sub`, `scale` | Coordinates, scale factors, and results must be finite and fit in single precision. Raise `Invalid_argument` otherwise. Values stay in OCaml precision until a native call. |
| `Transform.v`, `apply` | Check the angle before wrapping it to the interval from −π inclusive to π exclusive. Rotate counterclockwise, then translate. Check the result coordinates. Raise `Invalid_argument` on invalid input or result. |
| `World.config` | The worker count must be from 1 to `World.max_workers`. Raise `Invalid_argument` otherwise. Use a checked `Vec2.t` for gravity. Omitted fields keep the native defaults, except for one worker by default. |
| `Box2d.version`, `World.create` | Check the loaded version and precision. Raise `Box2d.Error` on a mismatch. Create definitions only after this check. Raise `Box2d.Error` if Box2D returns a null world or the binding runs out of tokens. |
| `World.step` | Require the owner domain and an open world. Require 1 to 64 substeps. The positive duration and reciprocal solver rates must fit in single precision. Raise `Invalid_argument` on invalid input. Raise `Box2d.Error` if the world failed or its native ID is invalid. |
| `World.destroy` | Require the owner domain. Close an open or failed world. This call does nothing for an already closed world. |
| `World.with_world` | Run caller code without holding the native gate. Close the world on return or on an exception. Cleanup can wait for a native call to finish. |
| `World.token`, `World.equal` | Require the owner domain for each handle. Compare binding tokens, not native IDs. These operations do not call Box2D and accept closed handles. |

An ordinary native call raises `Invalid_argument` if another call holds the gate. The scoped cleanup
in `World.with_world` can wait. It releases the runtime lock while it waits, so a thread on the same
domain can finish its native call. The garbage collector frees binding storage but does not close
worlds. Applications must close them explicitly or use `World.with_world`.

## Test results

Run date: 2026-12-09. Binding source: uncommitted M1 changes on base commit `35eb45c`.  The host
used Debian 13 x86-64, OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0 and GNU ld 2.44. The Box2D source was
tag `v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`. The release library used single
precision and kept upstream `-ffp-contract=off`. See [M0 build details](15-m0-evidence.md).

| Requirements in this slice | Test | Result |
| --- | --- | --- |
| `MATH-01` to `MATH-05`, value part of `TEST-01` | `dune runtest`, `world_smoke` | Native and dynamic bytecode passed. Tests covered finite limits, nonfinite input, result overflow, angle wrapping, and rotation with translation. |
| World parts of `LIFE-01` to `LIFE-09`, `LIFE-12` to `LIFE-13`, `LIFE-16`, `TEST-02` and `TEST-03` | `dune runtest`, `world_smoke` and `runtime_smoke` | Passed. Tests covered 256 world replacements, stale handle rejection, double destruction, and a null native result at the 128-world limit. The live-world count returned to zero after normal and exceptional cleanup. |
| `SIM-01` to `SIM-03`, `SIM-05`, `RT-01` to `RT-06`, world part of `TEST-04` | `dune runtest`, `world_smoke` and `runtime_smoke`; ten direct runs of `runtime_smoke.exe` | Passed. Tests stepped empty worlds with 1, 2, and 32 workers. They rejected invalid durations and substep counts, wrong domains, and concurrent calls. Scoped cleanup preserved the caller's exception when the gate was busy. |
| `BUILD-04`, `BUILD-06`, `ERR-01` | `sh scripts/installed-consumers.sh` and `sh scripts/reject-incompatible.sh "$DOUBLE_PREFIX"` | Passed for native code and bytecode. Both installed consumers opened, stepped, and closed a valid world. The rejection tests called `World.create` before `Box2d.version`, with a wrong reported version and with a real double-precision library. |
| `TEST-11`, world and value scope | `dune build --build-dir _build-sanitize --profile sanitize @sanitizer --force` with the GCC Debug Box2D build | Passed with native assertions, AddressSanitizer, UndefinedBehaviorSanitizer, and leak detection active. |

`dune build @all`, `dune build @install`, `dune build @doc`, and the format checks passed. The
[headless example](../examples/empty_world.ml) printed `Stepped world 1 for 60 ticks`. Clang 19.1.7
accepted the C stubs in a syntax check. The Dune tests also passed against the Clang-built Box2D
library with the GCC-built OCaml switch.

## Sanitizer follow-up

On 2026-12-09, with the locked OCaml 5.5.2 compiler on base commit `f3cff9d`, a local loop
reproduced CI's 40-byte mutex report on run 56 of `world_smoke`. An OCaml-only control ran
`Domain.spawn`, `Domain.join`, and `Gc.full_major`. It reported the same 40-byte mutex allocation
and a 48-byte condition variable. The control did not link Box2D.

For `TEST-11`, the `@sanitizer` alias now appends `c=1` to `OCAMLRUNPARAM`. This [OCaml runtime
option](https://ocaml.org/manual/5.5/runtime.html) runs full cleanup at process exit.  It keeps leak
detection active. The alias now includes `runtime_smoke` as well as the version and world tests.

With cleanup enabled, 200 world runs, 160 system-thread runs, and 100 OCaml-only control runs
passed. A separate program with a deliberate 193-byte C leak still failed. The full sanitizer alias
passed with the Debug Box2D build. The hosted workflow has not rerun with this change.

## Limits

- The runtime loader test preloads a fixture that aborts if world setup starts. The fixture supplies
  the single-precision creation symbol for the double-precision case. This lets the bytecode loader
  finish so the test can exercise the binding's precision check.
- The tests still run a major collection before exit to exercise the finalizer for binding control
  storage. The full shutdown option applies only to the sanitizer alias. No suppression is in use.
- Empty-world steps do not show parallel speedup or collision behavior. No benchmark applies to this
  slice. Binding allocation failure injection and failed-world recovery tests remain pending.
