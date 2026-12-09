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

QUERY-02. The tagged closest ray cast ignores fraction-zero hits, including initial overlap.  The
all-hit cast copies Box2D's reports, which can include a fraction and normal of zero for initial
overlap. AABB overlap produces broad-phase candidates, not exact intersections.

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

The query filter has 64-bit category and mask fields. Omitted fields keep the native query
defaults. It is distinct from a shape filter and has no group index. Overlap bounds are in world
coordinates. Reject reversed bounds and an extent that overflows single precision.

Cast points and normals are in world coordinates. The hit fraction is in [0, 1]. A shape cast
rotates its geometry about the origin by the supplied angle before casting. It does not rotate
during the cast. Shape proxies use validated `Geometry.t` definitions without creating a body or
shape. Reject a nonzero translation component that rounds to zero. Reject cast inputs whose length,
start, end, or swept bounds cannot be calculated safely in single precision. Exact zero translation
is allowed and uses native behavior.

Query results describe current world state, not a simulation snapshot. A successful bulk query
records the source world token and its current step sequence. A world that has not stepped has no
sequence in the result. The caller owns the results and can use them after world destruction.  Do
not access the output buffer during a query. The binding reuses private collector storage but reruns
the query on a capacity retry.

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

`Debug.capture` copies geometry into an immutable snapshot. The caller sets a capacity in
primitives. A polygon counts as one primitive. If the capacity is too small, the result gives the
total required count and no snapshot. Retry against the same unmodified world. The binding stores at
most the requested number of rows in its native collector before copying to OCaml.  Allocation
failure or an invalid draw payload returns no snapshot and leaves the world usable.

The snapshot preserves the order of the native geometry callbacks. This order can change as the
world changes. It records the source world token and step sequence at capture time. The snapshot
contains no live handles and can be read after world destruction or from another domain.

Points and vertices use world coordinates. Circle and polygon rows preserve the native distinction
between filled and outline primitives. Solid capsules, bounding boxes, and transforms have their own
rows. Transforms preserve cosine and sine. Colors are integers in `0xRRGGBB` format with no alpha
component. Point size is the native marker size, not a physical radius.

The binding does not collect strings. Shapes are enabled by default. The caller can also request
joints, shape bounds, contact markers, and center-of-mass geometry. Other native overlay flags
remain at their defaults. The binding uses the native default drawing bounds and has no camera or
rendering dependency.
