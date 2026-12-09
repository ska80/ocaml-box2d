#include "world_control.h"

#include <caml/alloc.h>
#include <caml/custom.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/signals.h>
#include <caml/threads.h>
#include <float.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>

/* Matches World.config and World.create_result in box2d.ml. */
enum world_config_field { CFG_GRAVITY, CFG_WORKERS, CFG_SLEEP, CFG_CONTINUOUS };
enum create_result { CREATED, CREATE_BUSY, CREATE_FAILED };

static int live_worlds;

enum call_result box2d_world_status(const world_control* world, intnat owner) {
    if (world->owner != owner) return WORLD_WRONG_DOMAIN;
    if (!atomic_load(&world->live)) return WORLD_CLOSED;
    if (world->failed) return WORLD_FAILED;
    return WORLD_OK;
}

enum call_result box2d_registry_inconsistent(world_control* world) {
    world->failed = true;
    return WORLD_INVALID_ID;
}

enum call_result box2d_world_validate_id(world_control* world) {
    return b2World_IsValid(world->id) ? WORLD_OK : box2d_registry_inconsistent(world);
}

static void clear_world_storage(world_control* world) {
    box2d_clear_retired_shapes(world);
    box2d_registry_clear(&world->shapes);
    box2d_registry_clear(&world->joints);
    box2d_registry_clear(&world->bodies);
    for (int i = 0; i < EVENT_FAMILY_COUNT; ++i) {
        box2d_clear_events(&world->events[i]);
        box2d_clear_events(&world->next_events[i]);
    }
    free(world->transform_storage);
    world->transform_storage  = NULL;
    world->transform_capacity = 0;
    free(world->query_hits.storage);
    free(world->query_overlaps.storage);
    world->query_hits     = (box2d_query_storage){0};
    world->query_overlaps = (box2d_query_storage){0};
}

int box2d_live_world_count(void) {
    return live_worlds;
}

static void finalize_control(value handle) {
    /* Dropping an open world still leaks it. Never call Box2D from the GC. */
    world_control* world = World_control(handle);
    if (world != NULL) {
        clear_world_storage(world);
        free(world);
    }
}

static const struct custom_operations world_ops = {
    .identifier   = "ocaml-box2d.world-control",
    .finalize     = finalize_control,
    .compare      = custom_compare_default,
    .hash         = custom_hash_default,
    .serialize    = custom_serialize_default,
    .deserialize  = custom_deserialize_default,
    .compare_ext  = custom_compare_ext_default,
    .fixed_length = custom_fixed_length_default,
};

CAMLprim value ocaml_box2d_world_alloc(value owner) {
    CAMLparam1(owner);
    CAMLlocal1(handle);
    handle = caml_alloc_custom_mem(&world_ops, sizeof(world_control*), sizeof(world_control));
    World_control(handle) = NULL;
    world_control* world  = malloc(sizeof(*world));
    if (world == NULL) caml_raise_out_of_memory();
    world->owner  = Long_val(owner);
    world->id     = b2_nullWorldId;
    world->failed = false;
    atomic_init(&world->live, false);
    world->bodies         = (box2d_registry){0};
    world->shapes         = (box2d_registry){0};
    world->joints         = (box2d_registry){0};
    world->step_sequence  = 0;
    world->retired_shapes = NULL;
    for (int i = 0; i < EVENT_FAMILY_COUNT; ++i) {
        world->events[i]      = (box2d_event_snapshot){0};
        world->next_events[i] = (box2d_event_snapshot){0};
    }
    world->transform_storage  = NULL;
    world->transform_capacity = 0;
    world->query_hits         = (box2d_query_storage){0};
    world->query_overlaps     = (box2d_query_storage){0};
    World_control(handle)     = world;
    CAMLreturn(handle);
}

CAMLprim value ocaml_box2d_world_max_workers(value unit) {
    (void)unit;
    return Val_int(B2_MAX_WORKERS);
}

CAMLprim value ocaml_box2d_world_open(value handle, value config) {
    CAMLparam2(handle, config);
    CAMLlocal2(info, result);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(CREATE_BUSY));

    struct box2d_runtime_info runtime = box2d_read_runtime_info();
    if (!box2d_runtime_is_compatible(runtime)) {
        box2d_gate_leave();
        info   = box2d_copy_runtime_info(runtime);
        result = caml_alloc_small(1, 0); /* Incompatible_library of runtime_info */
        Store_field(result, 0, info);
        CAMLreturn(result);
    }

    /* The private OCaml config constructor validates the values before they reach here. */
    b2WorldDef def        = b2DefaultWorldDef();
    value      gravity    = Field(config, CFG_GRAVITY);
    value      sleep      = Field(config, CFG_SLEEP);
    value      continuous = Field(config, CFG_CONTINUOUS);
    if (Is_block(gravity)) {
        value pair    = Field(gravity, 0);
        def.gravity.x = (float)Double_val(Field(pair, 0));
        def.gravity.y = (float)Double_val(Field(pair, 1));
    }
    def.workerCount = Int_val(Field(config, CFG_WORKERS));
    if (Is_block(sleep)) def.enableSleep = Bool_val(Field(sleep, 0));
    if (Is_block(continuous)) def.enableContinuous = Bool_val(Field(continuous, 0));

    b2WorldId          id     = b2CreateWorld(&def);
    enum create_result status = CREATE_FAILED;
    if (B2_IS_NON_NULL(id)) {
        world_control* world = World_control(handle);
        world->id            = id;
        atomic_store(&world->live, true);
        ++live_worlds;
        status = CREATED;
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

static void close_world(world_control* world) {
    if (!atomic_load(&world->live)) return;

    if (b2World_IsValid(world->id)) b2DestroyWorld(world->id);
    clear_world_storage(world);
    world->id = b2_nullWorldId;
    atomic_store(&world->live, false);
    --live_worlds;
}

CAMLprim value ocaml_box2d_world_destroy(value handle, value owner) {
    CAMLparam2(handle, owner);
    world_control* world = World_control(handle);
    /* An already closed handle needs no native operation. */
    if (world->owner == Long_val(owner) && !atomic_load(&world->live))
        CAMLreturn(Val_int(WORLD_OK));
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status = WORLD_WRONG_DOMAIN;
    if (world->owner == Long_val(owner)) {
        close_world(world);
        status = WORLD_OK;
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_world_cleanup(value handle, value owner) {
    CAMLparam2(handle, owner);
    world_control* world = World_control(handle);
    if (world->owner != Long_val(owner)) CAMLreturn(Val_int(WORLD_WRONG_DOMAIN));
    /* Only World.with_world on the owner domain can wait. Never wait for the
       gate if creation failed or the caller already closed the world. */
    if (atomic_load(&world->live)) {
        if (box2d_gate_try_enter()) {
            close_world(world);
            box2d_gate_leave();
        } else {
            caml_enter_blocking_section_no_pending();
            box2d_gate_enter_cleanup();
            close_world(world);
            box2d_gate_leave();
            caml_acquire_runtime_system();
        }
    }
    CAMLreturn(Val_int(WORLD_OK));
}

static enum call_result advance_world(world_control* world, intnat owner, double seconds,
                                      intnat substeps) {
    enum call_result status = box2d_world_status(world, owner);
    if (status != WORLD_OK) return status;
    if (substeps < 1 || substeps > 64) return WORLD_INVALID_SUBSTEPS;
    if (!isfinite(seconds) || seconds <= 0.0 || seconds > FLT_MAX) return WORLD_INVALID_DT;

    float dt = (float)seconds;
    if (dt <= 0.0f) return WORLD_INVALID_DT;
    /* Box2D derives inv_dt and inv_h in single precision. Check both before advancing. */
    double inv_dt = 1.0 / (double)dt;
    if (inv_dt > FLT_MAX || (double)(float)inv_dt * (double)substeps > FLT_MAX)
        return WORLD_INVALID_DT;
    status = box2d_world_validate_id(world);
    if (status != WORLD_OK) return status;
    if (world->step_sequence == INT64_MAX) return STEP_SEQUENCE_LIMIT;
    b2World_Step(world->id, dt, (int)substeps);
    ++world->step_sequence;
    status = box2d_stage_movement(world);
    if (status == WORLD_OK) status = box2d_stage_sensors(world);
    if (status == WORLD_OK) status = box2d_stage_contacts(world);
    if (status == WORLD_OK) status = box2d_stage_joint_events(world);
    if (status != WORLD_OK) {
        world->failed = true;
        return status;
    }
    for (int i = 0; i < EVENT_FAMILY_COUNT; ++i)
        box2d_publish_events(&world->events[i], &world->next_events[i]);
    box2d_clear_retired_shapes(world);
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_world_step_sequence(value handle, value owner) {
    CAMLparam2(handle, owner);
    CAMLlocal1(result);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    const world_control* world      = World_control(handle);
    bool                 owns_world = world->owner == Long_val(owner);
    int64_t              sequence   = owns_world ? world->step_sequence : 0;
    box2d_gate_leave();
    if (!owns_world) CAMLreturn(Val_int(WORLD_WRONG_DOMAIN));
    result = caml_copy_int64(sequence);
    CAMLreturn(caml_alloc_1(0, result));
}

CAMLprim value ocaml_box2d_world_step(value handle, value owner, value dt, value substeps) {
    CAMLparam4(handle, owner, dt, substeps);
    world_control* world   = World_control(handle);
    intnat         caller  = Long_val(owner);
    double         seconds = Double_val(dt);
    intnat         count   = Long_val(substeps);

    /* Releasing the runtime can raise through a pending signal. Do not hold
       the gate until the runtime is released, or while reacquiring it. */
    caml_release_runtime_system();
    enum call_result status = WORLD_BUSY;
    if (box2d_gate_try_enter()) {
        status = advance_world(world, caller, seconds, count);
        box2d_gate_leave();
    }
    caml_acquire_runtime_system();
    CAMLreturn(Val_int(status));
}
