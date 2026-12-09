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

CAMLprim value ocaml_box2d_test_movement_buffer_valid(value buffer) {
    CAMLparam1(buffer);
    CAMLreturn(Val_bool(box2d_movement_buffer_valid(buffer)));
}
