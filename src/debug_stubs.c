#include "world_control.h"

#include <caml/alloc.h>
#include <caml/custom.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <math.h>
#include <stdlib.h>

/* Matches Debug.config and Debug.native_kind in box2d.ml. */
enum config_field { CFG_SHAPES, CFG_JOINTS, CFG_BOUNDS, CFG_CONTACTS, CFG_CENTERS };
enum debug_kind { LINE, CIRCLE, CAPSULE, POLYGON, POINT, TRANSFORM, BOUNDS };
#define MAX_COMPONENTS (1 + 2 * B2_MAX_POLYGON_VERTICES)
_Static_assert(MAX_COMPONENTS >= 5, "debug rows must fit the fixed-size primitives");

typedef struct {
    enum debug_kind kind;
    bool            solid;
    uint32_t        color;
    int             components;
    float           values[MAX_COMPONENTS];
} debug_row;

typedef struct {
    void*            storage;
    size_t           capacity;
    size_t           limit;
    size_t           count;
    enum call_result status;
} debug_collector;

/* This private custom block owns only staging storage, not a native world. */
typedef struct {
    debug_row* rows;
    size_t     count;
    int64_t    sequence;
} debug_staging;

#define Debug_staging(v) ((debug_staging*)Data_custom_val(v))

static void release_staging(value handle) {
    debug_staging* staging = Debug_staging(handle);
    free(staging->rows);
    *staging = (debug_staging){0};
}

static const struct custom_operations debug_ops = {
    .identifier   = "ocaml-box2d.debug-staging",
    .finalize     = release_staging,
    .compare      = custom_compare_default,
    .hash         = custom_hash_default,
    .serialize    = custom_serialize_default,
    .deserialize  = custom_deserialize_default,
    .compare_ext  = custom_compare_ext_default,
    .fixed_length = custom_fixed_length_default,
};

/* All callbacks use only native data. Record failures and return to Box2D. */
static void add_row(debug_collector* collector, const debug_row* row) {
    if (collector->status != WORLD_OK) return;
    if (row->color > 0xffffffu) {
        collector->status = INVALID_DEBUG_GEOMETRY;
        return;
    }
    for (int i = 0; i < row->components; ++i) {
        if (!isfinite(row->values[i])) {
            collector->status = INVALID_DEBUG_GEOMETRY;
            return;
        }
    }
    if (collector->count >= (size_t)Max_wosize) {
        collector->status = DEBUG_ALLOCATION_FAILED;
        return;
    }
    size_t index = collector->count++;
    if (index >= collector->limit) return;
    if (!box2d_reserve_storage(&collector->storage, &collector->capacity, collector->count,
                               sizeof(debug_row))) {
        collector->status = DEBUG_ALLOCATION_FAILED;
        return;
    }
    debug_row* rows = collector->storage;
    rows[index]     = *row;
}

static void draw_line(b2Pos a, b2Pos b, b2HexColor color, void* data) {
    debug_row row = {
        .kind = LINE, .color = (uint32_t)color, .components = 4, .values = {a.x, a.y, b.x, b.y}
    };
    add_row(data, &row);
}

static bool nonnegative(debug_collector* collector, float x) {
    if (collector->status != WORLD_OK) return false;
    if (x < 0.0f || !isfinite(x)) {
        collector->status = INVALID_DEBUG_GEOMETRY;
        return false;
    }
    return true;
}

static void circle_row(b2Pos center, float radius, b2HexColor color, bool solid,
                       debug_collector* collector) {
    if (!nonnegative(collector, radius)) return;
    debug_row row = {
        .kind       = CIRCLE,
        .solid      = solid,
        .color      = (uint32_t)color,
        .components = 3,
        .values     = {center.x, center.y, radius}
    };
    add_row(collector, &row);
}

static void draw_circle(b2Pos center, float radius, b2HexColor color, void* data) {
    circle_row(center, radius, color, false, data);
}

static void draw_solid_circle(b2WorldTransform transform, b2Vec2 local_center, float radius,
                              b2HexColor color, void* data) {
    circle_row(b2TransformWorldPoint(transform, local_center), radius, color, true, data);
}

static void draw_capsule(b2Pos a, b2Pos b, float radius, b2HexColor color, void* data) {
    debug_collector* collector = data;
    if (!nonnegative(collector, radius)) return;
    debug_row row = {
        .kind       = CAPSULE,
        .solid      = true,
        .color      = (uint32_t)color,
        .components = 5,
        .values     = {a.x, a.y, b.x, b.y, radius}
    };
    add_row(collector, &row);
}

static void polygon_row(b2WorldTransform transform, const b2Vec2* vertices, int count, float radius,
                        b2HexColor color, bool solid, debug_collector* collector) {
    if (!nonnegative(collector, radius)) return;
    if (vertices == NULL || count < 3 || count > B2_MAX_POLYGON_VERTICES) {
        collector->status = INVALID_DEBUG_GEOMETRY;
        return;
    }
    debug_row row = {.kind       = POLYGON,
                     .solid      = solid,
                     .color      = (uint32_t)color,
                     .components = 1 + 2 * count,
                     .values     = {radius}};
    for (int i = 0; i < count; ++i) {
        b2Pos point           = b2TransformWorldPoint(transform, vertices[i]);
        row.values[2 * i + 1] = point.x;
        row.values[2 * i + 2] = point.y;
    }
    add_row(collector, &row);
}

static void draw_polygon(b2WorldTransform transform, const b2Vec2* vertices, int count,
                         b2HexColor color, void* data) {
    polygon_row(transform, vertices, count, 0.0f, color, false, data);
}

static void draw_solid_polygon(b2WorldTransform transform, const b2Vec2* vertices, int count,
                               float radius, b2HexColor color, void* data) {
    polygon_row(transform, vertices, count, radius, color, true, data);
}

static void draw_point(b2Pos point, float size, b2HexColor color, void* data) {
    debug_collector* collector = data;
    if (!nonnegative(collector, size)) return;
    debug_row row = {
        .kind       = POINT,
        .color      = (uint32_t)color,
        .components = 3,
        .values     = {point.x, point.y, size}
    };
    add_row(collector, &row);
}

static void draw_transform(b2WorldTransform transform, void* data) {
    debug_row row = {
        .kind       = TRANSFORM,
        .components = 4,
        .values     = {transform.p.x, transform.p.y, transform.q.c, transform.q.s}
    };
    add_row(data, &row);
}

static void draw_bounds(b2AABB bounds, b2HexColor color, void* data) {
    debug_collector* collector = data;
    if (collector->status != WORLD_OK) return;
    if (!b2IsValidAABB(bounds)) {
        collector->status = INVALID_DEBUG_GEOMETRY;
        return;
    }
    debug_row row = {
        .kind       = BOUNDS,
        .color      = (uint32_t)color,
        .components = 4,
        .values     = {bounds.lowerBound.x, bounds.lowerBound.y, bounds.upperBound.x,
                       bounds.upperBound.y}
    };
    add_row(collector, &row);
}

static bool flag(value config, int index, bool default_value) {
    value setting = Field(config, index);
    return Is_block(setting) ? Bool_val(Field(setting, 0)) : default_value;
}

static void collect(world_control* world, value config, debug_collector* collector) {
    b2DebugDraw draw         = b2DefaultDebugDraw();
    draw.context             = collector;
    draw.DrawLineFcn         = draw_line;
    draw.DrawCircleFcn       = draw_circle;
    draw.DrawSolidCircleFcn  = draw_solid_circle;
    draw.DrawSolidCapsuleFcn = draw_capsule;
    draw.DrawPolygonFcn      = draw_polygon;
    draw.DrawSolidPolygonFcn = draw_solid_polygon;
    draw.DrawPointFcn        = draw_point;
    draw.DrawTransformFcn    = draw_transform;
    draw.DrawBoundsFcn       = draw_bounds;
    draw.drawShapes          = flag(config, CFG_SHAPES, draw.drawShapes);
    draw.drawJoints          = flag(config, CFG_JOINTS, draw.drawJoints);
    draw.drawBounds          = flag(config, CFG_BOUNDS, draw.drawBounds);
    draw.drawContacts        = flag(config, CFG_CONTACTS, draw.drawContacts);
    draw.drawMass            = flag(config, CFG_CENTERS, draw.drawMass);
    b2World_Draw(world->id, &draw);
}

CAMLprim value ocaml_box2d_debug_capture(value handle, value owner, value config, value capacity) {
    CAMLparam4(handle, owner, config, capacity);
    CAMLlocal2(staging, result);
    intnat limit = Long_val(capacity);
    if (limit < 0 || (uintnat)limit > Max_wosize) CAMLreturn(Val_int(INVALID_DEBUG_CAPACITY));
    staging                 = caml_alloc_custom(&debug_ops, sizeof(debug_staging), 0, 1);
    *Debug_staging(staging) = (debug_staging){0};
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    world_control*   world     = World_control(handle);
    enum call_result status    = box2d_world_status(world, Long_val(owner));
    debug_collector  collector = {.limit = (size_t)limit, .status = WORLD_OK};
    int64_t          sequence  = 0;
    if (status == WORLD_OK) status = box2d_world_validate_id(world);
    if (status == WORLD_OK) {
        sequence = world->step_sequence;
        collect(world, config, &collector);
        status = collector.status;
    }
    box2d_gate_leave();
    if (status != WORLD_OK) {
        free(collector.storage);
        CAMLreturn(Val_int(status));
    }
    /* Block constructor order of Debug.native_capture_result. */
    if (collector.count > collector.limit) {
        free(collector.storage);
        result = caml_alloc_1(1, Val_long((intnat)collector.count));
    } else {
        *Debug_staging(staging) = (debug_staging){collector.storage, collector.count, sequence};
        result                  = caml_alloc_1(0, staging);
    }
    CAMLreturn(caml_alloc_1(0, result));
}

CAMLprim value ocaml_box2d_debug_metadata(value handle) {
    CAMLparam1(handle);
    CAMLlocal1(sequence);
    const debug_staging* staging = Debug_staging(handle);
    intnat               count   = (intnat)staging->count;
    sequence                     = caml_copy_int64(staging->sequence);
    CAMLreturn(caml_alloc_2(0, Val_long(count), sequence));
}

CAMLprim value ocaml_box2d_debug_row(value handle, value index) {
    CAMLparam2(handle, index);
    CAMLlocal1(values);
    const debug_staging* staging = Debug_staging(handle);
    intnat               i       = Long_val(index);
    if (i < 0 || (size_t)i >= staging->count)
        caml_invalid_argument("Debug.capture: invalid row index");
    debug_row row = staging->rows[i];
    values        = caml_alloc_float_array((mlsize_t)row.components);
    for (int j = 0; j < row.components; ++j)
        Store_double_array_field(values, j, row.values[j]);
    CAMLreturn(
        caml_alloc_4(0, Val_int(row.kind), Val_bool(row.solid), Val_long(row.color), values));
}

CAMLprim value ocaml_box2d_debug_release(value handle) {
    CAMLparam1(handle);
    release_staging(handle);
    CAMLreturn(Val_unit);
}
