# Spatial queries and debug geometry

A spatial query searches a world for shapes in a region or along a path. A ray cast searches along a
line segment.

## Query operations

| Operation | Output |
| --- | --- |
| Closest ray cast | Optional shape token, point, normal and fraction |
| All-hit ray cast | Reusable collection of the same hit fields |
| AABB overlap | Candidate shape tokens |
| Shape cast | Shape tokens, points, normals and fractions |

QUERY-01. Use the tagged public API. Accept origin and translation for casts, not two ambiguous
points. Use the native query filter.

QUERY-02. Document that a ray cast can ignore initial overlap. Document that AABB overlap produces
broad-phase candidates, not exact geometric intersections.

QUERY-03. Use C collectors for native callback-based queries. Keep callbacks free of OCaml access
and world mutations. Convert native IDs to live binding tokens before returning results.

QUERY-04. Collect all hits before ordering the result. For all-hit casts, sort by fraction and then
by binding token. For overlap queries, sort by binding token. Document the closest-hit tie behavior
as native-defined.

QUERY-05. Return explicit capacity requirements for reusable output. If the destination is too
small, leave it unchanged. Retry the query with a larger buffer against the same unmodified world.

QUERY-06. Do not silently truncate results. Report allocation or collector failures after the native
query returns. A read-only query failure does not fail the world unless it detects an invariant
failure.

QUERY-07. Validate shapes, bounds, translations and filters before a query. Reject stale
worlds. Query callbacks must not permit application code to run inside native traversal.

## Debug geometry

DEBUG-01. Expose copied debug drawing primitives without a rendering dependency. Use `b2World_Draw`
and native C collectors where the tagged API permits them.

DEBUG-02. Support lines, circles, polygons, points and transforms as defined by the native drawing
interface. Document any unsupported callback or text feature. Do not expose native drawing pointers.

DEBUG-03. Preserve the source geometry in physics coordinates. Preserve color values with a
documented representation. Do not apply screen transforms or camera clipping in the binding.

DEBUG-04. Use caller-owned reusable buffers or a copied immutable result. Report capacity exhaustion
without presenting a partial result as complete.

DEBUG-05. Keep diagnostic rendering optional. The normal simulation path must not collect debug
geometry unless the caller requests it.
