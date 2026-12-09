#include "world_control.h"

#include <caml/alloc.h>
#include <caml/bigarray.h>
#include <caml/memory.h>
#include <math.h>
#include <string.h>

#define MOVEMENT_ROW_BYTES (sizeof(int64_t) + 4 * sizeof(float) + sizeof(int32_t))

_Static_assert(sizeof(int64_t) % _Alignof(float) == 0 && sizeof(int64_t) % _Alignof(int32_t) == 0 &&
                   sizeof(float) % _Alignof(int32_t) == 0,
               "movement columns must stay aligned");

typedef struct {
    int64_t* bodies;
    float *  x, *y, *cosine, *sine;
    int32_t* fell_asleep;
} movement_columns;

/* Field order and metadata indices match Event.Movement.buffer in box2d.ml. */
enum buffer_field { CAPACITY, BODIES, X, Y, COSINE, SINE, FELL_ASLEEP, METADATA, FIELD_COUNT };

typedef struct {
    size_t           capacity;
    movement_columns columns;
    int64_t*         metadata;
} movement_destination;

/* Called only for a nonempty snapshot. Column offsets use the allocated capacity. */
static movement_columns snapshot_columns(const box2d_event_snapshot* snapshot) {
    size_t         capacity = snapshot->capacity;
    unsigned char* storage  = snapshot->storage;
    unsigned char* vectors  = storage + capacity * sizeof(int64_t);
    size_t         stride   = capacity * sizeof(float);
    return (movement_columns){.bodies      = (int64_t*)storage,
                              .x           = (float*)vectors,
                              .y           = (float*)(vectors + stride),
                              .cosine      = (float*)(vectors + 2 * stride),
                              .sine        = (float*)(vectors + 3 * stride),
                              .fell_asleep = (int32_t*)(vectors + 4 * stride)};
}

enum call_result box2d_stage_movement(world_control* world) {
    b2BodyEvents events = b2World_GetBodyEvents(world->id);
    if (events.moveCount < 0 || (events.moveCount > 0 && events.moveEvents == NULL))
        return INVALID_MOVEMENT_SNAPSHOT;

    /* Stage the new snapshot so a failed capture cannot replace the old one. */
    box2d_event_snapshot* next = &world->next_events[EVENT_MOVEMENT];
    if (events.moveCount > 0) {
        if (!box2d_reserve_events(next, (size_t)events.moveCount, MOVEMENT_ROW_BYTES))
            return SNAPSHOT_ALLOCATION_FAILED;
        movement_columns columns = snapshot_columns(next);
        for (int i = 0; i < events.moveCount; ++i) {
            const b2BodyMoveEvent* event = &events.moveEvents[i];
            uint64_t               id    = b2StoreBodyId(event->bodyId);
            const box2d_entry*     entry = box2d_registry_find_native(&world->bodies, id);
            b2WorldTransform       pose  = event->transform;
            if (entry == NULL || entry->token == 0 || entry->token > INT64_MAX ||
                !isfinite(pose.p.x) || !isfinite(pose.p.y) || !isfinite(pose.q.c) ||
                !isfinite(pose.q.s))
                return INVALID_MOVEMENT_SNAPSHOT;
            columns.bodies[i]      = (int64_t)entry->token;
            columns.x[i]           = pose.p.x;
            columns.y[i]           = pose.p.y;
            columns.cosine[i]      = pose.q.c;
            columns.sine[i]        = pose.q.s;
            columns.fell_asleep[i] = event->fellAsleep ? 1 : 0;
        }
    }
    next->count = events.moveCount;
    return WORLD_OK;
}

static bool read_destination(value buffer, movement_destination* dest) {
    intnat capacity;
    if (!box2d_read_event_capacity(buffer, FIELD_COUNT, MOVEMENT_ROW_BYTES, &capacity))
        return false;
    const struct caml_ba_array* bodies =
        box2d_read_event_column(Field(buffer, BODIES), CAML_BA_INT64, capacity);
    const struct caml_ba_array* x =
        box2d_read_event_column(Field(buffer, X), CAML_BA_FLOAT32, capacity);
    const struct caml_ba_array* y =
        box2d_read_event_column(Field(buffer, Y), CAML_BA_FLOAT32, capacity);
    const struct caml_ba_array* cosine =
        box2d_read_event_column(Field(buffer, COSINE), CAML_BA_FLOAT32, capacity);
    const struct caml_ba_array* sine =
        box2d_read_event_column(Field(buffer, SINE), CAML_BA_FLOAT32, capacity);
    const struct caml_ba_array* asleep =
        box2d_read_event_column(Field(buffer, FELL_ASLEEP), CAML_BA_INT32, capacity);
    const struct caml_ba_array* metadata =
        box2d_read_event_column(Field(buffer, METADATA), CAML_BA_INT64, EVENT_METADATA_COUNT);
    if (bodies == NULL || x == NULL || y == NULL || cosine == NULL || sine == NULL ||
        asleep == NULL || metadata == NULL)
        return false;
    *dest = (movement_destination){
        .capacity = (size_t)capacity,
        .columns  = {bodies->data, x->data, y->data, cosine->data, sine->data, asleep->data},
        .metadata = metadata->data
    };
    return true;
}

bool box2d_movement_buffer_valid(value buffer) {
    movement_destination unused;
    return read_destination(buffer, &unused);
}

CAMLprim value ocaml_box2d_movement_count(value handle, value owner) {
    CAMLparam2(handle, owner);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    const world_control* world  = World_control(handle);
    enum call_result     status = box2d_world_status(world, Long_val(owner));
    int                  count  = status == WORLD_OK ? world->events[EVENT_MOVEMENT].count : 0;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_int(count)));
}

static void copy_snapshot(const world_control* world, int64_t token, movement_destination dest) {
    const box2d_event_snapshot* snapshot = &world->events[EVENT_MOVEMENT];
    size_t                      count    = (size_t)snapshot->count;
    if (count != 0) {
        movement_columns source = snapshot_columns(snapshot);
        memcpy(dest.columns.bodies, source.bodies, count * sizeof(int64_t));
        memcpy(dest.columns.x, source.x, count * sizeof(float));
        memcpy(dest.columns.y, source.y, count * sizeof(float));
        memcpy(dest.columns.cosine, source.cosine, count * sizeof(float));
        memcpy(dest.columns.sine, source.sine, count * sizeof(float));
        memcpy(dest.columns.fell_asleep, source.fell_asleep, count * sizeof(int32_t));
    }
    box2d_write_event_metadata(dest.metadata, snapshot->count, token, world->step_sequence);
}

CAMLprim value ocaml_box2d_movement_copy(value handle, value owner, value token, value buffer) {
    CAMLparam4(handle, owner, token, buffer);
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
        movement_destination dest;
        if (!read_destination(buffer, &dest)) {
            status = INVALID_MOVEMENT_BUFFER;
        } else {
            count        = world->events[EVENT_MOVEMENT].count;
            insufficient = (size_t)count > dest.capacity;
            if (!insufficient) copy_snapshot(world, Int64_val(token), dest);
        }
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    value outcome = insufficient ? needed : copied;
    Store_field(outcome, 0, Val_int(count));
    Store_field(result, 0, outcome);
    CAMLreturn(result);
}
