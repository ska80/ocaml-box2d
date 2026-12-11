# Scope and requirements

## Purpose

OCaml Box2D is a native binding for 2D rigid body simulation. A rigid body is an object with fixed
internal shape. The library exposes Box2D behavior through typed OCaml interfaces.

SCOPE-01. The binding must work without SDL, Lamplane, a window or a graphics device.

SCOPE-02. The reference environment must use OCaml 5.5.2, Dune 3.25 or later and Box2D 3.2.0. The
minimum supported OCaml version is 5.5.2.

SCOPE-03. The first release must support the single-precision Box2D ABI on 64-bit Linux
x86-64. Other platforms require separate qualification.

SCOPE-04. Native calls must use the public headers from tag `v3.2.0`. Do not use internal structures
or symbols.

## Release scope

| Feature | Milestone | First release |
| --- | --- | --- |
| World creation, destruction and stepping | M1 | Required |
| Static, kinematic and dynamic bodies | M1 | Required |
| Circle, capsule, box, convex polygon and segment shapes | M1 | Required |
| Materials, collision filters, sensors, sleeping and continuous collision | M1–M2 | Required |
| Movement, sensor and contact events | M2 | Required |
| Reusable event buffers and batch transform reads | M2 | Required |
| Closest and all-hit ray casts, AABB overlaps, shape casts | M3 | Required |
| Distance, revolute, prismatic, weld, wheel and motor joints | M3 | Required |
| Debug geometry and joint threshold events | M3 | Required |
| Determinism, examples and comparative benchmarks | M4 | Required |
| Chain shapes and standalone collision algorithms | Later | Deferred |
| Native snapshots, recording, rollback and character movers | Later | Deferred |

An AABB is a rectangle aligned with the coordinate axes. The release does not implement a separate
collision solver, rendering engine, ECS, game loop or asset manager.

## Exclusions

SCOPE-05. Do not expose arbitrary native pointers, task callbacks, custom allocators or user-defined
pre-solve callbacks in the first release.

SCOPE-06. Do not promise compatibility with Box2D 2.x, 3.0, 3.1 or untested later versions. Do not
expose experimental 3.2 features as stable interfaces.

SCOPE-07. The binding must preserve native semantics unless a documented safety rule restricts an
operation. The project must maintain a coverage matrix against the tagged headers.
