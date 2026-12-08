#include "native_stubs.h"

#include <box2d/constants.h>
#include <caml/fail.h>
#include <caml/memory.h>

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
