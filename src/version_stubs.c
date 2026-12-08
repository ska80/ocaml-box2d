#include <box2d/base.h>
#include <caml/alloc.h>
#include <caml/memory.h>

CAMLprim value ocaml_box2d_runtime_info(value unit) {
    CAMLparam1(unit);
    CAMLlocal1(info);
    b2Version version          = b2GetVersion();
    bool      double_precision = b2IsDoublePrecision();

    info = caml_alloc_tuple(4);
    Store_field(info, 0, Val_int(version.major));
    Store_field(info, 1, Val_int(version.minor));
    Store_field(info, 2, Val_int(version.revision));
    Store_field(info, 3, Val_bool(double_precision));
    CAMLreturn(info);
}
