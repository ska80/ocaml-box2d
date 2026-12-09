# M1: Shape properties

Shapes support material, filter, and density overrides at creation. The same properties can be read
or changed on a live shape. See the [public interface](../src/box2d.mli).

## Validation

| Operation | Rule |
| --- | --- |
| `Material.v` | Require finite, nonnegative coefficients that fit in single precision. Reject positive values that round to zero. Limit friction so Box2D can multiply any two accepted coefficients without overflow. |
| `Filter.v` | Keep all 64 bits of each category and mask. Use the full signed `int32` range for group indices. Equal nonzero groups take priority over mask bits. |
| `Shape.config`, `Shape.create` | Keep native defaults for omitted properties. Apply overrides before attachment. Reject invalid geometry or combined mass before creating a shape. |
| `Shape.set_material` | Update friction and restitution and preserve the other native surface fields. Do not remove contacts. Box2D uses the new coefficients when it updates contacts. |
| `Shape.set_filter` | A changed filter removes existing contacts. Box2D creates contacts and updates sensor overlaps on the next step. The shape keeps its binding identity. |
| `Shape.set_density` | Require finite, nonnegative density and reject positive density that rounds to zero. Check the candidate shape and combined body mass before mutation. Replace the old mass contribution rather than adding the new one to it. Update body mass immediately. |

All shape operations still require a live handle on its owner domain and the native gate. The
binding copies all values. A rejected change leaves the native property and the registry unchanged.

## Test results

Run date: 2026-12-09. Binding source: uncommitted M1 changes on base commit `c978cbf`.  The
reference host used Debian 13 x86-64, locked OCaml 5.5.2, Dune 3.25.0, GCC 14.2.0, and GNU ld
2.44. The Box2D builds used tag `v3.2.0`, commit `178495ba35695aefe9c321e569d2277f06db3b90`.  See
the [native build record](15-m0-evidence.md) for build options.

| Requirements in this slice | Evidence |
| --- | --- |
| `GEOM-06` to `GEOM-08`, shape property part of `TEST-01` | Native and bytecode tests matched the binding defaults against Box2D. The tests round-tripped the top category and mask bits, mixed bit patterns, and both extrema of the signed group index. They rejected invalid coefficients and accepted coefficients above 1 within the documented range. |
| Filter and material parts of `SIM-11` and `TEST-05` | Matching high-bit filters supported a resting body. Changing the filter made it fall through the floor. Positive groups overrode empty masks, and negative groups overrode matching masks. Changing friction slowed a body on an existing contact. Changing restitution produced a bounce. |
| `GEOM-09` and density parts of `SIM-09` and `SIM-11` | Tests changed density on all five shape types, including sensors. They measured immediate body mass changes and zero segment mass. The tests rejected individual and aggregate overflow and checked that a rejected change left the previous density and body mass intact. |
| `LIFE-08`, `RT-01` to `RT-03`, shape property part of `TEST-04` | Wrong-domain, stale-handle, and busy-gate tests rejected the new operations. Live handles retained the same token and lookup result after edits. |
| `BUILD-04`, `BUILD-06`, `TEST-11` | Installed native and bytecode consumers and incompatible-library checks passed. The Debug build passed `dune build --profile sanitize @sanitizer --force` with native assertions, ASan, UBSan, and leak detection. |

`dune pkg validate-lockdir`, `dune build @all @install`, and `dune runtest --force` passed. Clang
19.1.7 accepted the changed C stubs in a C17 syntax check with warnings treated as errors.

## Remaining work

The remaining body controls and continuous collision qualification are still in M1. Event capture
and query filters remain later work. No performance benchmark ran for this slice.
