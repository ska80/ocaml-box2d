# Architecture

## Layers

```text
Application / optional Lamplane adapter
                |
            Box2d API
                |
     Private OCaml validation layer
                |
       C17 stubs and registries
                |
         Box2D 3.2.0 C API
```

ARCH-01. The public module must hide native representations. Private stubs must not be installable
as a public library.

ARCH-02. Use direct C stubs and Dune `foreign_stubs`. Do not require Ctypes or a runtime binding
generator. A generator can assist development if its output is reviewed and stored in the
repository.

ARCH-03. Separate native calls from OCaml policy. Use small C helpers for validation, registry
operations and buffer transfer. Keep a single definition of each ownership rule.

## Public modules

| Module | Responsibility |
| --- | --- |
| `Box2d` | Errors, version and module namespace |
| `Vec2`, `Transform`, `Geometry` | Values and shape definitions |
| `Filter`, `Material` | Collision and surface definitions |
| `World` | Configuration, simulation and lifetime |
| `Body`, `Shape`, `Joint` | Typed resources and operations |
| `Event`, `Buffer` | Copied events and reusable storage |
| `Transform_buffer` | Current body transforms in reusable columns |
| `Query`, `Debug` | Spatial queries and debug geometry |

ARCH-04. Publish abstract resource types in explicit `.mli` files. Public numeric and configuration
values must not depend on native struct layout.

ARCH-05. Keep native IDs, error helpers, registry access and foreign primitives private. Expose no
unsafe alternative API in the first release.

## Repository layout

```text
src/             OCaml modules, interfaces and C stubs
config/          Dune configurator and native ABI probe
test/            Unit and native integration tests
scripts/         Build and test helpers
examples/        Headless and optional external examples
benchmarks/      Matched C and OCaml benchmark programs
docs/            Specification and reference documents
```

ARCH-06. The core package must not depend on example code. External graphical examples must not add
mandatory native dependencies.

ARCH-07. Use upstream default constructors for native definitions. Set only fields that correspond
to documented OCaml configuration values. Never copy guessed struct layouts into OCaml.

ARCH-08. Expose scalar operations for normal use and bulk operations for hot paths. Both interfaces
must use the same validation and lifetime rules.
