#include "native_stubs.h"

#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>

struct box2d_runtime_info box2d_read_runtime_info(void) {
    struct box2d_runtime_info info;
    info.version          = b2GetVersion();
    info.double_precision = b2IsDoublePrecision();
    return info;
}

bool box2d_runtime_is_compatible(struct box2d_runtime_info info) {
    return info.version.major == B2_VERSION_MAJOR && info.version.minor == B2_VERSION_MINOR &&
           info.version.revision == B2_VERSION_REVISION && !info.double_precision;
}

value box2d_copy_runtime_info(struct box2d_runtime_info info) {
    CAMLparam0();
    CAMLlocal1(result);
    result = caml_alloc_tuple(4);
    Store_field(result, 0, Val_int(info.version.major));
    Store_field(result, 1, Val_int(info.version.minor));
    Store_field(result, 2, Val_int(info.version.revision));
    Store_field(result, 3, Val_bool(info.double_precision));
    CAMLreturn(result);
}

CAMLprim value ocaml_box2d_runtime_info(value unit) {
    CAMLparam1(unit);
    if (!box2d_gate_try_enter())
        caml_invalid_argument("Box2d.version: another native call is active");
    struct box2d_runtime_info info = box2d_read_runtime_info();
    box2d_gate_leave();
    CAMLreturn(box2d_copy_runtime_info(info));
}
