# Math, geometry and filters

## Units and numeric values

MATH-01. Use meters, kilograms, seconds and radians. Positive rotations are counterclockwise in a
coordinate system with x to the right and y up.

MATH-02. Public scalar values use OCaml `float`. Box2D uses single precision in this release. Reject
NaN, infinity and values outside the supported native range before conversion.

MATH-03. Make sure that a positive input remains positive after conversion. Reapply native geometric
constraints after conversion to single precision. Do not silently clamp invalid input.

MATH-04. `Vec2.t` and `Transform.t` must represent immutable values. A transform contains a position
and rotation. Expose constructors, accessors and basic arithmetic with documented finite-value
behavior.

MATH-05. Specify rotation normalization and angle wrapping in the public interface. Compare
rotations through their geometric meaning, not an assumed bit pattern for angles.

## Geometry

GEOM-01. Provide abstract validated geometry values for circles, capsules, boxes, convex polygons
and segments. A convex polygon has no inward corners.

GEOM-02. Use the native public hull and geometry constructors. Reject degenerate input, unsupported
vertex counts, nonpositive radii and invalid dimensions. Use the native limits from the tagged
headers. On attachment, reject geometry or density that can overflow bounds or the native mass
calculation. For solid shapes with positive density, mass, inertia, and their reciprocals must fit
in single precision.

GEOM-03. A box is centered at the body-local origin and uses half extents. A circle uses a local
center and radius. A capsule uses two local endpoints and a radius. Capsule and segment endpoints
must be more than 0.005 m apart after conversion to single precision. A segment has two-sided
collision and no mass. It can attach to any body type but does not collide with another segment.

GEOM-04. `Geometry.convex_polygon` copies vertices in counterclockwise boundary order. Require
strict convexity after conversion to single precision. On attachment, verify that Box2D's hull
retains the same vertices in the same cyclic order. Reject welding or removal instead of using a
different polygon. If a later hull builder accepts unordered points, document it separately.

GEOM-05. Keep world coordinates separate from body-local geometry. The API must not convert pixels,
tile coordinates or camera coordinates.

## Materials and filtering

GEOM-06. Material definitions must expose friction and restitution. Box2D accepts nonnegative
coefficients, with 0 through 1 as the usual range. The binding requires finite single-precision
values. Friction cannot exceed the square root of the largest single-precision float, because Box2D
multiplies two friction coefficients before taking a square root. Restitution keeps the native
nonnegative range. The shape configuration owns density separately from surface material.

GEOM-07. Filters must preserve all 64 category and mask bits. Use `int64` as a bit pattern, not a
signed magnitude. Use `int32` for the native signed group index.

GEOM-08. Keep default filter and material values consistent with native defaults. Expose explicit
overrides. Query filters use a distinct type from simulation filters.

GEOM-09. Reject nonfinite density, negative density, and positive density that rounds to zero in
single precision. Check the shape and body mass before changing density. Sensors do not provide
collision response, but a solid sensor geometry can contribute mass. A segment contributes no mass.
