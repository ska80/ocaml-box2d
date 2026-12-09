#include "resource_control.h"
#include "shape_geometry.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* Field order of Query.cast and constructor tags of Query.request. */
enum cast_field { ORIGIN, TRANSLATION, FILTER };
enum request_tag { RAY, AABB, SHAPE };
/* Field order of Query.Hits.buffer and Query.Overlaps.buffer. */
enum buffer_field {
    CAPACITY,
    SHAPES,
    POINT_X,
    POINT_Y,
    NORMAL_X,
    NORMAL_Y,
    FRACTION,
    HIT_METADATA,
    HIT_FIELDS
};
enum { OVERLAP_METADATA = POINT_X, OVERLAP_FIELDS = OVERLAP_METADATA + 1 };
enum hit_column { HIT_X, HIT_Y, HIT_NORMAL_X, HIT_NORMAL_Y, HIT_FRACTION, HIT_COLUMNS };
_Static_assert(HIT_COLUMNS == HIT_METADATA - POINT_X, "each hit column needs a buffer field");
#define HIT_ROW_BYTES (sizeof(int64_t) + HIT_COLUMNS * sizeof(float))

typedef struct {
    b2Vec2        origin;
    b2Vec2        translation;
    b2QueryFilter filter;
} cast_input;

typedef struct {
    int64_t token;
    b2Pos   point;
    b2Vec2  normal;
    float   fraction;
} cast_hit;

typedef struct {
    const world_control* world;
    box2d_query_storage* storage;
    size_t               count;
    enum call_result     status;
} query_collector;

static b2Vec2 read_vec(value pair) {
    return (b2Vec2){(float)Double_val(Field(pair, 0)), (float)Double_val(Field(pair, 1))};
}

static b2QueryFilter read_filter(value config) {
    b2QueryFilter filter   = b2DefaultQueryFilter();
    value         category = Field(config, 0), mask = Field(config, 1);
    if (Is_block(category)) filter.categoryBits = (uint64_t)Int64_val(Field(category, 0));
    if (Is_block(mask)) filter.maskBits = (uint64_t)Int64_val(Field(mask, 0));
    return filter;
}

static bool finite_length(b2Vec2 v) {
    return isfinite(b2LengthSquared(v));
}

static bool read_cast(value config, cast_input* input) {
    b2Vec2 origin         = read_vec(Field(config, ORIGIN));
    b2Vec2 translation    = read_vec(Field(config, TRANSLATION));
    float  length_squared = b2LengthSquared(translation);
    if (!isfinite(length_squared) ||
        (length_squared == 0.0f && (translation.x != 0.0f || translation.y != 0.0f)) ||
        !finite_length(origin) || !finite_length(b2Add(origin, translation)))
        return false;
    *input = (cast_input){origin, translation, read_filter(Field(config, FILTER))};
    return true;
}

static b2Pos world_position(b2Vec2 point) {
    return (b2Pos){point.x, point.y};
}

static bool valid_bounds(b2AABB bounds) {
    return b2IsValidAABB(bounds) && b2IsValidVec2(b2Sub(bounds.upperBound, bounds.lowerBound));
}

static bool prepare_proxy(value source, float angle, b2ShapeProxy* proxy) {
    b2Rot          rotation = b2MakeRot(angle);
    box2d_geometry geometry;
    b2MassData     unused;
    if (!box2d_prepare_geometry(source, (b2WorldTransform){b2Pos_zero, rotation}, 0.0f, &geometry,
                                &unused))
        return false;
    switch (geometry.type) {
    case b2_circleShape:
        *proxy = b2MakeOffsetProxy(&geometry.data.circle.center, 1, geometry.data.circle.radius,
                                   b2Vec2_zero, rotation);
        return true;
    case b2_capsuleShape: {
        b2Capsule capsule  = geometry.data.capsule;
        b2Vec2    points[] = {capsule.center1, capsule.center2};
        *proxy             = b2MakeOffsetProxy(points, 2, capsule.radius, b2Vec2_zero, rotation);
        return true;
    }
    case b2_polygonShape: {
        const b2Polygon* polygon = &geometry.data.polygon;
        *proxy = b2MakeOffsetProxy(polygon->vertices, polygon->count, polygon->radius, b2Vec2_zero,
                                   rotation);
        return true;
    }
    case b2_segmentShape: {
        b2Segment segment  = geometry.data.segment;
        b2Vec2    points[] = {segment.point1, segment.point2};
        *proxy             = b2MakeOffsetProxy(points, 2, 0.0f, b2Vec2_zero, rotation);
        return true;
    }
    default:
        return false;
    }
}

static bool valid_sweep(const b2ShapeProxy* proxy, cast_input input) {
    /* b2MakeAABB's inline assertion references a symbol not exported by the
       shared library. Check just the bounds of the already validated proxy. */
    b2Vec2 low = proxy->points[0], high = low;
    for (int i = 1; i < proxy->count; ++i) {
        low  = b2Min(low, proxy->points[i]);
        high = b2Max(high, proxy->points[i]);
    }
    b2Vec2 radius      = {proxy->radius, proxy->radius};
    b2Vec2 lower       = b2Add(b2Sub(low, radius), input.origin);
    b2Vec2 upper       = b2Add(b2Add(high, radius), input.origin);
    b2Vec2 sweep_lower = b2Min(lower, b2Add(lower, input.translation));
    b2Vec2 sweep_upper = b2Max(upper, b2Add(upper, input.translation));
    return finite_length(sweep_lower) && finite_length(sweep_upper) &&
           valid_bounds((b2AABB){sweep_lower, sweep_upper});
}

static bool init_hit(const world_control* world, b2ShapeId shape, b2Pos point, b2Vec2 normal,
                     float fraction, cast_hit* hit) {
    int64_t token;
    if (!box2d_event_shape_token(world, shape, false, &token) || !b2IsValidPos(point) ||
        !b2IsValidVec2(normal) || !isfinite(fraction) || fraction < 0.0f || fraction > 1.0f)
        return false;
    *hit = (cast_hit){token, point, normal, fraction};
    return true;
}

static bool reserve_row(query_collector* collector, size_t bytes, size_t output_bytes) {
    if (collector->count >= (size_t)Max_long / output_bytes ||
        !box2d_reserve_storage(&collector->storage->storage, &collector->storage->capacity,
                               collector->count + 1, bytes)) {
        collector->status = QUERY_ALLOCATION_FAILED;
        return false;
    }
    return true;
}

/* Box2D calls these synchronously under the native gate. Store no OCaml values. */
static float collect_hit(b2ShapeId shape, b2Pos point, b2Vec2 normal, float fraction, void* data) {
    query_collector* collector = data;
    if (collector->status != WORLD_OK) return 0.0f;
    cast_hit hit;
    if (!init_hit(collector->world, shape, point, normal, fraction, &hit)) {
        collector->status = INVALID_QUERY_RESULT;
        return 0.0f;
    }
    if (!reserve_row(collector, sizeof(hit), HIT_ROW_BYTES)) return 0.0f;
    cast_hit* rows           = collector->storage->storage;
    rows[collector->count++] = hit;
    return 1.0f; /* Keep the full cast, including hits at fraction zero. */
}

static bool collect_overlap(b2ShapeId shape, void* data) {
    query_collector* collector = data;
    if (collector->status != WORLD_OK) return false;
    int64_t token;
    if (!box2d_event_shape_token(collector->world, shape, false, &token)) {
        collector->status = INVALID_QUERY_RESULT;
        return false;
    }
    if (!reserve_row(collector, sizeof(token), sizeof(token))) return false;
    int64_t* tokens            = collector->storage->storage;
    tokens[collector->count++] = token;
    return true;
}

static enum call_result execute(world_control* world, value request, query_collector* collector) {
    switch (Tag_val(request)) {
    case RAY: {
        cast_input input;
        if (!read_cast(Field(request, 0), &input)) return INVALID_QUERY_CAST;
        b2World_CastRay(world->id, world_position(input.origin), input.translation, input.filter,
                        collect_hit, collector);
        break;
    }
    case AABB: {
        b2AABB bounds = {read_vec(Field(request, 0)), read_vec(Field(request, 1))};
        if (!valid_bounds(bounds)) return INVALID_QUERY_BOUNDS;
        b2World_OverlapAABB(world->id, b2Pos_zero, bounds, read_filter(Field(request, 2)),
                            collect_overlap, collector);
        break;
    }
    case SHAPE: {
        cast_input   input;
        b2ShapeProxy proxy;
        if (!read_cast(Field(request, 0), &input)) return INVALID_QUERY_CAST;
        if (!prepare_proxy(Field(request, 1), (float)Double_val(Field(request, 2)), &proxy))
            return INVALID_GEOMETRY;
        if (!valid_sweep(&proxy, input)) return INVALID_QUERY_CAST;
        b2World_CastShape(world->id, world_position(input.origin), &proxy, input.translation,
                          input.filter, collect_hit, collector);
        break;
    }
    default:
        return INVALID_QUERY_CAST;
    }
    if (collector->status == INVALID_QUERY_RESULT) world->failed = true;
    return collector->status;
}

typedef struct {
    intnat   capacity;
    int64_t* shapes;
    float*   floats[HIT_COLUMNS];
    int64_t* metadata;
} query_buffer;

static bool read_buffer(value buffer, bool hits, query_buffer* dest) {
    intnat capacity;
    if (!box2d_read_event_capacity(buffer, hits ? HIT_FIELDS : OVERLAP_FIELDS,
                                   hits ? HIT_ROW_BYTES : sizeof(int64_t), &capacity))
        return false;
    const struct caml_ba_array* shapes =
        box2d_read_event_column(Field(buffer, SHAPES), CAML_BA_INT64, capacity);
    const struct caml_ba_array* metadata = box2d_read_event_column(
        Field(buffer, hits ? HIT_METADATA : OVERLAP_METADATA), CAML_BA_INT64, EVENT_METADATA_COUNT);
    if (shapes == NULL || metadata == NULL) return false;
    *dest =
        (query_buffer){.capacity = capacity, .shapes = shapes->data, .metadata = metadata->data};
    if (hits) {
        for (int i = 0; i < HIT_COLUMNS; ++i) {
            const struct caml_ba_array* column =
                box2d_read_event_column(Field(buffer, POINT_X + i), CAML_BA_FLOAT32, capacity);
            if (column == NULL) return false;
            dest->floats[i] = column->data;
        }
    }
    return true;
}

bool box2d_query_buffer_valid(value buffer, bool hits) {
    query_buffer unused;
    return read_buffer(buffer, hits, &unused);
}

static int compare_token(const void* a, const void* b) {
    int64_t x = *(const int64_t*)a, y = *(const int64_t*)b;
    return (x > y) - (x < y);
}

static int compare_hit(const void* a, const void* b) {
    const cast_hit* x              = a;
    const cast_hit* y              = b;
    int             fraction_order = (x->fraction > y->fraction) - (x->fraction < y->fraction);
    return fraction_order != 0 ? fraction_order : compare_token(&x->token, &y->token);
}

static void copy_query(const query_collector* source, query_buffer dest, bool hits, int64_t token) {
    size_t count = source->count;
    if (count > 0 && hits) {
        cast_hit* rows = source->storage->storage;
        if (count > 1) qsort(rows, count, sizeof(*rows), compare_hit);
        for (size_t i = 0; i < count; ++i) {
            dest.shapes[i]               = rows[i].token;
            dest.floats[HIT_X][i]        = rows[i].point.x;
            dest.floats[HIT_Y][i]        = rows[i].point.y;
            dest.floats[HIT_NORMAL_X][i] = rows[i].normal.x;
            dest.floats[HIT_NORMAL_Y][i] = rows[i].normal.y;
            dest.floats[HIT_FRACTION][i] = rows[i].fraction;
        }
    } else if (count > 0) {
        int64_t* rows = source->storage->storage;
        if (count > 1) qsort(rows, count, sizeof(*rows), compare_token);
        memcpy(dest.shapes, rows, count * sizeof(*rows));
    }
    box2d_write_event_metadata(dest.metadata, (intnat)count, token, source->world->step_sequence);
}

CAMLprim value ocaml_box2d_query_copy(value handle, value owner, value token, value request,
                                      value buffer) {
    CAMLparam5(handle, owner, token, request, buffer);
    CAMLlocal3(copied, needed, result);
    /* Allocate all result variants before the output can change. */
    copied = caml_alloc_1(0, Val_int(0));
    needed = caml_alloc_1(1, Val_int(0));
    result = caml_alloc_1(0, Val_unit);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    world_control*   world     = World_control(handle);
    enum call_result status    = box2d_world_status(world, Long_val(owner));
    bool             hits      = Tag_val(request) != AABB;
    query_collector  collector = {
         .world   = world,
         .storage = hits ? &world->query_hits : &world->query_overlaps,
         .status  = WORLD_OK,
    };
    query_buffer dest;
    if (status == WORLD_OK && !read_buffer(buffer, hits, &dest)) status = INVALID_QUERY_BUFFER;
    if (status == WORLD_OK) status = box2d_world_validate_id(world);
    if (status == WORLD_OK) status = execute(world, request, &collector);
    bool insufficient = false;
    if (status == WORLD_OK) {
        insufficient = collector.count > (size_t)dest.capacity;
        if (!insufficient) copy_query(&collector, dest, hits, Int64_val(token));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    value outcome = insufficient ? needed : copied;
    Store_field(outcome, 0, Val_long((intnat)collector.count));
    Store_field(result, 0, outcome);
    CAMLreturn(result);
}

CAMLprim value ocaml_box2d_query_ray_closest(value handle, value owner, value request) {
    CAMLparam3(handle, owner, request);
    CAMLlocal5(token, px, py, nx, ny);
    CAMLlocal3(fraction, payload, option);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    world_control*   world  = World_control(handle);
    enum call_result status = box2d_world_status(world, Long_val(owner));
    cast_input       input;
    if (status == WORLD_OK && !read_cast(request, &input)) status = INVALID_QUERY_CAST;
    if (status == WORLD_OK) status = box2d_world_validate_id(world);
    bool     found = false;
    cast_hit hit   = {0};
    if (status == WORLD_OK) {
        b2RayResult ray = b2World_CastRayClosest(world->id, world_position(input.origin),
                                                 input.translation, input.filter);
        found           = ray.hit;
        if (found && !init_hit(world, ray.shapeId, ray.point, ray.normal, ray.fraction, &hit)) {
            world->failed = true;
            status        = INVALID_QUERY_RESULT;
        }
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    if (!found) CAMLreturn(caml_alloc_1(0, Val_none));
    token    = caml_copy_int64(hit.token);
    px       = caml_copy_double(hit.point.x);
    py       = caml_copy_double(hit.point.y);
    nx       = caml_copy_double(hit.normal.x);
    ny       = caml_copy_double(hit.normal.y);
    fraction = caml_copy_double(hit.fraction);
    payload  = caml_alloc_6(0, token, px, py, nx, ny, fraction);
    option   = caml_alloc_some(payload);
    CAMLreturn(caml_alloc_1(0, option));
}
