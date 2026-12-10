#define _POSIX_C_SOURCE 200809L
#include "perf_clock.h"
#include "world_control.h"

/* Private linker wrappers, present only in the benchmark executable. */
static _Thread_local uint64_t step_end;
static _Thread_local uint64_t native_time;
static _Thread_local uint64_t capture_time;
static _Thread_local uint64_t growth_count;
static _Thread_local uint64_t growth_bytes;
static _Thread_local uint64_t growth_time;

void  __real_b2World_Step(b2WorldId world, float dt, int substeps);
void  __real_box2d_clear_retired_shapes(world_control* world);
void* __real_box2d_snapshot_resize(void* storage, size_t bytes);

void __wrap_b2World_Step(b2WorldId world, float dt, int substeps) {
    uint64_t start = perf_now_ns();
    __real_b2World_Step(world, dt, substeps);
    step_end    = perf_now_ns();
    native_time = step_end - start;
}

void __wrap_box2d_clear_retired_shapes(world_control* world) {
    __real_box2d_clear_retired_shapes(world);
    if (step_end != 0) {
        /* World.step calls this after staging and publishing every family. */
        capture_time = perf_now_ns() - step_end;
        step_end     = 0;
    }
}

void* __wrap_box2d_snapshot_resize(void* storage, size_t bytes) {
    uint64_t start  = perf_now_ns();
    void*    result = __real_box2d_snapshot_resize(storage, bytes);
    growth_time += perf_now_ns() - start;
    ++growth_count;
    growth_bytes += bytes;
    return result;
}

static value immediate(uint64_t number) {
    return number <= (uint64_t)Max_long ? Val_long((intnat)number) : Val_int(-1);
}

/* These helpers return immediates. They neither allocate nor release the runtime. */
CAMLprim value ocaml_box2d_bench_clock(value unit) {
    (void)unit;
    return immediate(perf_now_ns());
}

CAMLprim value ocaml_box2d_bench_counter(value counter) {
    switch (Int_val(counter)) {
    case 0:
        return immediate(native_time);
    case 1:
        return immediate(capture_time);
    case 2:
        return immediate(growth_count);
    case 3:
        return immediate(growth_bytes);
    case 4:
        return immediate(growth_time);
    default:
        return Val_int(-1);
    }
}

CAMLprim value ocaml_box2d_bench_native_bytes(value unit) {
    (void)unit;
    return immediate(b2GetByteCount());
}
