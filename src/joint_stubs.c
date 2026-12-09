#include "joint_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <math.h>
#include <stdlib.h>

/* Field order of Joint.common_config and Joint.Distance.config. */
enum common_field { FRAME_A, FRAME_B, COLLIDE_CONNECTED };
enum distance_field { COMMON, REST_LENGTH, SPRING, LIMITS, MOTOR };
/* Joint.Distance.feature and feature_query, respectively. */
enum distance_feature { DISTANCE_SPRING, DISTANCE_LIMITS, DISTANCE_MOTOR };

struct joint_link {
    joint_entry* joint;
    joint_link*  next;
    joint_link** previous_slot;
};

struct joint_entry {
    box2d_entry identity;
    b2JointType type;
    body_entry* a;
    body_entry* b;
    joint_link  a_link;
    joint_link  b_link;
};

static void attach(joint_link* link, body_entry* body, joint_entry* joint) {
    link->joint         = joint;
    link->next          = body->first_joint;
    link->previous_slot = &body->first_joint;
    if (link->next != NULL) link->next->previous_slot = &link->next;
    body->first_joint = link;
}

static void detach(joint_link* link) {
    *link->previous_slot = link->next;
    if (link->next != NULL) link->next->previous_slot = link->previous_slot;
}

static void forget_joint(world_control* world, joint_entry* joint) {
    detach(&joint->a_link);
    detach(&joint->b_link);
    box2d_registry_remove(&world->joints, &joint->identity);
    free(joint);
}

void box2d_forget_body_joints(world_control* world, body_entry* body) {
    while (body->first_joint != NULL)
        forget_joint(world, body->first_joint->joint);
}

static b2Transform read_frame(value data) {
    return (b2Transform){
        .p = {(float)Double_val(Field(data, 0)), (float)Double_val(Field(data, 1))},
        .q = b2MakeRot((float)Double_val(Field(data, 2)))
    };
}

bool box2d_fill_joint_def(b2JointDef* def, joint_endpoints ends, value config) {
    def->bodyIdA = b2LoadBodyId(ends.a->identity.native_id);
    def->bodyIdB = b2LoadBodyId(ends.b->identity.native_id);
    value a = Field(config, FRAME_A), b = Field(config, FRAME_B);
    value collide = Field(config, COLLIDE_CONNECTED);
    if (Is_block(a)) def->localFrameA = read_frame(Field(a, 0));
    if (Is_block(b)) def->localFrameB = read_frame(Field(b, 0));
    if (Is_block(collide)) def->collideConnected = Bool_val(Field(collide, 0));
    return b2IsValidTransform(def->localFrameA) && b2IsValidTransform(def->localFrameB);
}

/* Both body tokens must resolve before making any native validity calls. */
enum call_result box2d_prepare_joint(world_control* world, intnat owner, value bodies,
                                     joint_endpoints* ends) {
    enum call_result status = box2d_world_status(world, owner);
    if (status != WORLD_OK) return status;
    uint64_t token_a = (uint64_t)Int64_val(Field(bodies, 0));
    uint64_t token_b = (uint64_t)Int64_val(Field(bodies, 1));
    if (token_a == token_b) return SAME_JOINT_BODY;
    box2d_entry *key_a, *key_b;
    status = box2d_body_lookup(world, token_a, &key_a);
    if (status != WORLD_OK) return status;
    status = box2d_body_lookup(world, token_b, &key_b);
    if (status != WORLD_OK) return status;
    status = box2d_world_validate_id(world);
    if (status != WORLD_OK) return status;
    if (!b2Body_IsValid(b2LoadBodyId(key_a->native_id)) ||
        !b2Body_IsValid(b2LoadBodyId(key_b->native_id)))
        return box2d_registry_inconsistent(world);
    *ends = (joint_endpoints){(body_entry*)key_a, (body_entry*)key_b};
    return WORLD_OK;
}

static bool matches_joint(const world_control* world, const joint_entry* joint, b2JointId id) {
    return b2Joint_IsValid(id) && b2Joint_GetType(id) == joint->type &&
           b2StoreWorldId(b2Joint_GetWorld(id)) == b2StoreWorldId(world->id) &&
           b2StoreBodyId(b2Joint_GetBodyA(id)) == joint->a->identity.native_id &&
           b2StoreBodyId(b2Joint_GetBodyB(id)) == joint->b->identity.native_id;
}

joint_entry* box2d_reserve_joint(world_control* world, joint_endpoints ends, b2JointType type,
                                 uint64_t token) {
    if (!box2d_registry_reserve(&world->joints)) return NULL;
    joint_entry* joint = malloc(sizeof(*joint));
    if (joint != NULL)
        *joint =
            (joint_entry){.identity = {.token = token}, .type = type, .a = ends.a, .b = ends.b};
    return joint;
}

enum call_result box2d_register_joint(world_control* world, joint_entry* joint, b2JointId id) {
    if (B2_IS_NULL(id)) {
        free(joint);
        return RESOURCE_CREATION_FAILED;
    }
    joint->identity.native_id = b2StoreJointId(id);
    if (!matches_joint(world, joint, id) ||
        !box2d_registry_insert(&world->joints, &joint->identity)) {
        /* Individual native cleanup is unsafe if the ID is inconsistent. */
        free(joint);
        return box2d_registry_inconsistent(world);
    }
    attach(&joint->a_link, joint->a, joint);
    attach(&joint->b_link, joint->b, joint);
    return WORLD_OK;
}

static enum call_result open_distance(world_control* world, intnat owner, uint64_t token,
                                      value bodies, value config) {
    joint_endpoints  ends   = {0};
    enum call_result status = box2d_prepare_joint(world, owner, bodies, &ends);
    if (status != WORLD_OK) return status;
    b2DistanceJointDef def = b2DefaultDistanceJointDef();
    if (!box2d_fill_joint_def(&def.base, ends, Field(config, COMMON))) return INVALID_JOINT_FRAME;
    value length = Field(config, REST_LENGTH);
    if (Is_block(length)) def.length = (float)Double_val(Field(length, 0));
    value spring = Field(config, SPRING), limits = Field(config, LIMITS),
          motor = Field(config, MOTOR);
    if (Is_block(spring)) {
        value s              = Field(spring, 0);
        def.enableSpring     = true;
        def.hertz            = (float)Double_val(Field(s, 0));
        def.dampingRatio     = (float)Double_val(Field(s, 1));
        def.lowerSpringForce = (float)Double_val(Field(s, 2));
        def.upperSpringForce = (float)Double_val(Field(s, 3));
    }
    if (Is_block(limits)) {
        value l         = Field(limits, 0);
        def.enableLimit = true;
        def.minLength   = (float)Double_val(Field(l, 0));
        def.maxLength   = (float)Double_val(Field(l, 1));
    }
    if (Is_block(motor)) {
        value m           = Field(motor, 0);
        def.enableMotor   = true;
        def.motorSpeed    = (float)Double_val(Field(m, 0));
        def.maxMotorForce = (float)Double_val(Field(m, 1));
    }
    joint_entry* joint = box2d_reserve_joint(world, ends, b2_distanceJoint, token);
    if (joint == NULL) return REGISTRY_ALLOCATION_FAILED;
    return box2d_register_joint(world, joint, b2CreateDistanceJoint(world->id, &def));
}

CAMLprim value ocaml_box2d_distance_create(value handle, value owner, value token, value bodies,
                                           value config) {
    CAMLparam5(handle, owner, token, bodies, config);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status = open_distance(World_control(handle), Long_val(owner),
                                            (uint64_t)Int64_val(token), bodies, config);
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

static enum call_result resolve_joint(value handle, value owner, value token, b2JointId* id,
                                      joint_entry** entry) {
    world_control*   world  = World_control(handle);
    enum call_result status = box2d_world_status(world, Long_val(owner));
    if (status != WORLD_OK) return status;
    box2d_entry* key = box2d_registry_find(&world->joints, (uint64_t)Int64_val(token));
    if (key == NULL) return JOINT_CLOSED;
    if (box2d_registry_find_native(&world->joints, key->native_id) != key)
        return box2d_registry_inconsistent(world);
    status = box2d_world_validate_id(world);
    if (status != WORLD_OK) return status;
    joint_entry* joint = (joint_entry*)key;
    *id                = b2LoadJointId(key->native_id);
    if (!matches_joint(world, joint, *id)) return box2d_registry_inconsistent(world);
    if (entry != NULL) *entry = joint;
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_joint_find(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = resolve_joint(handle, owner, token, &id, NULL);
    box2d_gate_leave();
    CAMLreturn(Val_int(status == JOINT_CLOSED ? RESOURCE_MISSING : status));
}

CAMLprim value ocaml_box2d_joint_destroy(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    world_control* world = World_control(handle);
    if (world->owner == Long_val(owner) && !atomic_load(&world->live))
        CAMLreturn(Val_int(WORLD_OK));
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    joint_entry*     joint;
    enum call_result status = resolve_joint(handle, owner, token, &id, &joint);
    if (status == WORLD_OK) {
        b2DestroyJoint(id);
        forget_joint(world, joint);
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status == JOINT_CLOSED ? WORLD_OK : status));
}

CAMLprim value ocaml_box2d_joint_is_kind(value handle, value owner, value token, value kind) {
    CAMLparam4(handle, owner, token, kind);
    b2JointType expected;
    switch (Long_val(kind)) {
    case JOINT_DISTANCE:
        expected = b2_distanceJoint;
        break;
    case JOINT_REVOLUTE:
        expected = b2_revoluteJoint;
        break;
    case JOINT_PRISMATIC:
        expected = b2_prismaticJoint;
        break;
    case JOINT_WELD:
        expected = b2_weldJoint;
        break;
    case JOINT_WHEEL:
        expected = b2_wheelJoint;
        break;
    case JOINT_MOTOR:
        expected = b2_motorJoint;
        break;
    default:
        CAMLreturn(Val_int(WRONG_JOINT_KIND));
    }
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    joint_entry*     joint;
    enum call_result status  = resolve_joint(handle, owner, token, &id, &joint);
    bool             matches = status == WORLD_OK && joint->type == expected;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_bool(matches)));
}

CAMLprim value ocaml_box2d_joint_bodies(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    CAMLlocal3(a, b, pair);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    joint_entry*     joint;
    enum call_result status  = resolve_joint(handle, owner, token, &id, &joint);
    int64_t          token_a = status == WORLD_OK ? (int64_t)joint->a->identity.token : 0;
    int64_t          token_b = status == WORLD_OK ? (int64_t)joint->b->identity.token : 0;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    a    = caml_copy_int64(token_a);
    b    = caml_copy_int64(token_b);
    pair = caml_alloc_2(0, a, b);
    CAMLreturn(caml_alloc_1(0, pair));
}

CAMLprim value ocaml_box2d_joint_local_frame(value handle, value owner, value token, value second) {
    CAMLparam4(handle, owner, token, second);
    CAMLlocal4(x, y, angle, frame);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    b2Transform      local   = b2Transform_identity;
    float            radians = 0.0f;
    enum call_result status  = resolve_joint(handle, owner, token, &id, NULL);
    if (status == WORLD_OK) {
        local = Bool_val(second) ? b2Joint_GetLocalFrameB(id) : b2Joint_GetLocalFrameA(id);
        if (b2IsValidTransform(local))
            radians = b2Rot_GetAngle(local.q);
        else
            status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    x     = caml_copy_double(local.p.x);
    y     = caml_copy_double(local.p.y);
    angle = caml_copy_double(radians);
    frame = caml_alloc_3(0, x, y, angle);
    CAMLreturn(caml_alloc_1(0, frame));
}

CAMLprim value ocaml_box2d_joint_set_local_frame(value handle, value owner, value token,
                                                 value second, value frame) {
    CAMLparam5(handle, owner, token, second, frame);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = resolve_joint(handle, owner, token, &id, NULL);
    if (status == WORLD_OK) {
        b2Transform local = read_frame(frame);
        if (!b2IsValidTransform(local))
            status = INVALID_JOINT_FRAME;
        else if (Bool_val(second))
            b2Joint_SetLocalFrameB(id, local);
        else
            b2Joint_SetLocalFrameA(id, local);
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_joint_collide(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status  = resolve_joint(handle, owner, token, &id, NULL);
    bool             collide = status == WORLD_OK && b2Joint_GetCollideConnected(id);
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    CAMLreturn(caml_alloc_1(0, Val_bool(collide)));
}

CAMLprim value ocaml_box2d_joint_set_collide(value handle, value owner, value token,
                                             value collide) {
    CAMLparam4(handle, owner, token, collide);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = resolve_joint(handle, owner, token, &id, NULL);
    if (status == WORLD_OK) b2Joint_SetCollideConnected(id, Bool_val(collide));
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_joint_wake_bodies(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = resolve_joint(handle, owner, token, &id, NULL);
    if (status == WORLD_OK) b2Joint_WakeBodies(id);
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_joint_threshold(value handle, value owner, value token, value torque) {
    CAMLparam4(handle, owner, token, torque);
    CAMLlocal1(result);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    float            threshold = 0.0f;
    enum call_result status    = resolve_joint(handle, owner, token, &id, NULL);
    if (status == WORLD_OK) {
        threshold =
            Bool_val(torque) ? b2Joint_GetTorqueThreshold(id) : b2Joint_GetForceThreshold(id);
        if (!isfinite(threshold) || threshold < 0.0f)
            status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    result = caml_copy_double(threshold);
    CAMLreturn(caml_alloc_1(0, result));
}

CAMLprim value ocaml_box2d_joint_set_threshold(value handle, value owner, value token, value torque,
                                               value threshold) {
    CAMLparam5(handle, owner, token, torque, threshold);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = resolve_joint(handle, owner, token, &id, NULL);
    if (status == WORLD_OK) {
        float limit = (float)Double_val(threshold);
        if (Bool_val(torque))
            b2Joint_SetTorqueThreshold(id, limit);
        else
            b2Joint_SetForceThreshold(id, limit);
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

enum call_result box2d_resolve_typed_joint(value handle, value owner, value token,
                                           b2JointType expected, b2JointId* id) {
    joint_entry*     joint;
    enum call_result status = resolve_joint(handle, owner, token, id, &joint);
    if (status == WORLD_OK && joint->type != expected) return WRONG_JOINT_KIND;
    return status;
}

static enum call_result resolve_distance(value handle, value owner, value token, b2JointId* id) {
    return box2d_resolve_typed_joint(handle, owner, token, b2_distanceJoint, id);
}

CAMLprim value ocaml_box2d_distance_length(value handle, value owner, value token, value current) {
    CAMLparam4(handle, owner, token, current);
    CAMLlocal1(length);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    float            m      = 0.0f;
    enum call_result status = resolve_distance(handle, owner, token, &id);
    if (status == WORLD_OK) {
        m = Bool_val(current) ? b2DistanceJoint_GetCurrentLength(id)
                              : b2DistanceJoint_GetRestLength(id);
        if (!isfinite(m)) status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    length = caml_copy_double(m);
    CAMLreturn(caml_alloc_1(0, length));
}

CAMLprim value ocaml_box2d_distance_set_length(value handle, value owner, value token,
                                               value length) {
    CAMLparam4(handle, owner, token, length);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = resolve_distance(handle, owner, token, &id);
    if (status == WORLD_OK) b2DistanceJoint_SetRestLength(id, (float)Double_val(length));
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

static void set_feature(b2JointId id, value feature) {
    value option  = Field(feature, 0);
    bool  enabled = Is_block(option);
    value data    = enabled ? Field(option, 0) : Val_unit;
    switch (Tag_val(feature)) {
    case DISTANCE_SPRING:
        if (enabled) {
            b2DistanceJoint_SetSpringHertz(id, (float)Double_val(Field(data, 0)));
            b2DistanceJoint_SetSpringDampingRatio(id, (float)Double_val(Field(data, 1)));
            b2DistanceJoint_SetSpringForceRange(id, (float)Double_val(Field(data, 2)),
                                                (float)Double_val(Field(data, 3)));
        }
        b2DistanceJoint_EnableSpring(id, enabled);
        break;
    case DISTANCE_LIMITS:
        if (enabled)
            b2DistanceJoint_SetLimits(id, (float)Double_val(Field(data, 0)),
                                      (float)Double_val(Field(data, 1)));
        b2DistanceJoint_EnableLimit(id, enabled);
        break;
    case DISTANCE_MOTOR:
        if (enabled) {
            b2DistanceJoint_SetTargetMotorSpeed(id, (float)Double_val(Field(data, 0)));
            b2DistanceJoint_SetMaxMotorForce(id, (float)Double_val(Field(data, 1)));
        }
        b2DistanceJoint_EnableMotor(id, enabled);
        break;
    }
}

CAMLprim value ocaml_box2d_distance_set_feature(value handle, value owner, value token,
                                                value feature) {
    CAMLparam4(handle, owner, token, feature);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = resolve_distance(handle, owner, token, &id);
    if (status == WORLD_OK) set_feature(id, feature);
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

static int get_feature(b2JointId id, int query, float fields[4]) {
    switch (query) {
    case DISTANCE_SPRING:
        if (!b2DistanceJoint_IsSpringEnabled(id)) return 0;
        fields[0] = b2DistanceJoint_GetSpringHertz(id);
        fields[1] = b2DistanceJoint_GetSpringDampingRatio(id);
        b2DistanceJoint_GetSpringForceRange(id, &fields[2], &fields[3]);
        return 4;
    case DISTANCE_LIMITS:
        if (!b2DistanceJoint_IsLimitEnabled(id)) return 0;
        fields[0] = b2DistanceJoint_GetLowerLimit(id);
        fields[1] = b2DistanceJoint_GetUpperLimit(id);
        return 2;
    case DISTANCE_MOTOR:
        if (!b2DistanceJoint_IsMotorEnabled(id)) return 0;
        fields[0] = b2DistanceJoint_GetTargetMotorSpeed(id);
        fields[1] = b2DistanceJoint_GetMaxMotorForce(id);
        return 2;
    }
    return 0;
}

CAMLprim value ocaml_box2d_distance_feature(value handle, value owner, value token, value query) {
    CAMLparam4(handle, owner, token, query);
    CAMLlocal2(data, option);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    float            fields[4];
    enum call_result status = resolve_distance(handle, owner, token, &id);
    int              size   = status == WORLD_OK ? get_feature(id, Int_val(query), fields) : 0;
    for (int i = 0; i < size; ++i) {
        if (!isfinite(fields[i])) status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    option = Val_none;
    if (size > 0) {
        data = caml_alloc_float_array((mlsize_t)size);
        for (int i = 0; i < size; ++i)
            Store_double_array_field(data, i, fields[i]);
        option = caml_alloc_some(data);
    }
    CAMLreturn(caml_alloc_1(0, option));
}
