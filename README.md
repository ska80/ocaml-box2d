# OCaml Box2D

OCaml Box2D provides type-safe, high-performance OCaml bindings for the Box2D 2D physics engine.  It
uses the native C API and gives applications explicit control over simulation and resources.

The library is independent of SDL and Lamplane. It supports games, tools and headless simulations.

## Status

Specification draft 0.1. Implementation is not yet available. The commands and API example below
define the planned installation and usage contracts. No opam release is available from this project
yet.

## Planned features

- Rigid bodies, collision shapes, materials and filters.
- Fixed time steps, native worker threads and explicit resource ownership.
- Contact, sensor and movement events with reusable buffers.
- Spatial queries, joints and debug geometry.
- Deterministic simulation tests and native C performance comparisons.

## Requirements

| Dependency | Supported baseline |
| --- | --- |
| OCaml | 5.5 or later within the 5.x series |
| Reference compiler | OCaml 5.5.2 |
| Dune | 3.25 or later |
| Box2D | Exactly 3.2.0, single precision |
| Native compiler | C17 |
| CMake | 3.22 or later, for the Box2D build |
| Platform | Linux x86-64 first |

The opam package and Dune library name are `box2d`. The OCaml module name is `Box2d`. These names
are planned and require an opam name availability review before publication.

## Install from source

These instructions target Linux with opam and a C compiler. Install Git, CMake, a C++ compiler and
`pkg-config` on the host first. Box2D uses CMake to configure its native build.

On Debian, install the host tools:

```sh
sudo apt-get update
sudo apt-get install build-essential cmake git pkg-config opam
```

Select an OCaml switch that meets the requirements. From that switch, install the build tools:

```sh
opam install 'dune>=3.25' dune-configurator conf-pkg-config
```

### Install Box2D

Use a separate source directory for Box2D. Build the exact release with single precision and shared
libraries. The commands use a private installation prefix in your home directory.

```sh
git clone --branch v3.2.0 --depth 1 https://github.com/erincatto/box2d.git box2d-native
cmake -S box2d-native -B box2d-native/build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$HOME/.local/box2d-3.2.0" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DBUILD_SHARED_LIBS=ON \
  -DBOX2D_DOUBLE_PRECISION=OFF \
  -DBOX2D_SAMPLES=OFF \
  -DBOX2D_UNIT_TESTS=OFF \
  -DBOX2D_BENCHMARKS=OFF \
  -DBOX2D_DOCS=OFF
cmake --build box2d-native/build --parallel
cmake --install box2d-native/build
```

Set the search paths in the shell that builds and operates the bindings:

```sh
export BOX2D_PREFIX="$HOME/.local/box2d-3.2.0"
export PKG_CONFIG_PATH="$BOX2D_PREFIX/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export LD_LIBRARY_PATH="$BOX2D_PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
pkg-config --modversion box2d
pkg-config --cflags --libs box2d
```

Make sure that the version command reports `3.2.0`. The compiler flags must not define
`BOX2D_DOUBLE_PRECISION`.

### Build the OCaml library

After implementation milestone M0, open the root of the `ocaml-box2d` repository. Use the same shell
and opam switch as above.

```sh
dune build @install
dune runtest
dune install --prefix "$(opam var prefix)" box2d
```

Keep the Box2D shared library available to the system loader when you operate an application. The
`LD_LIBRARY_PATH` assignment above applies to the current shell only.

## Get started

After implementation, add `box2d` to your Dune executable:

```lisp
(executable
 (name main)
 (libraries box2d))
```

The planned API uses meters, kilograms, seconds and radians. The following example creates a falling
circle and advances the world for one second. It does not create a floor.

```ocaml
let () =
  let open Box2d in
  World.with_world (World.config ~gravity:(Vec2.v 0. (-9.81)) ())
    (fun world ->
      let body =
        Body.create world
          (Body.config ~kind:Body.Dynamic ~position:(Vec2.v 0. 10.) ())
      in
      let _shape =
        Shape.create body
          (Shape.config ~density:1. ())
          (Geometry.circle ~center:(Vec2.v 0. 0.) ~radius:0.5)
      in
      for _ = 1 to 60 do
        World.step world ~dt:(1. /. 60.) ~substeps:4
      done;
      let p = Body.position body in
      Printf.printf "y = %.3f m\n" (Vec2.y p))
```

## Resource rules

A world owns its bodies, shapes and joints. Close the world explicitly or use
`World.with_world`. Closing a world invalidates all its child handles.

Use each world only from the OCaml domain that created it. The first release permits one active
binding call across the process. Box2D can use its own native workers during a step.

The garbage collector does not close worlds. Native event arrays never escape into OCaml. Copy
events before the next step if you need them.

## Specifications

Start with [the specification index](docs/README.md). Read [the roadmap](docs/12-roadmap.md) for
implementation order and release gates. See [AGENTS.md](AGENTS.md) for implementation instructions.

## Related projects

- [Box2D](https://github.com/erincatto/box2d)
- [OCaml SDL3](https://github.com/ska80/ocaml-sdl3)
- [Lamplane](https://github.com/ska80/lamplane)

## License

The proposed license is MIT, subject to the project owner adding the license file. Box2D has its own
MIT license.
