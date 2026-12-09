#include "world_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <string.h>

/* Field order of Event.Joint_threshold.buffer. */
enum buffer_field { CAPACITY, JOINTS, METADATA, FIELD_COUNT };

/* Under the native gate, before any staged family is published. */
enum call_result box2d_stage_joint_events(world_control* world) {
    b2JointEvents events = b2World_GetJointEvents(world->id);
    if (events.count < 0 || (events.count > 0 && events.jointEvents == NULL))
        return INVALID_JOINT_SNAPSHOT;
    box2d_event_snapshot* next = &world->next_events[EVENT_JOINT_THRESHOLD];
    if (!box2d_reserve_events(next, (size_t)events.count, sizeof(int64_t)))
        return SNAPSHOT_ALLOCATION_FAILED;
    int64_t* joints = next->storage;
    for (int i = 0; i < events.count; ++i) {
        uint64_t           id    = b2StoreJointId(events.jointEvents[i].jointId);
        const box2d_entry* entry = box2d_registry_find_native(&world->joints, id);
        if (entry == NULL || entry->token == 0 || entry->token > INT64_MAX)
            return INVALID_JOINT_SNAPSHOT;
        joints[i] = (int64_t)entry->token;
    }
    next->count = events.count;
    return WORLD_OK;
}

typedef struct {
    intnat   capacity;
    int64_t* joints;
    int64_t* metadata;
} joint_event_buffer;

static bool read_buffer(value buffer, joint_event_buffer* dest) {
    intnat capacity;
    if (!box2d_read_event_capacity(buffer, FIELD_COUNT, sizeof(int64_t), &capacity)) return false;
    const struct caml_ba_array* joints =
        box2d_read_event_column(Field(buffer, JOINTS), CAML_BA_INT64, capacity);
    const struct caml_ba_array* metadata =
        box2d_read_event_column(Field(buffer, METADATA), CAML_BA_INT64, EVENT_METADATA_COUNT);
    if (joints == NULL || metadata == NULL) return false;
    *dest = (joint_event_buffer){
        .capacity = capacity, .joints = joints->data, .metadata = metadata->data};
    return true;
}

bool box2d_joint_event_buffer_valid(value buffer) {
    joint_event_buffer unused;
    return read_buffer(buffer, &unused);
}

CAMLprim value ocaml_box2d_joint_event_count(value handle, value owner) {
    CAMLparam2(handle, owner);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    const world_control* world  = World_control(handle);
    enum call_result     status = box2d_world_status(world, Long_val(owner));
    int count = status == WORLD_OK ? world->events[EVENT_JOINT_THRESHOLD].count : 0;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_int(count)));
}

CAMLprim value ocaml_box2d_joint_event_copy(value handle, value owner, value token, value buffer) {
    CAMLparam4(handle, owner, token, buffer);
    CAMLlocal3(copied, needed, result);
    /* Allocate the result before modifying the destination. */
    copied = caml_alloc_1(0, Val_int(0));
    needed = caml_alloc_1(1, Val_int(0));
    result = caml_alloc_1(0, Val_unit);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    const world_control* world        = World_control(handle);
    enum call_result     status       = box2d_world_status(world, Long_val(owner));
    bool                 insufficient = false;
    int                  count        = 0;
    if (status == WORLD_OK) {
        joint_event_buffer dest;
        if (read_buffer(buffer, &dest)) {
            const box2d_event_snapshot* source = &world->events[EVENT_JOINT_THRESHOLD];
            count                              = source->count;
            insufficient                       = count > dest.capacity;
            if (!insufficient) {
                if (count > 0)
                    memcpy(dest.joints, source->storage, (size_t)count * sizeof(int64_t));
                box2d_write_event_metadata(dest.metadata, count, Int64_val(token),
                                           world->step_sequence);
            }
        } else {
            status = INVALID_JOINT_BUFFER;
        }
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    value outcome = insufficient ? needed : copied;
    Store_field(outcome, 0, Val_int(count));
    Store_field(result, 0, outcome);
    CAMLreturn(result);
}
