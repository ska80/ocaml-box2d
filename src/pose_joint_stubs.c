#include "joint_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <math.h>

/* Field order of Joint.Weld.config, Joint.Motor.config and Motor.velocity. */
enum weld_field { WELD_COMMON, WELD_LINEAR, WELD_ANGULAR };
enum motor_field { MOTOR_COMMON, MOTOR_VELOCITY, MOTOR_LINEAR, MOTOR_ANGULAR };
enum velocity_field {
    VELOCITY_X,
    VELOCITY_Y,
    VELOCITY_ANGULAR,
    VELOCITY_FORCE,
    VELOCITY_TORQUE,
    VELOCITY_COUNT
};

static float scalar_field(value fields, int index) {
    return (float)Double_val(Field(fields, index));
}

static enum call_result validate_settings(value handle, const float* fields, int count) {
    for (int i = 0; i < count; ++i) {
        if (!isfinite(fields[i])) return box2d_registry_inconsistent(World_control(handle));
    }
    return WORLD_OK;
}

/* The native gate has been released. The input points to C stack data only. */
static value settings_result(enum call_result status, const float* fields, int count) {
    CAMLparam0();
    CAMLlocal1(data);
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    data = caml_alloc_float_array((mlsize_t)count);
    for (int i = 0; i < count; ++i)
        Store_double_array_field(data, i, fields[i]);
    CAMLreturn(caml_alloc_1(0, data));
}

static enum call_result open_weld(world_control* world, intnat owner, uint64_t token, value bodies,
                                  value config) {
    joint_endpoints  ends   = {0};
    enum call_result status = box2d_prepare_joint(world, owner, bodies, &ends);
    if (status != WORLD_OK) return status;
    b2WeldJointDef def = b2DefaultWeldJointDef();
    if (!box2d_fill_joint_def(&def.base, ends, Field(config, WELD_COMMON)))
        return INVALID_JOINT_FRAME;
    value linear = Field(config, WELD_LINEAR), angular = Field(config, WELD_ANGULAR);
    if (Is_block(linear)) {
        value tuning           = Field(linear, 0);
        def.linearHertz        = scalar_field(tuning, 0);
        def.linearDampingRatio = scalar_field(tuning, 1);
    }
    if (Is_block(angular)) {
        value tuning            = Field(angular, 0);
        def.angularHertz        = scalar_field(tuning, 0);
        def.angularDampingRatio = scalar_field(tuning, 1);
    }
    joint_entry* joint = box2d_reserve_joint(world, ends, b2_weldJoint, token);
    if (joint == NULL) return REGISTRY_ALLOCATION_FAILED;
    return box2d_register_joint(world, joint, b2CreateWeldJoint(world->id, &def));
}

CAMLprim value ocaml_box2d_weld_create(value handle, value owner, value token, value bodies,
                                       value config) {
    CAMLparam5(handle, owner, token, bodies, config);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status = open_weld(World_control(handle), Long_val(owner),
                                        (uint64_t)Int64_val(token), bodies, config);
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_weld_set_tuning(value handle, value owner, value token, value angular,
                                           value tuning) {
    CAMLparam5(handle, owner, token, angular, tuning);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = box2d_resolve_typed_joint(handle, owner, token, b2_weldJoint, &id);
    if (status == WORLD_OK) {
        float hertz = scalar_field(tuning, 0), damping = scalar_field(tuning, 1);
        if (Bool_val(angular)) {
            b2WeldJoint_SetAngularHertz(id, hertz);
            b2WeldJoint_SetAngularDampingRatio(id, damping);
        } else {
            b2WeldJoint_SetLinearHertz(id, hertz);
            b2WeldJoint_SetLinearDampingRatio(id, damping);
        }
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_weld_tuning(value handle, value owner, value token, value angular) {
    CAMLparam4(handle, owner, token, angular);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    float            fields[2];
    enum call_result status = box2d_resolve_typed_joint(handle, owner, token, b2_weldJoint, &id);
    if (status == WORLD_OK) {
        if (Bool_val(angular)) {
            fields[0] = b2WeldJoint_GetAngularHertz(id);
            fields[1] = b2WeldJoint_GetAngularDampingRatio(id);
        } else {
            fields[0] = b2WeldJoint_GetLinearHertz(id);
            fields[1] = b2WeldJoint_GetLinearDampingRatio(id);
        }
        status = validate_settings(handle, fields, 2);
    }
    box2d_gate_leave();
    CAMLreturn(settings_result(status, fields, 2));
}

static b2Vec2 read_velocity(value target) {
    return (b2Vec2){scalar_field(target, VELOCITY_X), scalar_field(target, VELOCITY_Y)};
}

static enum call_result open_motor(world_control* world, intnat owner, uint64_t token, value bodies,
                                   value config) {
    joint_endpoints  ends   = {0};
    enum call_result status = box2d_prepare_joint(world, owner, bodies, &ends);
    if (status != WORLD_OK) return status;
    b2MotorJointDef def = b2DefaultMotorJointDef();
    if (!box2d_fill_joint_def(&def.base, ends, Field(config, MOTOR_COMMON)))
        return INVALID_JOINT_FRAME;
    value velocity = Field(config, MOTOR_VELOCITY);
    value linear = Field(config, MOTOR_LINEAR), angular = Field(config, MOTOR_ANGULAR);
    if (Is_block(velocity)) {
        value target          = Field(velocity, 0);
        def.linearVelocity    = read_velocity(target);
        def.angularVelocity   = scalar_field(target, VELOCITY_ANGULAR);
        def.maxVelocityForce  = scalar_field(target, VELOCITY_FORCE);
        def.maxVelocityTorque = scalar_field(target, VELOCITY_TORQUE);
    }
    if (Is_block(linear)) {
        value tuning           = Field(linear, 0);
        def.linearHertz        = scalar_field(tuning, 0);
        def.linearDampingRatio = scalar_field(tuning, 1);
        def.maxSpringForce     = scalar_field(tuning, 2);
    }
    if (Is_block(angular)) {
        value tuning            = Field(angular, 0);
        def.angularHertz        = scalar_field(tuning, 0);
        def.angularDampingRatio = scalar_field(tuning, 1);
        def.maxSpringTorque     = scalar_field(tuning, 2);
    }
    joint_entry* joint = box2d_reserve_joint(world, ends, b2_motorJoint, token);
    if (joint == NULL) return REGISTRY_ALLOCATION_FAILED;
    return box2d_register_joint(world, joint, b2CreateMotorJoint(world->id, &def));
}

CAMLprim value ocaml_box2d_motor_create(value handle, value owner, value token, value bodies,
                                        value config) {
    CAMLparam5(handle, owner, token, bodies, config);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status = open_motor(World_control(handle), Long_val(owner),
                                         (uint64_t)Int64_val(token), bodies, config);
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_motor_set_velocity(value handle, value owner, value token,
                                              value target) {
    CAMLparam4(handle, owner, token, target);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = box2d_resolve_typed_joint(handle, owner, token, b2_motorJoint, &id);
    if (status == WORLD_OK) {
        b2MotorJoint_SetLinearVelocity(id, read_velocity(target));
        b2MotorJoint_SetAngularVelocity(id, scalar_field(target, VELOCITY_ANGULAR));
        b2MotorJoint_SetMaxVelocityForce(id, scalar_field(target, VELOCITY_FORCE));
        b2MotorJoint_SetMaxVelocityTorque(id, scalar_field(target, VELOCITY_TORQUE));
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_motor_velocity(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    float            fields[VELOCITY_COUNT];
    enum call_result status = box2d_resolve_typed_joint(handle, owner, token, b2_motorJoint, &id);
    if (status == WORLD_OK) {
        b2Vec2 velocity          = b2MotorJoint_GetLinearVelocity(id);
        fields[VELOCITY_X]       = velocity.x;
        fields[VELOCITY_Y]       = velocity.y;
        fields[VELOCITY_ANGULAR] = b2MotorJoint_GetAngularVelocity(id);
        fields[VELOCITY_FORCE]   = b2MotorJoint_GetMaxVelocityForce(id);
        fields[VELOCITY_TORQUE]  = b2MotorJoint_GetMaxVelocityTorque(id);
        status                   = validate_settings(handle, fields, VELOCITY_COUNT);
    }
    box2d_gate_leave();
    CAMLreturn(settings_result(status, fields, VELOCITY_COUNT));
}

CAMLprim value ocaml_box2d_motor_set_spring(value handle, value owner, value token, value angular,
                                            value spring) {
    CAMLparam5(handle, owner, token, angular, spring);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = box2d_resolve_typed_joint(handle, owner, token, b2_motorJoint, &id);
    if (status == WORLD_OK) {
        float hertz = scalar_field(spring, 0), damping = scalar_field(spring, 1);
        float effort = scalar_field(spring, 2);
        if (Bool_val(angular)) {
            b2MotorJoint_SetAngularHertz(id, hertz);
            b2MotorJoint_SetAngularDampingRatio(id, damping);
            b2MotorJoint_SetMaxSpringTorque(id, effort);
        } else {
            b2MotorJoint_SetLinearHertz(id, hertz);
            b2MotorJoint_SetLinearDampingRatio(id, damping);
            b2MotorJoint_SetMaxSpringForce(id, effort);
        }
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_motor_spring(value handle, value owner, value token, value angular) {
    CAMLparam4(handle, owner, token, angular);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    float            fields[3];
    enum call_result status = box2d_resolve_typed_joint(handle, owner, token, b2_motorJoint, &id);
    if (status == WORLD_OK) {
        if (Bool_val(angular)) {
            fields[0] = b2MotorJoint_GetAngularHertz(id);
            fields[1] = b2MotorJoint_GetAngularDampingRatio(id);
            fields[2] = b2MotorJoint_GetMaxSpringTorque(id);
        } else {
            fields[0] = b2MotorJoint_GetLinearHertz(id);
            fields[1] = b2MotorJoint_GetLinearDampingRatio(id);
            fields[2] = b2MotorJoint_GetMaxSpringForce(id);
        }
        status = validate_settings(handle, fields, 3);
    }
    box2d_gate_leave();
    CAMLreturn(settings_result(status, fields, 3));
}
