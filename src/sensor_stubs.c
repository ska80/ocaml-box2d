#include "resource_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <string.h>

#define SENSOR_ROW_BYTES (2 * sizeof(int64_t))

/* Field order of the paired buffers in Box2d.Event. */
enum buffer_field { CAPACITY, SENSORS, VISITORS, METADATA, FIELD_COUNT };

static bool stage_begin(const world_control* world, box2d_event_snapshot* next,
                        const b2SensorBeginTouchEvent* events, int count) {
    if (count == 0) return true;
    int64_t* sensors  = next->storage;
    int64_t* visitors = sensors + next->capacity;
    for (int i = 0; i < count; ++i) {
        if (!box2d_event_shape_token(world, events[i].sensorShapeId, false, &sensors[i]) ||
            !box2d_event_shape_token(world, events[i].visitorShapeId, false, &visitors[i]))
            return false;
    }
    return true;
}

static bool stage_end(const world_control* world, box2d_event_snapshot* next,
                      const b2SensorEndTouchEvent* events, int count) {
    if (count == 0) return true;
    int64_t* sensors  = next->storage;
    int64_t* visitors = sensors + next->capacity;
    for (int i = 0; i < count; ++i) {
        if (!box2d_event_shape_token(world, events[i].sensorShapeId, true, &sensors[i]) ||
            !box2d_event_shape_token(world, events[i].visitorShapeId, true, &visitors[i]))
            return false;
    }
    return true;
}

enum call_result box2d_stage_sensors(world_control* world) {
    b2SensorEvents events = b2World_GetSensorEvents(world->id);
    if (events.beginCount < 0 || events.endCount < 0 ||
        (events.beginCount > 0 && events.beginEvents == NULL) ||
        (events.endCount > 0 && events.endEvents == NULL))
        return INVALID_SENSOR_SNAPSHOT;
    box2d_event_snapshot* begin = &world->next_events[EVENT_SENSOR_BEGIN];
    box2d_event_snapshot* end   = &world->next_events[EVENT_SENSOR_END];
    if (!box2d_reserve_events(begin, (size_t)events.beginCount, SENSOR_ROW_BYTES) ||
        !box2d_reserve_events(end, (size_t)events.endCount, SENSOR_ROW_BYTES))
        return SNAPSHOT_ALLOCATION_FAILED;
    if (!stage_begin(world, begin, events.beginEvents, events.beginCount) ||
        !stage_end(world, end, events.endEvents, events.endCount))
        return INVALID_SENSOR_SNAPSHOT;
    begin->count = events.beginCount;
    end->count   = events.endCount;
    return WORLD_OK;
}

static const box2d_event_snapshot* sensor_snapshot(const world_control* world, value ending) {
    return &world->events[Bool_val(ending) ? EVENT_SENSOR_END : EVENT_SENSOR_BEGIN];
}

CAMLprim value ocaml_box2d_sensor_count(value handle, value owner, value ending) {
    CAMLparam3(handle, owner, ending);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    const world_control* world  = World_control(handle);
    enum call_result     status = box2d_world_status(world, Long_val(owner));
    int                  count  = status == WORLD_OK ? sensor_snapshot(world, ending)->count : 0;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_int(count)));
}

static enum call_result copy_snapshot(const box2d_event_snapshot* source, int64_t token,
                                      int64_t sequence, value buffer, bool* insufficient) {
    intnat capacity;
    if (!box2d_read_event_capacity(buffer, FIELD_COUNT, SENSOR_ROW_BYTES, &capacity))
        return INVALID_SENSOR_BUFFER;
    const struct caml_ba_array* sensors =
        box2d_read_event_column(Field(buffer, SENSORS), CAML_BA_INT64, capacity);
    const struct caml_ba_array* visitors =
        box2d_read_event_column(Field(buffer, VISITORS), CAML_BA_INT64, capacity);
    const struct caml_ba_array* metadata =
        box2d_read_event_column(Field(buffer, METADATA), CAML_BA_INT64, EVENT_METADATA_COUNT);
    if (sensors == NULL || visitors == NULL || metadata == NULL) return INVALID_SENSOR_BUFFER;
    *insufficient = source->count > capacity;
    if (*insufficient) return WORLD_OK;
    if (source->count > 0) {
        const int64_t* tokens = source->storage;
        size_t         bytes  = (size_t)source->count * sizeof(int64_t);
        memcpy(sensors->data, tokens, bytes);
        memcpy(visitors->data, tokens + source->capacity, bytes);
    }
    box2d_write_event_metadata(metadata->data, source->count, token, sequence);
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_sensor_copy(value handle, value owner, value token, value ending,
                                       value buffer) {
    CAMLparam5(handle, owner, token, ending, buffer);
    CAMLlocal3(copied, needed, result);
    /* Allocate the result before touching any column or metadata. */
    copied = caml_alloc_1(0, Val_int(0));
    needed = caml_alloc_1(1, Val_int(0));
    result = caml_alloc_1(0, Val_unit);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    const world_control* world        = World_control(handle);
    enum call_result     status       = box2d_world_status(world, Long_val(owner));
    int                  count        = 0;
    bool                 insufficient = false;
    if (status == WORLD_OK) {
        const box2d_event_snapshot* source = sensor_snapshot(world, ending);
        count                              = source->count;
        status =
            copy_snapshot(source, Int64_val(token), world->step_sequence, buffer, &insufficient);
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    value outcome = insufficient ? needed : copied;
    Store_field(outcome, 0, Val_int(count));
    Store_field(result, 0, outcome);
    CAMLreturn(result);
}
