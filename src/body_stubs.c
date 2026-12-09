#include "resource_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <math.h>
#include <stdlib.h>

/* Private Body field and constructor order in box2d.ml. */
_Static_assert(b2_staticBody == 0 && b2_kinematicBody == 1 && b2_dynamicBody == 2,
               "Box2D body kinds must match OCaml constructors");
enum body_config_field {
    BODY_CFG_KIND,
    BODY_CFG_POSITION,
    BODY_CFG_ANGLE,
    BODY_CFG_LINEAR_DAMPING,
    BODY_CFG_ANGULAR_DAMPING,
    BODY_CFG_GRAVITY_SCALE,
    BODY_CFG_MOTION_LOCKS,
    BODY_CFG_SLEEP,
    BODY_CFG_AWAKE,
    BODY_CFG_ENABLED,
    BODY_CFG_BULLET,
};
enum body_scalar_query {
    BODY_ANGULAR_VELOCITY,
    BODY_MASS,
    BODY_INERTIA,
    BODY_LINEAR_DAMPING,
    BODY_ANGULAR_DAMPING,
    BODY_GRAVITY_SCALE
};
enum body_scalar_setting {
    BODY_SET_ANGULAR_VELOCITY,
    BODY_SET_LINEAR_DAMPING,
    BODY_SET_ANGULAR_DAMPING,
    BODY_SET_GRAVITY_SCALE
};
enum body_flag { BODY_AWAKE, BODY_SLEEP_ENABLED, BODY_ENABLED, BODY_BULLET };

static b2MotionLocks read_locks(value locks) {
    return (b2MotionLocks){.linearX  = Bool_val(Field(locks, 0)),
                           .linearY  = Bool_val(Field(locks, 1)),
                           .angularZ = Bool_val(Field(locks, 2))};
}

enum call_result box2d_body_lookup(world_control* world, uint64_t token, box2d_entry** entry) {
    box2d_entry* key = box2d_registry_find(&world->bodies, token);
    if (key == NULL) return BODY_CLOSED;
    if (box2d_registry_find_native(&world->bodies, key->native_id) != key)
        return box2d_registry_inconsistent(world);
    *entry = key;
    return WORLD_OK;
}

enum call_result box2d_body_entry(world_control* world, uint64_t token, body_entry** entry) {
    box2d_entry*     key;
    enum call_result status = box2d_body_lookup(world, token, &key);
    if (status != WORLD_OK) return status;
    status = box2d_world_validate_id(world);
    if (status != WORLD_OK) return status;
    if (!b2Body_IsValid(b2LoadBodyId(key->native_id))) return box2d_registry_inconsistent(world);
    *entry = (body_entry*)key;
    return WORLD_OK;
}

static enum call_result resolve_body(value handle, value owner, value token, b2BodyId* id) {
    world_control*   world  = World_control(handle);
    enum call_result status = box2d_world_status(world, Long_val(owner));
    if (status != WORLD_OK) return status;
    body_entry* entry = NULL;
    status            = box2d_body_entry(world, (uint64_t)Int64_val(token), &entry);
    if (status == WORLD_OK) *id = b2LoadBodyId(entry->identity.native_id);
    return status;
}

static enum call_result open_body(world_control* world, intnat owner, uint64_t token, value cfg) {
    enum call_result status = box2d_world_status(world, owner);
    if (status != WORLD_OK) return status;
    status = box2d_world_validate_id(world);
    if (status != WORLD_OK) return status;
    if (!box2d_registry_reserve(&world->bodies)) return REGISTRY_ALLOCATION_FAILED;
    body_entry* entry = calloc(1, sizeof(*entry));
    if (entry == NULL) return REGISTRY_ALLOCATION_FAILED;

    b2BodyDef def      = b2DefaultBodyDef();
    value     position = Field(cfg, BODY_CFG_POSITION);
    def.type           = (b2BodyType)Int_val(Field(cfg, BODY_CFG_KIND));
    def.position =
        (b2Pos){(float)Double_val(Field(position, 0)), (float)Double_val(Field(position, 1))};
    def.rotation = b2MakeRot((float)Double_val(Field(cfg, BODY_CFG_ANGLE)));
    value opt    = Field(cfg, BODY_CFG_LINEAR_DAMPING);
    if (Is_block(opt)) def.linearDamping = (float)Double_val(Field(opt, 0));
    opt = Field(cfg, BODY_CFG_ANGULAR_DAMPING);
    if (Is_block(opt)) def.angularDamping = (float)Double_val(Field(opt, 0));
    opt = Field(cfg, BODY_CFG_GRAVITY_SCALE);
    if (Is_block(opt)) def.gravityScale = (float)Double_val(Field(opt, 0));
    opt = Field(cfg, BODY_CFG_MOTION_LOCKS);
    if (Is_block(opt)) def.motionLocks = read_locks(Field(opt, 0));
    opt = Field(cfg, BODY_CFG_SLEEP);
    if (Is_block(opt)) def.enableSleep = Bool_val(Field(opt, 0));
    opt = Field(cfg, BODY_CFG_AWAKE);
    if (Is_block(opt)) def.isAwake = Bool_val(Field(opt, 0));
    opt = Field(cfg, BODY_CFG_ENABLED);
    if (Is_block(opt)) def.isEnabled = Bool_val(Field(opt, 0));
    opt = Field(cfg, BODY_CFG_BULLET);
    if (Is_block(opt)) def.isBullet = Bool_val(Field(opt, 0));

    b2BodyId id = b2CreateBody(world->id, &def);
    if (B2_IS_NULL(id)) {
        free(entry);
        return RESOURCE_CREATION_FAILED;
    }
    entry->identity = (box2d_entry){.token = token, .native_id = b2StoreBodyId(id)};
    if (!box2d_registry_insert(&world->bodies, &entry->identity)) {
        /* An ID collision makes individual native destruction unsafe. The world
           still owns all native bodies and can close them in one call. */
        free(entry);
        return box2d_registry_inconsistent(world);
    }
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_body_create(value handle, value owner, value token, value config) {
    CAMLparam4(handle, owner, token, config);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status =
        open_body(World_control(handle), Long_val(owner), (uint64_t)Int64_val(token), config);
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

static enum call_result close_body(world_control* world, intnat owner, uint64_t token) {
    enum call_result status = box2d_world_status(world, owner);
    if (status == WORLD_CLOSED) return WORLD_OK;
    if (status != WORLD_OK) return status;
    body_entry* entry = NULL;
    status            = box2d_body_entry(world, token, &entry);
    if (status == BODY_CLOSED) return WORLD_OK;
    if (status != WORLD_OK) return status;

    b2DestroyBody(b2LoadBodyId(entry->identity.native_id));
    box2d_forget_body_joints(world, entry);
    while (entry->first_shape != NULL)
        box2d_retire_shape(world, entry->first_shape);
    box2d_registry_remove(&world->bodies, &entry->identity);
    free(entry);
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_body_destroy(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    world_control* world = World_control(handle);
    if (world->owner == Long_val(owner) && !atomic_load(&world->live))
        CAMLreturn(Val_int(WORLD_OK));
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status = close_body(world, Long_val(owner), (uint64_t)Int64_val(token));
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_find(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    box2d_gate_leave();
    CAMLreturn(Val_int(status == BODY_CLOSED ? RESOURCE_MISSING : status));
}

CAMLprim value ocaml_box2d_body_kind(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyType       kind = b2_staticBody;
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        kind = b2Body_GetType(id);
        if (kind != b2_staticBody && kind != b2_kinematicBody && kind != b2_dynamicBody)
            status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_int(kind)));
}

CAMLprim value ocaml_box2d_body_set_kind(value handle, value owner, value token, value kind) {
    CAMLparam4(handle, owner, token, kind);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) b2Body_SetType(id, (b2BodyType)Int_val(kind));
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_vector(value handle, value owner, value token, value velocity) {
    CAMLparam4(handle, owner, token, velocity);
    CAMLlocal3(x, y, pair);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2Vec2           vector = b2Vec2_zero;
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        vector = Bool_val(velocity) ? b2Body_GetLinearVelocity(id) : b2Body_GetPosition(id);
        if (!isfinite(vector.x) || !isfinite(vector.y))
            status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    x    = caml_copy_double(vector.x);
    y    = caml_copy_double(vector.y);
    pair = caml_alloc_2(0, x, y);
    CAMLreturn(caml_alloc_1(0, pair));
}

CAMLprim value ocaml_box2d_body_transform(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    CAMLlocal4(x, y, angle, tuple);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2WorldTransform transform = b2WorldTransform_identity;
    float            radians   = 0.0f;
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        transform = b2Body_GetTransform(id);
        if (b2IsValidWorldTransform(transform))
            radians = b2Rot_GetAngle(transform.q);
        else
            status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    x     = caml_copy_double(transform.p.x);
    y     = caml_copy_double(transform.p.y);
    angle = caml_copy_double(radians);
    tuple = caml_alloc_3(0, x, y, angle);
    CAMLreturn(caml_alloc_1(0, tuple));
}

CAMLprim value ocaml_box2d_body_scalar(value handle, value owner, value token, value query) {
    CAMLparam4(handle, owner, token, query);
    CAMLlocal1(result);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    float            scalar = 0.0f;
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        switch (Int_val(query)) {
        case BODY_ANGULAR_VELOCITY:
            scalar = b2Body_GetAngularVelocity(id);
            break;
        case BODY_MASS:
            scalar = b2Body_GetMass(id);
            break;
        case BODY_INERTIA:
            scalar = b2Body_GetRotationalInertia(id);
            break;
        case BODY_LINEAR_DAMPING:
            scalar = b2Body_GetLinearDamping(id);
            break;
        case BODY_ANGULAR_DAMPING:
            scalar = b2Body_GetAngularDamping(id);
            break;
        case BODY_GRAVITY_SCALE:
            scalar = b2Body_GetGravityScale(id);
            break;
        }
        if (!isfinite(scalar)) status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    result = caml_copy_double(scalar);
    CAMLreturn(caml_alloc_1(0, result));
}

CAMLprim value ocaml_box2d_body_set_transform(value handle, value owner, value token, value pose) {
    CAMLparam4(handle, owner, token, pose);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        b2Pos position = {(float)Double_val(Field(pose, 0)), (float)Double_val(Field(pose, 1))};
        b2Body_SetTransform(id, position, b2MakeRot((float)Double_val(Field(pose, 2))));
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_set_linear_velocity(value handle, value owner, value token,
                                                    value velocity) {
    CAMLparam4(handle, owner, token, velocity);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        b2Vec2 vector = {(float)Double_val(Field(velocity, 0)),
                         (float)Double_val(Field(velocity, 1))};
        b2Body_SetLinearVelocity(id, vector);
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_set_scalar(value handle, value owner, value token, value setting,
                                           value input) {
    CAMLparam5(handle, owner, token, setting, input);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        float scalar = (float)Double_val(input);
        switch (Int_val(setting)) {
        case BODY_SET_ANGULAR_VELOCITY:
            b2Body_SetAngularVelocity(id, scalar);
            break;
        case BODY_SET_LINEAR_DAMPING:
            b2Body_SetLinearDamping(id, scalar);
            break;
        case BODY_SET_ANGULAR_DAMPING:
            b2Body_SetAngularDamping(id, scalar);
            break;
        case BODY_SET_GRAVITY_SCALE:
            b2Body_SetGravityScale(id, scalar);
            break;
        }
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_flag(value handle, value owner, value token, value flag) {
    CAMLparam4(handle, owner, token, flag);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    bool             enabled = false;
    enum call_result status  = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        switch (Int_val(flag)) {
        case BODY_AWAKE:
            enabled = b2Body_IsAwake(id);
            break;
        case BODY_SLEEP_ENABLED:
            enabled = b2Body_IsSleepingEnabled(id);
            break;
        case BODY_ENABLED:
            enabled = b2Body_IsEnabled(id);
            break;
        case BODY_BULLET:
            enabled = b2Body_IsBullet(id);
            break;
        }
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_bool(enabled)));
}

CAMLprim value ocaml_box2d_body_set_flag(value handle, value owner, value token, value flag,
                                         value input) {
    CAMLparam5(handle, owner, token, flag, input);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        bool enabled = Bool_val(input);
        switch (Int_val(flag)) {
        case BODY_AWAKE:
            b2Body_SetAwake(id, enabled);
            break;
        case BODY_SLEEP_ENABLED:
            b2Body_EnableSleeping(id, enabled);
            break;
        case BODY_ENABLED:
            if (enabled)
                b2Body_Enable(id);
            else
                b2Body_Disable(id);
            break;
        case BODY_BULLET:
            b2Body_SetBullet(id, enabled);
            break;
        }
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_motion_locks(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    CAMLlocal1(record);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2MotionLocks    locks = {0};
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) locks = b2Body_GetMotionLocks(id);
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    record =
        caml_alloc_3(0, Val_bool(locks.linearX), Val_bool(locks.linearY), Val_bool(locks.angularZ));
    CAMLreturn(caml_alloc_1(0, record));
}

CAMLprim value ocaml_box2d_body_set_motion_locks(value handle, value owner, value token,
                                                 value locks) {
    CAMLparam4(handle, owner, token, locks);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) b2Body_SetMotionLocks(id, read_locks(locks));
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_apply(value handle, value owner, value token, value impulse,
                                      value args) {
    CAMLparam5(handle, owner, token, impulse, args);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        b2Vec2 vector = {(float)Double_val(Field(args, 0)), (float)Double_val(Field(args, 1))};
        b2Pos  point  = {(float)Double_val(Field(args, 2)), (float)Double_val(Field(args, 3))};
        bool   wake   = Bool_val(Field(args, 4));
        if (Bool_val(impulse))
            b2Body_ApplyLinearImpulse(id, vector, point, wake);
        else
            b2Body_ApplyForce(id, vector, point, wake);
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_apply_angular(value handle, value owner, value token, value impulse,
                                              value args) {
    CAMLparam5(handle, owner, token, impulse, args);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) {
        float angular = (float)Double_val(Field(args, 0));
        bool  wake    = Bool_val(Field(args, 1));
        if (Bool_val(impulse))
            b2Body_ApplyAngularImpulse(id, angular, wake);
        else
            b2Body_ApplyTorque(id, angular, wake);
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_body_update_mass(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2BodyId         id;
    enum call_result status = resolve_body(handle, owner, token, &id);
    if (status == WORLD_OK) b2Body_UpdateMassFromShapes(id);
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}
