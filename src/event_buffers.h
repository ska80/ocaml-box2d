#pragma once

#include <caml/bigarray.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    void*  storage;
    size_t capacity;
    int    count;
} box2d_event_snapshot;

/* Native storage operations do not access the OCaml runtime. */
bool box2d_reserve_storage(void** storage, size_t* current_capacity, size_t count,
                           size_t row_bytes);
bool box2d_reserve_events(box2d_event_snapshot* snapshot, size_t count, size_t row_bytes);
void box2d_publish_events(box2d_event_snapshot* current, box2d_event_snapshot* next);
void box2d_clear_events(box2d_event_snapshot* snapshot);

/* A buffer's first field is its capacity. Its last column stores these words. */
enum box2d_event_metadata {
    EVENT_ROW_COUNT,
    EVENT_WORLD_TOKEN,
    EVENT_STEP_SEQUENCE,
    EVENT_METADATA_COUNT
};
bool box2d_read_event_capacity(value buffer, mlsize_t fields, size_t row_bytes, intnat* capacity);
const struct caml_ba_array* box2d_read_column(value column, int kind);
const struct caml_ba_array* box2d_read_event_column(value column, int kind, intnat length);
void box2d_write_event_metadata(int64_t* metadata, intnat count, int64_t world_token,
                                int64_t sequence);
