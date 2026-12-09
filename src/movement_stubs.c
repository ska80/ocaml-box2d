#include "world_control.h"

#include <caml/alloc.h>
#include <caml/bigarray.h>
#include <caml/memory.h>
#include <math.h>
#include <stdlib.h>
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
enum metadata_field { ROW_COUNT, WORLD_TOKEN, STEP_SEQUENCE, METADATA_COUNT };

typedef struct {
    size_t           capacity;
    movement_columns columns;
    int64_t*         metadata;
} movement_destination;

/* Called only for a nonempty snapshot. Column offsets use the allocated capacity. */
static movement_columns snapshot_columns(const box2d_movement_snapshot* snapshot) {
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

static bool reserve(box2d_movement_snapshot* snapshot, size_t count) {
    if (count <= snapshot->capacity) return true;
    const size_t limit = SIZE_MAX / MOVEMENT_ROW_BYTES;
    if (count > limit) return false;
    size_t capacity = snapshot->capacity == 0 ? 16 : snapshot->capacity;
    while (capacity < count) {
        if (capacity > limit / 2) {
            capacity = count;
            break;
        }
        capacity *= 2;
    }
    void* storage = box2d_snapshot_resize(snapshot->storage, capacity * MOVEMENT_ROW_BYTES);
    if (storage == NULL) return false;
    snapshot->storage  = storage;
    snapshot->capacity = capacity;
    return true;
}

enum call_result box2d_capture_movement(world_control* world) {
    b2BodyEvents events = b2World_GetBodyEvents(world->id);
    if (events.moveCount < 0 || (events.moveCount > 0 && events.moveEvents == NULL))
        return INVALID_MOVEMENT_SNAPSHOT;

    /* Stage the new snapshot so a failed capture cannot replace the old one. */
    box2d_movement_snapshot* next = &world->next_movement;
    if (events.moveCount > 0) {
        if (!reserve(next, (size_t)events.moveCount)) return SNAPSHOT_ALLOCATION_FAILED;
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
    next->count                      = events.moveCount;
    box2d_movement_snapshot previous = world->movement;
    world->movement                  = *next;
    world->next_movement             = previous;
    return WORLD_OK;
}

void box2d_clear_movement(world_control* world) {
    free(world->movement.storage);
    free(world->next_movement.storage);
    world->movement      = (box2d_movement_snapshot){0};
    world->next_movement = (box2d_movement_snapshot){0};
}

static const struct caml_ba_array* read_column(value column, int kind, intnat length) {
    /* Typed callers supply a Bigarray. Check its shape before reading data. */
    if (!Is_block(column) || Tag_val(column) != Custom_tag ||
        Wosize_val(column) * sizeof(value) < SIZEOF_BA_ARRAY + sizeof(intnat) + sizeof(value))
        return NULL;
    const struct caml_ba_array* array = Caml_ba_array_val(column);
    if (array->num_dims != 1 || (array->flags & CAML_BA_KIND_MASK) != kind ||
        (array->flags & CAML_BA_LAYOUT_MASK) != CAML_BA_C_LAYOUT || array->dim[0] != length ||
        (length > 0 && array->data == NULL))
        return NULL;
    return array;
}

static bool read_destination(value buffer, movement_destination* dest) {
    if (!Is_block(buffer) || Tag_val(buffer) != 0 || Wosize_val(buffer) != FIELD_COUNT ||
        !Is_long(Field(buffer, CAPACITY)))
        return false;
    intnat capacity = Long_val(Field(buffer, CAPACITY));
    if (capacity < 0 || (uintnat)capacity > (uintnat)Max_long / MOVEMENT_ROW_BYTES) return false;
    const struct caml_ba_array* bodies =
        read_column(Field(buffer, BODIES), CAML_BA_INT64, capacity);
    const struct caml_ba_array* x = read_column(Field(buffer, X), CAML_BA_FLOAT32, capacity);
    const struct caml_ba_array* y = read_column(Field(buffer, Y), CAML_BA_FLOAT32, capacity);
    const struct caml_ba_array* cosine =
        read_column(Field(buffer, COSINE), CAML_BA_FLOAT32, capacity);
    const struct caml_ba_array* sine = read_column(Field(buffer, SINE), CAML_BA_FLOAT32, capacity);
    const struct caml_ba_array* asleep =
        read_column(Field(buffer, FELL_ASLEEP), CAML_BA_INT32, capacity);
    const struct caml_ba_array* metadata =
        read_column(Field(buffer, METADATA), CAML_BA_INT64, METADATA_COUNT);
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
    int                  count  = status == WORLD_OK ? world->movement.count : 0;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_int(count)));
}

static void copy_snapshot(const world_control* world, int64_t token, movement_destination dest) {
    size_t count = (size_t)world->movement.count;
    if (count != 0) {
        movement_columns source = snapshot_columns(&world->movement);
        memcpy(dest.columns.bodies, source.bodies, count * sizeof(int64_t));
        memcpy(dest.columns.x, source.x, count * sizeof(float));
        memcpy(dest.columns.y, source.y, count * sizeof(float));
        memcpy(dest.columns.cosine, source.cosine, count * sizeof(float));
        memcpy(dest.columns.sine, source.sine, count * sizeof(float));
        memcpy(dest.columns.fell_asleep, source.fell_asleep, count * sizeof(int32_t));
    }
    dest.metadata[ROW_COUNT]     = (int64_t)count;
    dest.metadata[WORLD_TOKEN]   = token;
    dest.metadata[STEP_SEQUENCE] = world->step_sequence;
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
            count        = world->movement.count;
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
