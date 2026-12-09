#include "world_control.h"

#include <stdlib.h>

bool box2d_reserve_storage(void** storage, size_t* current_capacity, size_t count,
                           size_t row_bytes) {
    if (count <= *current_capacity) return true;
    if (row_bytes == 0) return false;
    const size_t limit = SIZE_MAX / row_bytes;
    if (count > limit) return false;
    size_t capacity = *current_capacity == 0 ? (limit < 16 ? count : 16) : *current_capacity;
    while (capacity < count) {
        if (capacity > limit / 2) {
            capacity = count;
            break;
        }
        capacity *= 2;
    }
    void* resized = box2d_snapshot_resize(*storage, capacity * row_bytes);
    if (resized == NULL) return false;
    *storage          = resized;
    *current_capacity = capacity;
    return true;
}

bool box2d_reserve_events(box2d_event_snapshot* snapshot, size_t count, size_t row_bytes) {
    return box2d_reserve_storage(&snapshot->storage, &snapshot->capacity, count, row_bytes);
}

void box2d_publish_events(box2d_event_snapshot* current, box2d_event_snapshot* next) {
    box2d_event_snapshot previous = *current;
    *current                      = *next;
    *next                         = previous;
}

void box2d_clear_events(box2d_event_snapshot* snapshot) {
    free(snapshot->storage);
    *snapshot = (box2d_event_snapshot){0};
}

bool box2d_read_event_capacity(value buffer, mlsize_t fields, size_t row_bytes, intnat* capacity) {
    if (!Is_block(buffer) || Tag_val(buffer) != 0 || Wosize_val(buffer) != fields ||
        !Is_long(Field(buffer, 0)))
        return false;
    intnat n = Long_val(Field(buffer, 0));
    if (row_bytes == 0 || n < 0 || (uintnat)n > (uintnat)Max_long / row_bytes) return false;
    *capacity = n;
    return true;
}

const struct caml_ba_array* box2d_read_column(value column, int kind) {
    /* Typed callers supply a Bigarray. Check its shape before reading data. */
    if (!Is_block(column) || Tag_val(column) != Custom_tag ||
        Wosize_val(column) * sizeof(value) < SIZEOF_BA_ARRAY + sizeof(intnat) + sizeof(value))
        return NULL;
    const struct caml_ba_array* array = Caml_ba_array_val(column);
    if (array->num_dims != 1 || (array->flags & CAML_BA_KIND_MASK) != kind ||
        (array->flags & CAML_BA_LAYOUT_MASK) != CAML_BA_C_LAYOUT || array->dim[0] < 0 ||
        (array->dim[0] > 0 && array->data == NULL))
        return NULL;
    return array;
}

const struct caml_ba_array* box2d_read_event_column(value column, int kind, intnat length) {
    const struct caml_ba_array* array = box2d_read_column(column, kind);
    return array != NULL && array->dim[0] == length ? array : NULL;
}

void box2d_write_event_metadata(int64_t* metadata, intnat count, int64_t world_token,
                                int64_t sequence) {
    metadata[EVENT_ROW_COUNT]     = count;
    metadata[EVENT_WORLD_TOKEN]   = world_token;
    metadata[EVENT_STEP_SEQUENCE] = sequence;
}
