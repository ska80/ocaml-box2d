# M0 evidence: build foundation

Run date: 2026-12-08. Binding source: uncommitted M0 changes on base commit `f901d50`.

## Reference builds

The host ran Debian 13 with Linux `6.12.118+deb13-amd64` and glibc 2.41. It used an x86-64 Intel
Core i7-1165G7. The OCaml switch used OCaml 5.5.2 and GCC 14.2.0. The linker was GNU ld 2.44.  Dune
and dune-configurator were 3.25.0. CMake was 3.31.6 and pkg-config was 1.8.1.

Each native build used tag `v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`.  CMake used
Ninja, shared libraries, and no samples, native unit tests, benchmarks, or docs.  The builds kept
the upstream `-ffp-contract=off` setting. See the [build script](../scripts/install-box2d.sh).

| Native build | Compiler and options | Use |
| --- | --- | --- |
| `libbox2d.so.3.2.0`, single precision | GCC 14.2.0, Release (`-O3 -DNDEBUG`) | Reference package and consumer tests |
| `libbox2d.so.3.2.0`, double precision | GCC 14.2.0, Release, `BOX2D_DOUBLE_PRECISION=ON` | Configuration and runtime rejection tests |
| `libbox2dd.so.3.2.0`, single precision | GCC 14.2.0, Debug (`-g`, no `NDEBUG`), `BOX2D_SANITIZE=ON` | Native assertions, AddressSanitizer and UndefinedBehaviorSanitizer smoke test |
| `libbox2d.so.3.2.0`, single precision | Clang 19.1.7, Release | Package build and both smoke tests against the Clang-built library |

## Results

| Requirements | Test or other evidence | Result |
| --- | --- | --- |
| `BUILD-01`, `BUILD-02`, `BUILD-05`, `ARCH-01`, `ARCH-02` | `dune build @all` from a clean build directory with a separate native install. `dune build -p box2d @install @runtest` exercised the package build. | Passed. Dune used `pkg-config` and the C17 probe. The package contains `Box2d` and its stubs, not a second public library or a copy of Box2D. |
| `BUILD-03`, `BUILD-11` | `sh scripts/reject-incompatible.sh "$DOUBLE_PREFIX"` with the reference library in the main search paths. | Passed. Configuration rejected a missing package, metadata changed from `3.2.0` to `3.2.1` at the same path, a mismatched header, and double-precision flags. The link probe also rejected the double-precision library without its macro. |
| `BUILD-04`, `ERR-01` | `dune runtest` and the runtime part of `scripts/reject-incompatible.sh`. | Both modes reported `Box2D 3.2.0 (single precision)` with the reference library. Both raised `Box2d.Error` for a replacement that reported `3.2.1` and for the real double-precision build. These tests did not rebuild the consumers with the replacements. |
| `BUILD-06`, shared library part of `BUILD-10` | `dune build @install` and `sh scripts/installed-consumers.sh`. | Passed. A separate Dune project built and ran native and dynamic bytecode consumers from a temporary install. Both printed `Box2D 3.2.0 (single precision)`. |
| `BUILD-07`, `BUILD-12` | `box2d.opam`, install manifest and `opam lint box2d.opam`. | One package, one public library and an installed MIT license. Opam lint warned about missing homepage and bug report URLs. Publication and name review remain open. |
| `BUILD-08`, M0 part of `BUILD-09` | Pinned build script, local build and test commands, and [CI workflow](../.github/workflows/ci.yml). | The local builds and `actionlint` passed. The hosted jobs have not run. |
| `TEST-11`, M0 scope | `dune build --build-dir _build-sanitize --profile sanitize @sanitizer`, then 20 direct runs of its native smoke test. | Passed with no sanitizer reports. The executable linked the sanitizer runtimes, and the C stub object contained sanitizer checks. |
| `SCOPE-07` | [Coverage matrix](14-api-coverage.md) against the v3.2.0 headers. | Records the build probe, the public M0 API and planned release coverage. |

The public API docs built with `dune build @doc`. Formatting and shell checks passed.

For the `BUILD-05` recheck, the installer built and installed the reference library in `.box2d/`.
The Dune build, tests, installed consumers, and rejection checks passed with that installation.  The
sanitizer smoke test passed with a separate build under `.box2d/`.

For the `BUILD-09` recheck, a local Debian 13 container installed the workflow's system
dependencies.  The GCC build, installed consumers, rejection checks, and sanitizer smoke test
passed. The container used the existing OCaml 5.5.2 switch. This run did not test the hosted GitHub
actions or switch setup.

A `BUILD-02` and `BUILD-06` follow-up ran `dune exec examples/empty_world.exe` with the checkout
installation and neither native search variable set. It also ran with an external Dune build
directory. The native executable and bytecode stub recorded `.box2d/lib` as their loader search
path. The installed consumers and incompatible-library checks passed. An explicit incompatible
`PKG_CONFIG_PATH` entry still took precedence over the checkout install.

After the hosted `setup-ocaml` step reported missing `gpg`, a local `debian:trixie-slim` container
installed the updated CI dependencies. GnuPG verified the published Linux opam 2.6.1 binary against
its signature and the key expected by `setup-ocaml`. `actionlint` passed. The updated hosted
workflow has not run yet.

## Dune-only recheck

On 2026-12-09, the recheck for `BUILD-01`, `BUILD-06`, and `BUILD-09` used the checkout on base
commit `ecf33c8`. No Opam executable or system OCaml compiler was on `PATH`. Dune 3.25.0 validated
the lock and built OCaml 5.5.2 with GCC 14.2.0 on the reference Debian 13 host. It also built the
locked `dune-configurator` 3.25.0.

`dune build @all @install`, `dune runtest`, and the empty-world example passed. Both installed
consumers, the incompatible-library checks, and `@sanitizer` passed with the locked toolchain.  The
prebuilt Dune archive used by CI matched the pinned checksum and validated the lock directory.

A fresh `debian:trixie-slim` container ran the Clang release steps from the workflow. No Opam or
OCaml was installed in the container at the start. Dune built OCaml 5.5.2 with Clang 19.1.7, and the
Box2D build, example, tests, and installed consumers passed. The hosted workflow has not run yet.

## Reproduce the checks

Install the reference library as shown in the [README](../README.md). Run these commands from the
root of this repository. Dune selects the compiler and dependencies from `dune.lock/`.

```sh
dune pkg validate-lockdir
dune build @all
dune runtest
dune build @install
sh scripts/installed-consumers.sh

DOUBLE_PREFIX="$PWD/.box2d/double"
sh scripts/install-box2d.sh "$DOUBLE_PREFIX" double
PKG_CONFIG_PATH="$PWD/.box2d/lib/pkgconfig" \
LD_LIBRARY_PATH="$PWD/.box2d/lib" \
  sh scripts/reject-incompatible.sh "$DOUBLE_PREFIX"

SANITIZE_PREFIX="$PWD/.box2d/sanitize"
sh scripts/install-box2d.sh "$SANITIZE_PREFIX" sanitize
PKG_CONFIG_PATH="$SANITIZE_PREFIX/lib/pkgconfig" \
LD_LIBRARY_PATH="$SANITIZE_PREFIX/lib" \
  dune build --build-dir _build-sanitize --profile sanitize @sanitizer
```

## Limits

- The sanitizer test calls the version stub only. It does not exercise world operations.  GCC warned
  about worker name formatting in upstream `scheduler.c` in Debug mode.
- The runtime check before world creation remains for M1. M0 has no world creation API.
- The original Clang comparison used the GCC-built OCaml switch. The Dune-only recheck used Clang
  for both the compiler and Box2D. Hosted CI still needs to run.
- Static Box2D linking and other platforms are not qualified. Use native install paths without
  spaces.
- No simulation benchmarks apply to M0. Add the performance alias when there is a workload to run.
