# OCaml Box2D

OCaml Box2D provides type-safe, high-performance OCaml bindings for the Box2D 2D physics engine.  It
uses the native C API and gives applications explicit control over simulation and resources.

The library is independent of SDL and Lamplane. It supports games, tools and headless simulations.

## Status

You can create worlds and bodies with circles, capsules, boxes, convex polygons, and segments.  Set
each shape's material, density, and collision filter at creation or later. The [M1 simulation
checks](docs/20-m1-body-controls.md) pass on the reference host. Copy the [movement
events](docs/21-m2-movement.md), [sensor events](docs/22-m2-sensor-events.md), and [contact
events](docs/23-m2-contact-events.md) into reusable buffers. Read [current body transforms in
bulk](docs/24-m2-transform-reads.md). Connect bodies with [distance
joints](docs/25-m3-distance-joints.md), [hinges and sliders](docs/26-m3-axis-joints.md), or [weld,
wheel, and motor joints](docs/27-m3-weld-wheel-motor.md). Copy [joint threshold
reports](docs/28-m3-joint-threshold-events.md) after a step. Search live shapes with [ray casts,
shape casts, or AABB queries](docs/29-m3-spatial-queries.md). Capture [debug
geometry](docs/30-m3-debug-geometry.md) without a renderer. The [replay
fixture](docs/31-m4-deterministic-replay.md) matches the native C results on the reference host.
There is no opam release yet. Matched performance tests and release qualification remain in M4.

## Requirements

| Dependency | Supported baseline |
| --- | --- |
| OCaml | 5.5.2 or later within the 5.x series |
| Reference compiler | OCaml 5.5.2 |
| Dune | 3.25 or later |
| Box2D | Exactly 3.2.0, single precision |
| Native compiler | C17 |
| CMake | 3.22 or later, for the Box2D build |
| Platform | Linux x86-64 first |

The Dune package and library name are `box2d`. The OCaml module name is `Box2d`.  Dune generates
`box2d.opam` as release metadata.

## Install from source

Make sure that Dune 3.25 or later is on `PATH`. [The lock directory](dune.lock/) pins OCaml 5.5.2
and the project dependencies. Dune downloads and builds them on the first build. You do not need an
Opam switch or a system OCaml compiler. If you change dependencies, run `dune pkg lock`.

On Debian, install the host tools:

```sh
sudo apt-get update
sudo apt-get install build-essential cmake git ninja-build pkg-config curl bzip2 xz-utils patch
```

### Install Box2D

From the root of this repository, run the script below. It builds Box2D `v3.2.0` in `.box2d/` and
installs the single-precision shared library there. The script removes its temporary build files.
Use a checkout path without spaces. Dune does not download Box2D.

```sh
sh scripts/install-box2d.sh
```

Dune finds this installation automatically. If you use a different Box2D installation, set the
search paths below. Replace `/path/to/box2d` with its installation prefix.

```sh
BOX2D_PREFIX=/path/to/box2d
export PKG_CONFIG_PATH="$BOX2D_PREFIX/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export LD_LIBRARY_PATH="$BOX2D_PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
pkg-config --modversion box2d
pkg-config --cflags --libs box2d
```

Make sure that the version command reports `3.2.0`. The compiler flags must not define
`BOX2D_DOUBLE_PRECISION`.

### Build and install the OCaml library

From the root of this repository, validate the lock directory and build the library:

```sh
dune pkg validate-lockdir
dune build @all
dune runtest
dune build @install
```

To install the binding outside the checkout, set `PREFIX` to an absolute installation path. Use
`dune exec` to select the locked compiler. `--pkg=disabled` applies only to the install copy.

```sh
dune exec -- dune install --pkg=disabled --prefix "$PREFIX" box2d
```

If Dune builds against `.box2d/`, the build records the path to that Box2D library. If you move the
checkout, rebuild the binding. If you use Box2D from another prefix, keep its library directory on
`LD_LIBRARY_PATH` unless the system loader already finds it.

If you build a program against the installed package, use the same OCaml compiler. Set `OCAMLPATH`
to `$PREFIX/lib`. To run bytecode with the locked interpreter, run `dune exec -- ocamlrun -I
"$PREFIX/lib/stublibs" /path/to/main.bc` from the binding checkout.

## Get started

Add `box2d` to your Dune executable:

```lisp
(executable
 (name main)
 (libraries box2d))
```

Use `Box2d.version` to read the version of the loaded library:

```ocaml
let () =
  let v = Box2d.version () in
  Printf.printf "Box2D %d.%d.%d\n" v.major v.minor v.revision
```

Run `dune exec ./main.exe`. The program prints `Box2D 3.2.0`. If the loaded library reports another
version or double precision, `Box2d.version ()` raises `Box2d.Error`.

Run the [falling-body example](examples/falling_body.ml) from the binding repository. It drops a
circle from 10 meters and reports its position and velocity after one second.

```sh
dune exec examples/falling_body.exe
```

The [box example](examples/box_on_segment.ml) drops a box onto a segment floor.

```sh
dune exec examples/box_on_segment.exe
```

## Resource rules

A world owns its bodies and joints. Each body owns its shapes. Destroying a body also closes its
attached joints. Close a world explicitly or use `World.with_world`. Closing a world invalidates all
its body, shape, and joint handles.

Use each world only from the OCaml domain that created it. The first release permits one active
binding call across the process. Box2D can use its own native workers during a step.

The garbage collector does not close worlds. Copied event buffers still belong to the caller after
the world closes.

## Specifications

Start with [the specification index](docs/README.md). Read [the roadmap](docs/12-roadmap.md) for
implementation order and release gates. See [AGENTS.md](AGENTS.md) for implementation instructions.

## Related projects

- [Box2D](https://github.com/erincatto/box2d)
- [OCaml SDL3](https://github.com/ska80/ocaml-sdl3)
- [Lamplane](https://github.com/ska80/lamplane)

## License

OCaml Box2D uses the [MIT License](LICENSE). Box2D has its own MIT license.
