#include "resource_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <string.h>

/* Transform_buffer.t field order in box2d.ml. */
enum buffer_field { CAPACITY, BODIES, X, Y, COSINE, SINE, METADATA, FIELD_COUNT };
#define ROW_BYTES (sizeof(int64_t) + 4 * sizeof(float))

typedef struct {
    intnat         capacity;
    intnat         count;
    const int64_t* tokens;
    int64_t*       bodies;
    float *        x, *y, *cosine, *sine;
    int64_t*       metadata;
} transform_buffers;

/* Each row holds an ID until its validated transform replaces it. This storage
   belongs to the world, never to a Bigarray. */
typedef union {
    b2BodyId         id;
    b2WorldTransform pose;
} transform_row;

static bool overlaps(const void* a, size_t a_bytes, const void* b, size_t b_bytes) {
    if (a_bytes == 0 || b_bytes == 0) return false;
    uintptr_t first = (uintptr_t)a, second = (uintptr_t)b;
    /* Use distances instead of adding sizes to addresses. */
    return first <= second ? second - first < a_bytes : first - second < b_bytes;
}

static enum call_result read_buffers(value tokens, value buffer, transform_buffers* dest) {
    const struct caml_ba_array* input = box2d_read_column(tokens, CAML_BA_INT64);
    if (input == NULL || (uintnat)input->dim[0] > (uintnat)Max_long / sizeof(int64_t))
        return INVALID_TRANSFORM_BUFFER;
    intnat capacity;
    if (!box2d_read_event_capacity(buffer, FIELD_COUNT, ROW_BYTES, &capacity))
        return INVALID_TRANSFORM_BUFFER;

    void*  columns[FIELD_COUNT];
    size_t input_bytes = (size_t)input->dim[0] * sizeof(int64_t);
    for (int field = BODIES; field <= METADATA; ++field) {
        bool                        wide   = field == BODIES || field == METADATA;
        intnat                      length = field == METADATA ? EVENT_METADATA_COUNT : capacity;
        const struct caml_ba_array* column = box2d_read_event_column(
            Field(buffer, field), wide ? CAML_BA_INT64 : CAML_BA_FLOAT32, length);
        if (column == NULL) return INVALID_TRANSFORM_BUFFER;
        size_t width = wide ? sizeof(int64_t) : sizeof(float);
        if (overlaps(input->data, input_bytes, column->data, (size_t)length * width))
            return OVERLAPPING_TRANSFORM_BUFFERS;
        columns[field] = column->data;
    }
    *dest = (transform_buffers){.capacity = capacity,
                                .count    = input->dim[0],
                                .tokens   = input->data,
                                .bodies   = columns[BODIES],
                                .x        = columns[X],
                                .y        = columns[Y],
                                .cosine   = columns[COSINE],
                                .sine     = columns[SINE],
                                .metadata = columns[METADATA]};
    return WORLD_OK;
}

enum call_result box2d_transform_buffer_status(value tokens, value buffer) {
    transform_buffers unused;
    return read_buffers(tokens, buffer, &unused);
}

static enum call_result read_transforms(world_control* world, const transform_buffers* dest,
                                        int64_t token) {
    if (dest->count > 0) {
        size_t count = (size_t)dest->count;
        if (!box2d_reserve_storage(&world->transform_storage, &world->transform_capacity, count,
                                   sizeof(transform_row)))
            return TRANSFORM_ALLOCATION_FAILED;
        transform_row* rows = world->transform_storage;
        /* Reject stale or foreign tokens before any native operation. */
        for (size_t i = 0; i < count; ++i) {
            box2d_entry*     entry;
            enum call_result status = box2d_body_lookup(world, (uint64_t)dest->tokens[i], &entry);
            if (status != WORLD_OK) return status;
            rows[i].id = b2LoadBodyId(entry->native_id);
        }
        enum call_result status = box2d_world_validate_id(world);
        if (status != WORLD_OK) return status;
        for (size_t i = 0; i < count; ++i) {
            b2BodyId id = rows[i].id;
            if (!b2Body_IsValid(id)) return box2d_registry_inconsistent(world);
            b2WorldTransform pose = b2Body_GetTransform(id);
            if (!b2IsValidWorldTransform(pose)) return box2d_registry_inconsistent(world);
            rows[i].pose = pose;
        }
        memcpy(dest->bodies, dest->tokens, count * sizeof(int64_t));
        for (size_t i = 0; i < count; ++i) {
            b2WorldTransform pose = rows[i].pose;
            dest->x[i]            = pose.p.x;
            dest->y[i]            = pose.p.y;
            dest->cosine[i]       = pose.q.c;
            dest->sine[i]         = pose.q.s;
        }
    }
    box2d_write_event_metadata(dest->metadata, dest->count, token, world->step_sequence);
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_transform_read(value handle, value owner, value token, value tokens,
                                          value buffer) {
    CAMLparam5(handle, owner, token, tokens, buffer);
    CAMLlocal3(copied, needed, result);
    /* No OCaml allocation after starting a write. */
    copied = caml_alloc_1(0, Val_int(0));
    needed = caml_alloc_1(1, Val_int(0));
    result = caml_alloc_1(0, Val_unit);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    world_control*   world        = World_control(handle);
    enum call_result status       = box2d_world_status(world, Long_val(owner));
    intnat           count        = 0;
    bool             insufficient = false;
    if (status == WORLD_OK) {
        transform_buffers dest;
        status = read_buffers(tokens, buffer, &dest);
        if (status == WORLD_OK) {
            count        = dest.count;
            insufficient = count > dest.capacity;
            if (!insufficient) status = read_transforms(world, &dest, Int64_val(token));
        }
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    value outcome = insufficient ? needed : copied;
    Store_field(outcome, 0, Val_long(count));
    Store_field(result, 0, outcome);
    CAMLreturn(result);
}
