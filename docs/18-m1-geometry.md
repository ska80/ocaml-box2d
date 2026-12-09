# M1: Shape geometry

The binding supports circles, capsules, boxes, convex polygons, and segments. All five use the same
shape registry and cleanup rules. See the [public interface](../src/box2d.mli).

## Validation

| Operation | Rule |
| --- | --- |
| `Geometry.capsule`, `Geometry.segment` | Convert the endpoints to single precision. Require a distance greater than 0.005 m. A capsule also requires a positive radius after conversion. |
| `Geometry.box` | Require positive half extents and enough area for Box2D. The box is centered at the body-local origin. |
| `Geometry.convex_polygon` | Copy the input array. Require 3 through `B2_MAX_POLYGON_VERTICES` vertices. Use counterclockwise boundary order. Reject vertices that do not stay strictly convex in single precision. |
| `Shape.create` | Validate the body and hold the native gate. Reject invalid bounds or mass terms before attaching the shape. For a polygon, use the native hull only if it retains every vertex in the same cyclic order. |

Shape geometry uses body-local coordinates. Box2D supplies the box, hull, bounds, and mass helpers.
The binding checks the polygon mass inputs before calling helpers that assert on degenerate input.
The stubs use `-ffp-contract=off` so the checks use the same floating-point contraction setting as
the native library.

A segment can attach to a static, kinematic, or dynamic body. It has two-sided collision against
solid shapes. It contributes no mass, even with positive density. It does not collide with another
segment.

## Test results

Run date: 2026-12-09. Binding source: uncommitted M1 changes on base commit `2e42edf`.  The host
used Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld 2.44.  The Box2D
Release, Debug, and double-precision builds used tag `v3.2.0`, commit
`178495ba35695aefe9c321e569d2277f06db3b90`. See the [native build record](15-m0-evidence.md).

| Requirements in this slice | Evidence |
| --- | --- |
| `GEOM-01` to `GEOM-05`, geometry part of `TEST-01` | `geometry_smoke` passed in native code and bytecode. It rejected short edges, invalid extents, vertex collapse after conversion, clockwise and concave boundaries, crossing edges, and excessive vertex counts. A native hull that removed a near-collinear vertex was rejected without changing the body. |
| Geometry part of `TEST-10` | A run with seed `0xc021` checked 64 regular polygons with 3 through 8 vertices. It varied the radius, rotation, and local center and compared each native mass with its expected area. |
| Geometry parts of `SIM-09` and `TEST-05` | Tests measured capsule, box, and triangle mass and attached segments to all three body kinds. The [box example](../examples/box_on_segment.ml) came to rest at `y = 0.500 m, vy = 0.000 m/s` after three seconds. |
| `BUILD-04`, `BUILD-06`, and `TEST-11` | The installed consumers and incompatible-library checks passed. `dune build --profile sanitize @sanitizer --force` passed with the Debug library, native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install`, and `dune runtest` passed. Clang 19.1.7
accepted the changed C stubs in a C17 syntax check with warnings treated as errors.

## Remaining work

The [shape property slice](19-m1-shape-properties.md) adds materials, filters, and density changes.
The remaining body controls are still in M1. The geometry slice adds no performance measurements and
does not close the milestone.
