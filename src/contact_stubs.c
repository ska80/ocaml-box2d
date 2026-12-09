#include "resource_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <math.h>
#include <string.h>

/* Field order of the two contact buffer layouts in Box2d.Event. */
enum hit_field {
    CAPACITY,
    SHAPES_A,
    SHAPES_B,
    POINT_X,
    POINT_Y,
    NORMAL_X,
    NORMAL_Y,
    APPROACH_SPEED,
    HIT_METADATA,
    HIT_FIELDS
};
enum { TOUCH_METADATA = POINT_X, TOUCH_FIELDS = TOUCH_METADATA + 1 };
#define TOUCH_ROW_BYTES (2 * sizeof(int64_t))
#define HIT_ROW_BYTES   (TOUCH_ROW_BYTES + (HIT_METADATA - POINT_X) * sizeof(float))

_Static_assert(sizeof(int64_t) % _Alignof(float) == 0, "hit columns must stay aligned");

static bool stage_begin(const world_control* world, box2d_event_snapshot* next,
                        const b2ContactBeginTouchEvent* events, int count) {
    if (count == 0) return true;
    int64_t* a = next->storage;
    int64_t* b = a + next->capacity;
    for (int i = 0; i < count; ++i) {
        if (!box2d_event_shape_token(world, events[i].shapeIdA, false, &a[i]) ||
            !box2d_event_shape_token(world, events[i].shapeIdB, false, &b[i]))
            return false;
    }
    return true;
}

static bool stage_end(const world_control* world, box2d_event_snapshot* next,
                      const b2ContactEndTouchEvent* events, int count) {
    if (count == 0) return true;
    int64_t* a = next->storage;
    int64_t* b = a + next->capacity;
    for (int i = 0; i < count; ++i) {
        if (!box2d_event_shape_token(world, events[i].shapeIdA, true, &a[i]) ||
            !box2d_event_shape_token(world, events[i].shapeIdB, true, &b[i]))
            return false;
    }
    return true;
}

static bool stage_hit(const world_control* world, box2d_event_snapshot* next,
                      const b2ContactHitEvent* events, int count) {
    if (count == 0) return true;
    size_t   stride         = next->capacity;
    int64_t* a              = next->storage;
    int64_t* b              = a + stride;
    float*   point_x        = (float*)(b + stride);
    float*   point_y        = point_x + stride;
    float*   normal_x       = point_y + stride;
    float*   normal_y       = normal_x + stride;
    float*   approach_speed = normal_y + stride;
    for (int i = 0; i < count; ++i) {
        const b2ContactHitEvent* event = &events[i];
        if (!box2d_event_shape_token(world, event->shapeIdA, false, &a[i]) ||
            !box2d_event_shape_token(world, event->shapeIdB, false, &b[i]) ||
            !isfinite(event->point.x) || !isfinite(event->point.y) || !isfinite(event->normal.x) ||
            !isfinite(event->normal.y) || !isfinite(event->approachSpeed) ||
            event->approachSpeed <= 0.0f)
            return false;
        point_x[i]        = event->point.x;
        point_y[i]        = event->point.y;
        normal_x[i]       = event->normal.x;
        normal_y[i]       = event->normal.y;
        approach_speed[i] = event->approachSpeed;
    }
    return true;
}

enum call_result box2d_stage_contacts(world_control* world) {
    b2ContactEvents events = b2World_GetContactEvents(world->id);
    if (events.beginCount < 0 || events.endCount < 0 || events.hitCount < 0 ||
        (events.beginCount > 0 && events.beginEvents == NULL) ||
        (events.endCount > 0 && events.endEvents == NULL) ||
        (events.hitCount > 0 && events.hitEvents == NULL))
        return INVALID_CONTACT_SNAPSHOT;

    /* Do not read the contact IDs. Even a valid shape pair can have an expired contact ID. */
    box2d_event_snapshot* begin = &world->next_events[EVENT_CONTACT_BEGIN];
    box2d_event_snapshot* end   = &world->next_events[EVENT_CONTACT_END];
    box2d_event_snapshot* hit   = &world->next_events[EVENT_CONTACT_HIT];
    if (!box2d_reserve_events(begin, (size_t)events.beginCount, TOUCH_ROW_BYTES) ||
        !box2d_reserve_events(end, (size_t)events.endCount, TOUCH_ROW_BYTES) ||
        !box2d_reserve_events(hit, (size_t)events.hitCount, HIT_ROW_BYTES))
        return SNAPSHOT_ALLOCATION_FAILED;
    if (!stage_begin(world, begin, events.beginEvents, events.beginCount) ||
        !stage_end(world, end, events.endEvents, events.endCount) ||
        !stage_hit(world, hit, events.hitEvents, events.hitCount))
        return INVALID_CONTACT_SNAPSHOT;
    begin->count = events.beginCount;
    end->count   = events.endCount;
    hit->count   = events.hitCount;
    return WORLD_OK;
}

/* Constructor order of Event.contact_family in box2d.ml. */
static enum box2d_event_family contact_family(value family) {
    switch (Long_val(family)) {
    case 0:
        return EVENT_CONTACT_BEGIN;
    case 1:
        return EVENT_CONTACT_END;
    case 2:
        return EVENT_CONTACT_HIT;
    default:
        return EVENT_FAMILY_COUNT;
    }
}

typedef struct {
    intnat   capacity;
    void*    columns[HIT_METADATA - 1];
    int64_t* metadata;
} contact_destination;

static bool read_destination(value buffer, bool hit, contact_destination* dest) {
    int metadata = hit ? HIT_METADATA : TOUCH_METADATA;
    if (!box2d_read_event_capacity(buffer, hit ? HIT_FIELDS : TOUCH_FIELDS,
                                   hit ? HIT_ROW_BYTES : TOUCH_ROW_BYTES, &dest->capacity))
        return false;
    for (int field = SHAPES_A; field < metadata; ++field) {
        int                         kind = field < POINT_X ? CAML_BA_INT64 : CAML_BA_FLOAT32;
        const struct caml_ba_array* column =
            box2d_read_event_column(Field(buffer, field), kind, dest->capacity);
        if (column == NULL) return false;
        dest->columns[field - 1] = column->data;
    }
    const struct caml_ba_array* column =
        box2d_read_event_column(Field(buffer, metadata), CAML_BA_INT64, EVENT_METADATA_COUNT);
    if (column == NULL) return false;
    dest->metadata = column->data;
    return true;
}

bool box2d_contact_buffer_valid(value buffer, bool hit) {
    contact_destination unused;
    return read_destination(buffer, hit, &unused);
}

CAMLprim value ocaml_box2d_contact_count(value handle, value owner, value family) {
    CAMLparam3(handle, owner, family);
    enum box2d_event_family index = contact_family(family);
    if (index == EVENT_FAMILY_COUNT) CAMLreturn(Val_int(INVALID_CONTACT_BUFFER));
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    const world_control* world  = World_control(handle);
    enum call_result     status = box2d_world_status(world, Long_val(owner));
    int                  count  = status == WORLD_OK ? world->events[index].count : 0;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_int(count)));
}

static void copy_snapshot(const box2d_event_snapshot* source, const contact_destination* dest,
                          bool hit, int64_t token, int64_t sequence) {
    if (source->count > 0) {
        const unsigned char* column   = source->storage;
        int                  metadata = hit ? HIT_METADATA : TOUCH_METADATA;
        for (int field = SHAPES_A; field < metadata; ++field) {
            size_t width = field < POINT_X ? sizeof(int64_t) : sizeof(float);
            memcpy(dest->columns[field - 1], column, (size_t)source->count * width);
            column += source->capacity * width;
        }
    }
    box2d_write_event_metadata(dest->metadata, source->count, token, sequence);
}

CAMLprim value ocaml_box2d_contact_copy(value handle, value owner, value token, value family,
                                        value buffer) {
    CAMLparam5(handle, owner, token, family, buffer);
    CAMLlocal3(copied, needed, result);
    enum box2d_event_family index = contact_family(family);
    if (index == EVENT_FAMILY_COUNT) CAMLreturn(Val_int(INVALID_CONTACT_BUFFER));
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
        contact_destination dest;
        bool                hit = index == EVENT_CONTACT_HIT;
        if (!read_destination(buffer, hit, &dest)) {
            status = INVALID_CONTACT_BUFFER;
        } else {
            const box2d_event_snapshot* source = &world->events[index];
            count                              = source->count;
            insufficient                       = count > dest.capacity;
            if (!insufficient)
                copy_snapshot(source, &dest, hit, Int64_val(token), world->step_sequence);
        }
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    value outcome = insufficient ? needed : copied;
    Store_field(outcome, 0, Val_int(count));
    Store_field(result, 0, outcome);
    CAMLreturn(result);
}
