#include "shape_geometry.h"

#include <float.h>
#include <math.h>

/* Tags of Geometry.t in box2d.ml. Each constructor has one payload. */
enum geometry_tag {
    GEOMETRY_CIRCLE,
    GEOMETRY_CAPSULE,
    GEOMETRY_BOX,
    GEOMETRY_POLYGON,
    GEOMETRY_SEGMENT
};

CAMLprim value ocaml_box2d_max_polygon_vertices(value unit) {
    (void)unit;
    return Val_int(B2_MAX_POLYGON_VERTICES);
}

static b2Vec2 read_point(value point) {
    return (b2Vec2){(float)Double_val(Field(point, 0)), (float)Double_val(Field(point, 1))};
}

static bool valid_point(b2Vec2 p) {
    return isfinite(b2LengthSquared(p));
}

static bool valid_radius(float radius) {
    float squared = radius * radius;
    return radius > 0.0f && squared > 0.0f && isfinite(squared);
}

static bool valid_edge(b2Vec2 a, b2Vec2 b) {
    if (!valid_point(a) || !valid_point(b)) return false;
    /* Same threshold as the pinned capsule and segment constructors. */
    float slop    = 0.005f * b2GetLengthUnitsPerMeter();
    float squared = b2DistanceSquared(a, b);
    return isfinite(squared) && squared > slop * slop;
}

static bool polygon_diameter(const b2Vec2* points, int count, float* diameter_squared) {
    float largest = 0.0f;
    for (int i = 0; i < count; ++i) {
        if (!valid_point(points[i])) return false;
        for (int j = 0; j < i; ++j) {
            float squared = b2DistanceSquared(points[i], points[j]);
            if (!isfinite(squared) || squared > FLT_MAX / 4.0f) return false;
            largest = fmaxf(largest, squared);
        }
    }
    *diameter_squared = largest;
    return true;
}

static bool polygon_mass_inputs_fit(const b2Vec2* points, int count, float diameter_squared,
                                    float density) {
    /* Both native polygon helpers require positive fan area. Bound the
       centroid and moment terms before calling a helper that can assert. */
    float area = 0.0f;
    for (int i = 1; i < count - 1; ++i) {
        b2Vec2 a        = b2Sub(points[i], points[0]);
        b2Vec2 b        = b2Sub(points[i + 1], points[0]);
        float  triangle = 0.5f * b2Cross(a, b);
        if (!(triangle > 0.0f) || !isfinite(triangle)) return false;
        area += triangle;
    }
    if (!(area > FLT_EPSILON) || !isfinite(area)) return false;

    double mass          = (double)area * density;
    double inverse_limit = 1.0 / (double)FLT_MAX;
    if (density > 0.0f && (mass < inverse_limit || mass * diameter_squared < inverse_limit))
        return false;
    double weighted_area = (double)area * fmax(1.0, density);
    double limit         = (double)FLT_MAX / 4.0;
    return weighted_area <= limit && (double)area * sqrt(diameter_squared) <= limit &&
           weighted_area * diameter_squared <= limit;
}

static bool same_boundary(const b2Hull* hull, const b2Vec2* points, int count) {
    if (hull->count != count) return false;
    int start = 0;
    while (start < count &&
           (points[start].x != hull->points[0].x || points[start].y != hull->points[0].y))
        ++start;
    if (start == count) return false;
    for (int i = 1; i < count; ++i) {
        b2Vec2 p = points[(start + i) % count];
        if (p.x != hull->points[i].x || p.y != hull->points[i].y) return false;
    }
    return true;
}

static bool make_polygon(value points_value, float density, b2Polygon* polygon) {
    mlsize_t length = Wosize_val(points_value);
    if (length < 3 || length > B2_MAX_POLYGON_VERTICES) return false;
    int    count = (int)length;
    b2Vec2 points[B2_MAX_POLYGON_VERTICES];
    for (int i = 0; i < count; ++i)
        points[i] = read_point(Field(points_value, i));
    float diameter_squared;
    if (!polygon_diameter(points, count, &diameter_squared)) return false;
    b2Hull hull = b2ComputeHull(points, count);
    if (!same_boundary(&hull, points, count) || !b2ValidateHull(&hull) ||
        !polygon_mass_inputs_fit(hull.points, count, diameter_squared, density))
        return false;
    *polygon = b2MakePolygon(&hull, 0.0f);
    return true;
}

static bool make_box(value payload, float density, b2Polygon* polygon) {
    float width  = (float)Double_val(Field(payload, 0));
    float height = (float)Double_val(Field(payload, 1));
    if (!(width > 0.0f) || !(height > 0.0f) || !isfinite(width) || !isfinite(height)) return false;
    *polygon = b2MakeBox(width, height);
    float diameter_squared;
    return polygon_diameter(polygon->vertices, polygon->count, &diameter_squared) &&
           polygon_mass_inputs_fit(polygon->vertices, polygon->count, diameter_squared, density);
}

static bool valid_mass(b2MassData mass, float density) {
    if (!valid_point(mass.center) || !isfinite(mass.mass) || !isfinite(mass.rotationalInertia))
        return false;
    if (density == 0.0f) return true;
    return mass.mass > 0.0f && mass.rotationalInertia > 0.0f && 1.0 / mass.mass <= FLT_MAX &&
           1.0 / mass.rotationalInertia <= FLT_MAX;
}

/* Polygon callers must pass the mass-input checks before entering Box2D. */
static bool geometry_mass(const box2d_geometry* geometry, float density, b2MassData* mass) {
    switch (geometry->type) {
    case b2_circleShape:
        *mass = b2ComputeCircleMass(&geometry->data.circle, density);
        break;
    case b2_capsuleShape:
        *mass = b2ComputeCapsuleMass(&geometry->data.capsule, density);
        break;
    case b2_polygonShape:
        *mass = b2ComputePolygonMass(&geometry->data.polygon, density);
        break;
    case b2_segmentShape:
        *mass = (b2MassData){0};
        return true;
    default:
        return false;
    }
    return valid_mass(*mass, density);
}

bool box2d_prepare_geometry(value source, b2WorldTransform transform, float density,
                            box2d_geometry* geometry, b2MassData* mass) {
    value  payload = Field(source, 0);
    b2AABB bounds;
    switch (Tag_val(source)) {
    case GEOMETRY_CIRCLE: {
        b2Circle circle = {read_point(Field(payload, 0)), (float)Double_val(Field(payload, 1))};
        if (!valid_point(circle.center) || !valid_radius(circle.radius)) return false;
        geometry->type        = b2_circleShape;
        geometry->data.circle = circle;
        bounds                = b2ComputeCircleBounds(&circle, transform);
        break;
    }
    case GEOMETRY_CAPSULE: {
        b2Capsule capsule = {read_point(Field(payload, 0)), read_point(Field(payload, 1)),
                             (float)Double_val(Field(payload, 2))};
        if (!valid_edge(capsule.center1, capsule.center2) || !valid_radius(capsule.radius))
            return false;
        geometry->type         = b2_capsuleShape;
        geometry->data.capsule = capsule;
        bounds                 = b2ComputeCapsuleBounds(&capsule, transform);
        break;
    }
    case GEOMETRY_BOX:
    case GEOMETRY_POLYGON: {
        geometry->type     = b2_polygonShape;
        b2Polygon* polygon = &geometry->data.polygon;
        bool       valid   = Tag_val(source) == GEOMETRY_BOX ? make_box(payload, density, polygon)
                                                             : make_polygon(payload, density, polygon);
        if (!valid) return false;
        bounds = b2ComputePolygonBounds(polygon, transform);
        break;
    }
    case GEOMETRY_SEGMENT: {
        b2Segment segment = {read_point(Field(payload, 0)), read_point(Field(payload, 1))};
        if (!valid_edge(segment.point1, segment.point2)) return false;
        geometry->type         = b2_segmentShape;
        geometry->data.segment = segment;
        bounds                 = b2ComputeSegmentBounds(&segment, transform);
        break;
    }
    default:
        return false;
    }
    return b2IsValidAABB(bounds) && geometry_mass(geometry, density, mass);
}

enum call_result box2d_measure_shape(b2ShapeId shape, float density, b2MassData* mass) {
    box2d_geometry geometry = {.type = b2Shape_GetType(shape)};
    switch (geometry.type) {
    case b2_circleShape:
        geometry.data.circle = b2Shape_GetCircle(shape);
        break;
    case b2_capsuleShape:
        geometry.data.capsule = b2Shape_GetCapsule(shape);
        break;
    case b2_polygonShape: {
        b2Polygon* polygon = &geometry.data.polygon;
        *polygon           = b2Shape_GetPolygon(shape);
        if (polygon->count < 3 || polygon->count > B2_MAX_POLYGON_VERTICES) return WORLD_INVALID_ID;
        float diameter_squared;
        if (!polygon_diameter(polygon->vertices, polygon->count, &diameter_squared) ||
            !polygon_mass_inputs_fit(polygon->vertices, polygon->count, diameter_squared, density))
            return INVALID_DENSITY_MASS;
        break;
    }
    case b2_segmentShape:
        /* Segments have no mass at any density. */
        break;
    default:
        return WORLD_INVALID_ID;
    }
    return geometry_mass(&geometry, density, mass) ? WORLD_OK : INVALID_DENSITY_MASS;
}

b2ShapeId box2d_attach_geometry(b2BodyId body, const b2ShapeDef* def,
                                const box2d_geometry* geometry) {
    switch (geometry->type) {
    case b2_circleShape:
        return b2CreateCircleShape(body, def, &geometry->data.circle);
    case b2_capsuleShape:
        return b2CreateCapsuleShape(body, def, &geometry->data.capsule);
    case b2_polygonShape:
        return b2CreatePolygonShape(body, def, &geometry->data.polygon);
    case b2_segmentShape:
        return b2CreateSegmentShape(body, def, &geometry->data.segment);
    default:
        return b2_nullShapeId;
    }
}
