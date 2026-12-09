# Build and distribution

## Build requirements

BUILD-01. Use the Dune executable on `PATH` and keep the toolchain and dependencies in `dune.lock/`.
Use Dune to build them without an Opam switch. Pin OCaml 5.5.2 in the reference lock directory.
Target OCaml 5.5 or later within OCaml 5.x and Dune 3.25 or later. Keep native C stubs.

BUILD-02. Use `dune-configurator` and `pkg-config` to find Box2D. Do not hard-code include or
library paths. Accept user search paths through the standard environment variables. If the workspace
has `.box2d/lib/pkgconfig/box2d.pc`, search its directory after `PKG_CONFIG_PATH` and before the
system defaults. Do not add it when `PKG_CONFIG_LIBDIR` or `PKG_CONFIG_SYSROOT_DIR` is set. This
keeps custom search roots and existing package choices in effect.

BUILD-03. Require `pkg-config --modversion box2d` to report `3.2.0`. Reject the double-precision
macro and mismatched version macros. Compile and link a probe against the public headers and
library. Reference `b2CreateWorld` in the probe because Box2D uses a different symbol in double
precision. Do not run the probe during configuration.

BUILD-04. Verify the native runtime version through `b2GetVersion` from the public API before first
world creation. Use `b2IsDoublePrecision` to reject a double-precision library. Reject a version
mismatch. Test runtime substitution separately from configuration failure.

`Box2d.version ()` performs this runtime check without creating a world. It returns the loaded
version or raises `Box2d.Error` with kind `Incompatible_native_library`. World creation checks the
library before it calls `b2DefaultWorldDef` or `b2CreateWorld`. If a required symbol is missing, the
system loader can reject the library before the binding can report an OCaml error.

BUILD-05. Do not download native dependencies during a Dune build. Install Box2D before running
Dune. The README documents a source installation for the reference platform. The installer builds
and installs Box2D under the checkout's `.box2d/` by default, so it does not write to a shared
installation. Keep `.box2d/` out of version control.

BUILD-06. Support native executables and dynamically linked bytecode on the reference platform. Test
a clean installation outside the source tree. Document loader search paths. If configuration selects
`.box2d/`, record the library directory from `pkg-config` as a loader search path for native
executables and the bytecode stubs. This lets checkout commands run without setting
`LD_LIBRARY_PATH`. The environment can still override the loader search path.

BUILD-07. Use a single Dune package and library named `box2d`, with module `Box2d`. Generate
`box2d.opam` as release metadata, not as a build prerequisite. Review the package name before
publication. Do not claim that the package is registered until publication succeeds.

BUILD-08. Pin native source tags and record the resolved commit in CI. Preserve upstream compiler
settings for deterministic floating-point behavior. Record compiler and linker versions.

## CI matrix

Linux jobs use a Debian 13 (`debian:trixie-slim`) container to match the reference host. The GitHub
runner hosts the container. Install the prebuilt Dune 3.25.0 executable and verify its SHA-256
checksum. Validate the lock directory before building. Use the same locked toolchain as local builds
so CI does not need a separate compiler switch.

| Job | Required for 0.1 |
| --- | --- |
| Linux x86-64, OCaml 5.5, GCC | Yes |
| Linux x86-64, OCaml 5.5.2, GCC | Yes |
| Linux x86-64, reference OCaml, Clang | Yes |
| Linux native and bytecode consumer smoke tests | Yes |
| Native assertions and sanitizer tests | Yes |
| Wrong ABI and wrong version rejection | Yes |
| Linux aarch64 and macOS | Optional qualification |
| Windows | Deferred |

BUILD-09. Run `dune build @all`, `dune runtest` and `dune build @install` in CI. Add explicit
aliases for sanitizer and performance jobs. Keep performance jobs separate from ordinary unit tests.

BUILD-10. Test shared library installation. Support static linking only after position-independent
code and transitive library flags pass an independent build test.

BUILD-11. Fail the build with a clear message when headers, libraries or versions are
incompatible. Do not fall back to another Box2D version.

BUILD-12. Add the project license before public release. MIT is the proposed license. Preserve
upstream notices for any copied material.
