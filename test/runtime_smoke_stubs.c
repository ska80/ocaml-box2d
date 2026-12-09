#include "world_control.h"

#include <box2d/constants.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <stdlib.h>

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

CAMLprim value ocaml_box2d_test_reuse_circle_id(value unit) {
    (void)unit;
    reuse_next_circle_id = true;
    return Val_unit;
}

CAMLprim value ocaml_box2d_test_movement_buffer_valid(value buffer) {
    CAMLparam1(buffer);
    CAMLreturn(Val_bool(box2d_movement_buffer_valid(buffer)));
}
