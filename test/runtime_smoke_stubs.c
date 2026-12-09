#include "world_control.h"

#include <box2d/constants.h>
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

CAMLprim value ocaml_box2d_test_hold_gate(value unit) {
    CAMLparam1(unit);
    if (!box2d_gate_try_enter()) caml_failwith("Could not hold the test gate");
    CAMLreturn(Val_unit);
}

CAMLprim value ocaml_box2d_test_drop_gate(value unit) {
    CAMLparam1(unit);
    box2d_gate_leave();
    CAMLreturn(Val_unit);
}

CAMLprim value ocaml_box2d_test_live_worlds(value unit) {
    CAMLparam1(unit);
    if (!box2d_gate_try_enter()) caml_failwith("Could not read the live-world count");
    int count = box2d_live_world_count();
    box2d_gate_leave();
    CAMLreturn(Val_int(count));
}

CAMLprim value ocaml_box2d_test_max_worlds(value unit) {
    (void)unit;
    return Val_int(B2_MAX_WORLDS);
}

/* Linker wrapping keeps the fault switch out of the installed binding. */
static _Thread_local bool         fail_next_snapshot_resize;
static _Thread_local unsigned int snapshot_resizes;
void*                             __real_box2d_snapshot_resize(void* storage, size_t bytes);

void* __wrap_box2d_snapshot_resize(void* storage, size_t bytes) {
    ++snapshot_resizes;
    if (fail_next_snapshot_resize) {
        fail_next_snapshot_resize = false;
        return NULL;
    }
    return __real_box2d_snapshot_resize(storage, bytes);
}

CAMLprim value ocaml_box2d_test_fail_snapshot_resize(value unit) {
    (void)unit;
    fail_next_snapshot_resize = true;
    return Val_unit;
}

CAMLprim value ocaml_box2d_test_snapshot_resizes(value unit) {
    (void)unit;
    return Val_long((intnat)snapshot_resizes);
}

static _Thread_local unsigned int snapshot_publications;
void __real_box2d_publish_events(box2d_event_snapshot* current, box2d_event_snapshot* next);

void __wrap_box2d_publish_events(box2d_event_snapshot* current, box2d_event_snapshot* next) {
    ++snapshot_publications;
    __real_box2d_publish_events(current, next);
}

CAMLprim value ocaml_box2d_test_snapshot_publications(value unit) {
    (void)unit;
    return Val_long((intnat)snapshot_publications);
}

static _Thread_local bool invalidate_next_movement;
b2BodyEvents              __real_b2World_GetBodyEvents(b2WorldId id);

b2BodyEvents __wrap_b2World_GetBodyEvents(b2WorldId id) {
    b2BodyEvents events = __real_b2World_GetBodyEvents(id);
    if (!invalidate_next_movement) return events;
    invalidate_next_movement = false;
    if (events.moveCount < 2) abort();
    static _Thread_local b2BodyMoveEvent altered[2];
    altered[0]        = events.moveEvents[0];
    altered[1]        = events.moveEvents[1];
    altered[1].bodyId = b2_nullBodyId;
    return (b2BodyEvents){.moveEvents = altered, .moveCount = 2};
}

CAMLprim value ocaml_box2d_test_invalidate_movement(value unit) {
    (void)unit;
    invalidate_next_movement = true;
    return Val_unit;
}

/* Sensor faults change only the returned test view, not Box2D memory. */
enum sensor_fault { SENSOR_NO_FAULT, SENSOR_RETIRED_BEGIN, SENSOR_REPLAY_END };
static _Thread_local enum sensor_fault     next_sensor_fault;
static _Thread_local b2SensorEndTouchEvent saved_sensor_end;
static _Thread_local bool                  has_saved_sensor_end;
b2SensorEvents                             __real_b2World_GetSensorEvents(b2WorldId id);

b2SensorEvents __wrap_b2World_GetSensorEvents(b2WorldId id) {
    b2SensorEvents events = __real_b2World_GetSensorEvents(id);
    if (events.endCount > 0) {
        saved_sensor_end     = events.endEvents[0];
        has_saved_sensor_end = true;
    }
    enum sensor_fault fault = next_sensor_fault;
    next_sensor_fault       = SENSOR_NO_FAULT;
    if (fault == SENSOR_RETIRED_BEGIN) {
        if (events.endCount <= 0) abort();
        static _Thread_local b2SensorBeginTouchEvent altered;
        altered.sensorShapeId  = saved_sensor_end.sensorShapeId;
        altered.visitorShapeId = saved_sensor_end.visitorShapeId;
        events.beginEvents     = &altered;
        events.beginCount      = 1;
    } else if (fault == SENSOR_REPLAY_END) {
        if (!has_saved_sensor_end || events.endCount != 0) abort();
        events.endEvents = &saved_sensor_end;
        events.endCount  = 1;
    }
    return events;
}

CAMLprim value ocaml_box2d_test_retired_sensor_begin(value unit) {
    (void)unit;
    next_sensor_fault = SENSOR_RETIRED_BEGIN;
    return Val_unit;
}

CAMLprim value ocaml_box2d_test_replay_sensor_end(value unit) {
    (void)unit;
    next_sensor_fault = SENSOR_REPLAY_END;
    return Val_unit;
}

/* Matches contact_view in runtime_smoke.ml. Changes are confined to test storage. */
enum contact_view {
    CONTACT_WITHOUT_IDS,
    CONTACT_BAD_HIT,
    CONTACT_RETIRED_HIT,
    CONTACT_EXPIRED_END,
    CONTACT_MISSING_HIT_ARRAY,
    CONTACT_UNCHANGED
};
static _Thread_local enum contact_view      next_contact_view = CONTACT_UNCHANGED;
static _Thread_local b2ContactEvents        recorded_contacts;
static _Thread_local b2ContactEndTouchEvent last_contact_end;
static _Thread_local bool                   saved_contact_end;

static b2ContactEvents record_without_ids(b2ContactEvents events) {
    static _Thread_local b2ContactBeginTouchEvent begins[2];
    static _Thread_local b2ContactEndTouchEvent   ends[2];
    static _Thread_local b2ContactHitEvent        hits[3];
    if (events.beginCount > 2 || events.endCount > 2 || events.hitCount > 2) abort();
    for (int i = 0; i < events.beginCount; ++i) {
        begins[i]           = events.beginEvents[i];
        begins[i].contactId = b2_nullContactId;
    }
    for (int i = 0; i < events.endCount; ++i) {
        ends[i]           = events.endEvents[i];
        ends[i].contactId = b2_nullContactId;
    }
    for (int i = 0; i < events.hitCount; ++i) {
        hits[i]           = events.hitEvents[i];
        hits[i].contactId = b2_nullContactId;
    }
    /* A duplicate must not disappear when the binding copies these rows. */
    if (events.hitCount > 0) hits[events.hitCount++] = hits[0];
    events.beginEvents = begins;
    events.endEvents   = ends;
    events.hitEvents   = hits;
    recorded_contacts  = events;
    return events;
}

b2ContactEvents __real_b2World_GetContactEvents(b2WorldId id);

b2ContactEvents __wrap_b2World_GetContactEvents(b2WorldId id) {
    b2ContactEvents events = __real_b2World_GetContactEvents(id);
    if (events.endCount > 0) {
        last_contact_end  = events.endEvents[0];
        saved_contact_end = true;
    }
    enum contact_view view = next_contact_view;
    next_contact_view      = CONTACT_UNCHANGED;
    static _Thread_local b2ContactHitEvent hit;
    switch (view) {
    case CONTACT_WITHOUT_IDS:
        return record_without_ids(events);
    case CONTACT_BAD_HIT:
        if (events.hitCount == 0) abort();
        hit              = events.hitEvents[0];
        hit.normal.y     = NAN;
        events.hitEvents = &hit;
        events.hitCount  = 1;
        break;
    case CONTACT_RETIRED_HIT:
        if (events.endCount == 0) abort();
        hit = (b2ContactHitEvent){
            .shapeIdA      = last_contact_end.shapeIdA,
            .shapeIdB      = last_contact_end.shapeIdB,
            .normal        = {1.0f, 0.0f},
            .approachSpeed = 8.0f
        };
        events.hitEvents = &hit;
        events.hitCount  = 1;
        break;
    case CONTACT_EXPIRED_END:
        if (!saved_contact_end || events.endCount != 0) abort();
        events.endEvents = &last_contact_end;
        events.endCount  = 1;
        break;
    case CONTACT_MISSING_HIT_ARRAY:
        events.hitEvents = NULL;
        events.hitCount  = 1;
        break;
    case CONTACT_UNCHANGED:
        break;
    }
    return events;
}

CAMLprim value ocaml_box2d_test_use_contact_view(value view) {
    next_contact_view = (enum contact_view)Int_val(view);
    return Val_unit;
}

static int64_t shape_key(b2ShapeId id) {
    uint64_t native = b2StoreShapeId(id);
    int64_t  key;
    memcpy(&key, &native, sizeof(key));
    return key;
}

CAMLprim value ocaml_box2d_test_contact_row(value family, value row) {
    CAMLparam2(family, row);
    CAMLlocal3(a, b, fields);
    int       i = Int_val(row);
    b2ShapeId shape_a, shape_b;
    if (Int_val(family) == 0 && i >= 0 && i < recorded_contacts.beginCount) {
        shape_a = recorded_contacts.beginEvents[i].shapeIdA;
        shape_b = recorded_contacts.beginEvents[i].shapeIdB;
        fields  = caml_alloc_float_array(0);
    } else if (Int_val(family) == 1 && i >= 0 && i < recorded_contacts.endCount) {
        shape_a = recorded_contacts.endEvents[i].shapeIdA;
        shape_b = recorded_contacts.endEvents[i].shapeIdB;
        fields  = caml_alloc_float_array(0);
    } else if (Int_val(family) == 2 && i >= 0 && i < recorded_contacts.hitCount) {
        const b2ContactHitEvent* hit = &recorded_contacts.hitEvents[i];
        shape_a                      = hit->shapeIdA;
        shape_b                      = hit->shapeIdB;
        fields                       = caml_alloc_float_array(5);
        Store_double_array_field(fields, 0, hit->point.x);
        Store_double_array_field(fields, 1, hit->point.y);
        Store_double_array_field(fields, 2, hit->normal.x);
        Store_double_array_field(fields, 3, hit->normal.y);
        Store_double_array_field(fields, 4, hit->approachSpeed);
    } else {
        caml_invalid_argument("No such recorded test contact row");
    }
    a = caml_copy_int64(shape_key(shape_a));
    b = caml_copy_int64(shape_key(shape_b));
    CAMLreturn(caml_alloc_3(0, a, b, fields));
}

static _Thread_local b2ShapeId last_circle;
static _Thread_local bool      reuse_next_circle_id;
b2ShapeId __real_b2CreateCircleShape(b2BodyId body, const b2ShapeDef* def, const b2Circle* circle);

b2ShapeId __wrap_b2CreateCircleShape(b2BodyId body, const b2ShapeDef* def, const b2Circle* circle) {
    b2ShapeId previous = last_circle;
    last_circle        = __real_b2CreateCircleShape(body, def, circle);
    if (!reuse_next_circle_id) return last_circle;
    reuse_next_circle_id = false;
    if (B2_IS_NULL(last_circle) || B2_IS_NULL(previous)) abort();
    return previous;
}

CAMLprim value ocaml_box2d_test_last_circle_key(value unit) {
    CAMLparam1(unit);
    CAMLreturn(caml_copy_int64(shape_key(last_circle)));
}

CAMLprim value ocaml_box2d_test_reuse_circle_id(value unit) {
    (void)unit;
    reuse_next_circle_id = true;
    return Val_unit;
}

CAMLprim value ocaml_box2d_test_movement_buffer_valid(value buffer) {
    CAMLparam1(buffer);
    CAMLreturn(Val_bool(box2d_movement_buffer_valid(buffer)));
}

CAMLprim value ocaml_box2d_test_contact_buffer_valid(value hit, value buffer) {
    CAMLparam2(hit, buffer);
    CAMLreturn(Val_bool(box2d_contact_buffer_valid(buffer, Bool_val(hit))));
}

CAMLprim value ocaml_box2d_test_transform_buffers_valid(value tokens, value buffer) {
    CAMLparam2(tokens, buffer);
    CAMLreturn(Val_bool(box2d_transform_buffer_status(tokens, buffer) == WORLD_OK));
}

static _Thread_local unsigned int transform_gets;
static _Thread_local unsigned int reads_before_invalid_transform;
b2WorldTransform                  __real_b2Body_GetTransform(b2BodyId id);

b2WorldTransform __wrap_b2Body_GetTransform(b2BodyId id) {
    ++transform_gets;
    b2WorldTransform pose = __real_b2Body_GetTransform(id);
    if (reads_before_invalid_transform != 0 && --reads_before_invalid_transform == 0)
        pose.p.y = NAN;
    return pose;
}

CAMLprim value ocaml_box2d_test_transform_gets(value unit) {
    (void)unit;
    return Val_long((intnat)transform_gets);
}

CAMLprim value ocaml_box2d_test_invalidate_transform(value unit) {
    (void)unit;
    reads_before_invalid_transform = 2;
    return Val_unit;
}

static _Thread_local bool fail_next_registry_reserve;
bool                      __real_box2d_registry_reserve(box2d_registry* registry);

bool __wrap_box2d_registry_reserve(box2d_registry* registry) {
    if (fail_next_registry_reserve) {
        fail_next_registry_reserve = false;
        return false;
    }
    return __real_box2d_registry_reserve(registry);
}

CAMLprim value ocaml_box2d_test_fail_registry_reserve(value unit) {
    (void)unit;
    fail_next_registry_reserve = true;
    return Val_unit;
}

/* Matches joint_fault in runtime_smoke.ml. */
enum joint_fault { JOINT_NO_FAULT, JOINT_RETURN_NULL, JOINT_RETURN_PREVIOUS };
static _Thread_local enum joint_fault next_joint_fault;
static _Thread_local b2JointId        last_joint;
static _Thread_local unsigned int     distance_creates;
b2JointId __real_b2CreateDistanceJoint(b2WorldId world, const b2DistanceJointDef* def);

b2JointId __wrap_b2CreateDistanceJoint(b2WorldId world, const b2DistanceJointDef* def) {
    ++distance_creates;
    enum joint_fault fault = next_joint_fault;
    next_joint_fault       = JOINT_NO_FAULT;
    if (fault == JOINT_RETURN_NULL) return b2_nullJointId;
    b2JointId previous = last_joint;
    last_joint         = __real_b2CreateDistanceJoint(world, def);
    if (fault == JOINT_RETURN_PREVIOUS) {
        if (B2_IS_NULL(last_joint) || B2_IS_NULL(previous)) abort();
        return previous;
    }
    return last_joint;
}

CAMLprim value ocaml_box2d_test_joint_fault(value fault) {
    next_joint_fault = (enum joint_fault)Int_val(fault);
    return Val_unit;
}

CAMLprim value ocaml_box2d_test_distance_creates(value unit) {
    (void)unit;
    return Val_long((intnat)distance_creates);
}

/* Matches joint_event_view in runtime_smoke.ml. No writes to Box2D's arrays. */
enum joint_event_view {
    RECORD_JOINT_EVENTS,
    REPLAY_JOINT_EVENT,
    MISSING_JOINT_EVENTS,
    NATIVE_JOINT_EVENTS
};
static _Thread_local enum joint_event_view next_joint_event_view = NATIVE_JOINT_EVENTS;
static _Thread_local b2JointId             recorded_joints[2];
static _Thread_local int                   recorded_joint_count;
b2JointEvents                              __real_b2World_GetJointEvents(b2WorldId world);

b2JointEvents __wrap_b2World_GetJointEvents(b2WorldId world) {
    b2JointEvents         events = __real_b2World_GetJointEvents(world);
    enum joint_event_view view   = next_joint_event_view;
    next_joint_event_view        = NATIVE_JOINT_EVENTS;
    if (view == RECORD_JOINT_EVENTS) {
        if (events.count < 1 || events.count > 2) abort();
        recorded_joint_count = events.count;
        for (int i = 0; i < events.count; ++i)
            recorded_joints[i] = events.jointEvents[i].jointId;
    } else if (view == REPLAY_JOINT_EVENT) {
        if (recorded_joint_count < 1 || events.count < 1) abort();
        static _Thread_local b2JointEvent altered[2];
        altered[0]         = events.jointEvents[0];
        altered[1]         = (b2JointEvent){.jointId = recorded_joints[0]};
        events.jointEvents = altered;
        events.count       = 2;
    } else if (view == MISSING_JOINT_EVENTS) {
        events.jointEvents = NULL;
        events.count       = 1;
    }
    return events;
}

CAMLprim value ocaml_box2d_test_use_joint_event_view(value view) {
    next_joint_event_view = (enum joint_event_view)Int_val(view);
    return Val_unit;
}

static value copy_joint_key(b2JointId id) {
    uint64_t native = b2StoreJointId(id);
    int64_t  key;
    memcpy(&key, &native, sizeof(key));
    return caml_copy_int64(key);
}

CAMLprim value ocaml_box2d_test_last_joint_key(value unit) {
    CAMLparam1(unit);
    CAMLreturn(copy_joint_key(last_joint));
}

CAMLprim value ocaml_box2d_test_joint_event_key(value row) {
    CAMLparam1(row);
    int i = Int_val(row);
    if (i < 0 || i >= recorded_joint_count) caml_invalid_argument("No such recorded joint event");
    CAMLreturn(copy_joint_key(recorded_joints[i]));
}

CAMLprim value ocaml_box2d_test_joint_event_buffer_valid(value buffer) {
    CAMLparam1(buffer);
    CAMLreturn(Val_bool(box2d_joint_event_buffer_valid(buffer)));
}

/* Record the actual native fixture or alter a test callback argument. */
enum query_view { RECORD_QUERY, BAD_QUERY_ID, BAD_QUERY_FRACTION, NATIVE_QUERY };
static _Thread_local enum query_view next_query_view = NATIVE_QUERY;
typedef struct {
    b2ShapeId shape;
    b2Pos     point;
    b2Vec2    normal;
    float     fraction;
} query_row;
static _Thread_local query_row query_rows[8];
static _Thread_local int       query_row_count;

typedef struct {
    b2CastResultCallbackFcn* receive;
    void*                    context;
    enum query_view          view;
    int                      seen;
} query_cast_test;

static enum query_view take_query_view(void) {
    enum query_view view = next_query_view;
    next_query_view      = NATIVE_QUERY;
    if (view == RECORD_QUERY) query_row_count = 0;
    return view;
}

static void record_query_row(query_row row) {
    if (query_row_count >= (int)(sizeof(query_rows) / sizeof(query_rows[0]))) abort();
    query_rows[query_row_count++] = row;
}

static float observe_cast(b2ShapeId shape, b2Pos point, b2Vec2 normal, float fraction, void* data) {
    query_cast_test* test = data;
    if (test->view == RECORD_QUERY) record_query_row((query_row){shape, point, normal, fraction});
    if (++test->seen == 2) {
        if (test->view == BAD_QUERY_ID) shape = b2_nullShapeId;
        if (test->view == BAD_QUERY_FRACTION) fraction = NAN;
    }
    return test->receive(shape, point, normal, fraction, test->context);
}

b2TreeStats __real_b2World_CastRay(b2WorldId id, b2Pos origin, b2Vec2 translation,
                                   b2QueryFilter filter, b2CastResultCallbackFcn* receive,
                                   void* data);

b2TreeStats __wrap_b2World_CastRay(b2WorldId id, b2Pos origin, b2Vec2 translation,
                                   b2QueryFilter filter, b2CastResultCallbackFcn* receive,
                                   void* data) {
    enum query_view view = take_query_view();
    if (view == NATIVE_QUERY)
        return __real_b2World_CastRay(id, origin, translation, filter, receive, data);
    query_cast_test test = {receive, data, view, 0};
    return __real_b2World_CastRay(id, origin, translation, filter, observe_cast, &test);
}

b2RayResult __real_b2World_CastRayClosest(b2WorldId id, b2Pos origin, b2Vec2 translation,
                                          b2QueryFilter filter);

b2RayResult __wrap_b2World_CastRayClosest(b2WorldId id, b2Pos origin, b2Vec2 translation,
                                          b2QueryFilter filter) {
    enum query_view view   = take_query_view();
    b2RayResult     result = __real_b2World_CastRayClosest(id, origin, translation, filter);
    if (view == RECORD_QUERY && result.hit)
        record_query_row((query_row){result.shapeId, result.point, result.normal, result.fraction});
    return result;
}

b2TreeStats __real_b2World_CastShape(b2WorldId id, b2Pos origin, const b2ShapeProxy* proxy,
                                     b2Vec2 translation, b2QueryFilter filter,
                                     b2CastResultCallbackFcn* receive, void* data);

b2TreeStats __wrap_b2World_CastShape(b2WorldId id, b2Pos origin, const b2ShapeProxy* proxy,
                                     b2Vec2 translation, b2QueryFilter filter,
                                     b2CastResultCallbackFcn* receive, void* data) {
    enum query_view view = take_query_view();
    if (view == NATIVE_QUERY)
        return __real_b2World_CastShape(id, origin, proxy, translation, filter, receive, data);
    query_cast_test test = {receive, data, view, 0};
    return __real_b2World_CastShape(id, origin, proxy, translation, filter, observe_cast, &test);
}

typedef struct {
    b2OverlapResultCallbackFcn* receive;
    void*                       context;
} query_overlap_test;

static bool observe_overlap(b2ShapeId shape, void* data) {
    query_overlap_test* test = data;
    record_query_row((query_row){.shape = shape});
    return test->receive(shape, test->context);
}

b2TreeStats __real_b2World_OverlapAABB(b2WorldId id, b2Pos origin, b2AABB bounds,
                                       b2QueryFilter filter, b2OverlapResultCallbackFcn* receive,
                                       void* data);

b2TreeStats __wrap_b2World_OverlapAABB(b2WorldId id, b2Pos origin, b2AABB bounds,
                                       b2QueryFilter filter, b2OverlapResultCallbackFcn* receive,
                                       void* data) {
    if (take_query_view() != RECORD_QUERY)
        return __real_b2World_OverlapAABB(id, origin, bounds, filter, receive, data);
    query_overlap_test test = {receive, data};
    return __real_b2World_OverlapAABB(id, origin, bounds, filter, observe_overlap, &test);
}

CAMLprim value ocaml_box2d_test_use_query_view(value view) {
    next_query_view = (enum query_view)Int_val(view);
    return Val_unit;
}

CAMLprim value ocaml_box2d_test_query_row_count(value unit) {
    (void)unit;
    return Val_int(query_row_count);
}

CAMLprim value ocaml_box2d_test_query_row(value index) {
    CAMLparam1(index);
    CAMLlocal2(token, fields);
    int i = Int_val(index);
    if (i < 0 || i >= query_row_count) caml_invalid_argument("No such native query row");
    query_row row = query_rows[i];
    token         = caml_copy_int64(shape_key(row.shape));
    fields        = caml_alloc_float_array(5);
    Store_double_array_field(fields, 0, row.point.x);
    Store_double_array_field(fields, 1, row.point.y);
    Store_double_array_field(fields, 2, row.normal.x);
    Store_double_array_field(fields, 3, row.normal.y);
    Store_double_array_field(fields, 4, row.fraction);
    CAMLreturn(caml_alloc_2(0, token, fields));
}

CAMLprim value ocaml_box2d_test_query_buffer_valid(value hits, value buffer) {
    CAMLparam2(hits, buffer);
    CAMLreturn(Val_bool(box2d_query_buffer_valid(buffer, Bool_val(hits))));
}

/* Matches debug_view in runtime_smoke.ml. */
enum debug_view { RECORD_DEBUG_CIRCLE, MOCK_DEBUG_PRIMITIVES, BAD_DEBUG_POLYGON, NATIVE_DRAW };
static _Thread_local enum debug_view next_debug_view = NATIVE_DRAW;
static _Thread_local unsigned int    debug_draws;
static _Thread_local struct {
    b2Pos      center;
    float      radius;
    b2HexColor color;
} debug_circle;
static _Thread_local bool recorded_circle;
void                      __real_b2World_Draw(b2WorldId id, b2DebugDraw* draw);

static void record_debug_circle(b2WorldTransform transform, b2Vec2 center, float radius,
                                b2HexColor color, void* context) {
    (void)context;
    if (recorded_circle) abort();
    recorded_circle     = true;
    debug_circle.center = b2TransformWorldPoint(transform, center);
    debug_circle.radius = radius;
    debug_circle.color  = color;
}

void __wrap_b2World_Draw(b2WorldId id, b2DebugDraw* draw) {
    ++debug_draws;
    enum debug_view view = next_debug_view;
    next_debug_view      = NATIVE_DRAW;
    if (view == NATIVE_DRAW || view == RECORD_DEBUG_CIRCLE) {
        if (view == RECORD_DEBUG_CIRCLE) {
            b2DebugDraw native        = b2DefaultDebugDraw();
            native.DrawSolidCircleFcn = record_debug_circle;
            recorded_circle           = false;
            __real_b2World_Draw(id, &native);
        }
        __real_b2World_Draw(id, draw);
        return;
    }
    const b2WorldTransform transform = {
        .p = {10.0f,     20.0f    },
          .q = {.c = 0.0f, .s = 1.0f}
    };
    const b2HexColor color      = (b2HexColor)0x12ab34;
    b2Vec2           vertices[] = {
        {0.0f, 0.0f},
        {2.0f, 0.0f},
        {0.0f, 1.0f}
    };
    draw->DrawPolygonFcn(transform, vertices, 3, color, draw->context);
    if (view == BAD_DEBUG_POLYGON) {
        draw->DrawPolygonFcn(transform, vertices, B2_MAX_POLYGON_VERTICES + 1, color,
                             draw->context);
        return;
    }
    draw->DrawSolidPolygonFcn(transform, vertices, 3, 0.125f, color, draw->context);
    /* Replace the callback's storage before the binding marshals any OCaml row. */
    vertices[0] = vertices[1] = vertices[2] = (b2Vec2){NAN, NAN};
    draw->DrawStringFcn(b2Pos_zero, "Ignored text", color, draw->context);
    draw->DrawCircleFcn((b2Pos){1.0f, -2.0f}, 0.5f, color, draw->context);
    draw->DrawTransformFcn(transform, draw->context);
    draw->DrawPointFcn((b2Pos){2.0f, 3.0f}, 6.0f, color, draw->context);
}

CAMLprim value ocaml_box2d_test_use_debug_view(value view) {
    next_debug_view = (enum debug_view)Int_val(view);
    return Val_unit;
}

CAMLprim value ocaml_box2d_test_debug_draws(value unit) {
    (void)unit;
    return Val_long((intnat)debug_draws);
}

CAMLprim value ocaml_box2d_test_debug_circle(value unit) {
    CAMLparam1(unit);
    CAMLlocal3(x, y, radius);
    if (!recorded_circle) caml_failwith("Native debug fixture did not draw a circle");
    x      = caml_copy_double(debug_circle.center.x);
    y      = caml_copy_double(debug_circle.center.y);
    radius = caml_copy_double(debug_circle.radius);
    CAMLreturn(caml_alloc_4(0, x, y, radius, Val_int(debug_circle.color)));
}
