#include "joint_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <math.h>

/* Field and constructor order of Joint.Axis_joint in box2d.ml. */
enum axis_config_field { CONFIG_COMMON, CONFIG_SPRING, CONFIG_LIMITS, CONFIG_MOTOR };
enum axis_feature { AXIS_SPRING, AXIS_LIMITS, AXIS_MOTOR, AXIS_FEATURE_COUNT };
enum axis_measurement { AXIS_POSITION, AXIS_SPEED, AXIS_EFFORT, AXIS_MEASUREMENT_COUNT };

typedef struct {
    bool  enabled;
    float values[3];
} axis_setting;

typedef struct {
    int count;
    bool (*is_enabled)(b2JointId);
    void (*enable)(b2JointId, bool);
    void (*set)(b2JointId, const float*);
    float (*get[3])(b2JointId);
} feature_ops;

typedef struct {
    b2JointType type;
    feature_ops features[AXIS_FEATURE_COUNT];
    float (*measure[AXIS_MEASUREMENT_COUNT])(b2JointId);
} axis_ops;

static void set_revolute_spring(b2JointId id, const float* f) {
    b2RevoluteJoint_SetSpringHertz(id, f[0]);
    b2RevoluteJoint_SetSpringDampingRatio(id, f[1]);
    b2RevoluteJoint_SetTargetAngle(id, f[2]);
}

static void set_prismatic_spring(b2JointId id, const float* f) {
    b2PrismaticJoint_SetSpringHertz(id, f[0]);
    b2PrismaticJoint_SetSpringDampingRatio(id, f[1]);
    b2PrismaticJoint_SetTargetTranslation(id, f[2]);
}

static void set_revolute_limits(b2JointId id, const float* f) {
    b2RevoluteJoint_SetLimits(id, f[0], f[1]);
}

static void set_prismatic_limits(b2JointId id, const float* f) {
    b2PrismaticJoint_SetLimits(id, f[0], f[1]);
}

static void set_revolute_motor(b2JointId id, const float* f) {
    b2RevoluteJoint_SetTargetMotorSpeed(id, f[0]);
    b2RevoluteJoint_SetMaxMotorTorque(id, f[1]);
}

static void set_prismatic_motor(b2JointId id, const float* f) {
    b2PrismaticJoint_SetTargetMotorSpeed(id, f[0]);
    b2PrismaticJoint_SetMaxMotorForce(id, f[1]);
}

static void set_wheel_spring(b2JointId id, const float* f) {
    b2WheelJoint_SetSpringHertz(id, f[0]);
    b2WheelJoint_SetSpringDampingRatio(id, f[1]);
}

static void set_wheel_limits(b2JointId id, const float* f) {
    b2WheelJoint_SetLimits(id, f[0], f[1]);
}

static void set_wheel_motor(b2JointId id, const float* f) {
    b2WheelJoint_SetTargetMotorSpeed(id, f[0]);
    b2WheelJoint_SetMaxMotorTorque(id, f[1]);
}

static const axis_ops revolute_ops = {
    .type = b2_revoluteJoint,
    .features =
        {
                   [AXIS_SPRING] = {3,
                             b2RevoluteJoint_IsSpringEnabled,
                             b2RevoluteJoint_EnableSpring,
                             set_revolute_spring,
                             {b2RevoluteJoint_GetSpringHertz, b2RevoluteJoint_GetSpringDampingRatio,
                              b2RevoluteJoint_GetTargetAngle}},
                   [AXIS_LIMITS] = {2,
                             b2RevoluteJoint_IsLimitEnabled,
                             b2RevoluteJoint_EnableLimit,
                             set_revolute_limits,
                             {b2RevoluteJoint_GetLowerLimit, b2RevoluteJoint_GetUpperLimit}},
                   [AXIS_MOTOR]  = {2,
                             b2RevoluteJoint_IsMotorEnabled,
                             b2RevoluteJoint_EnableMotor,
                             set_revolute_motor,
                             {b2RevoluteJoint_GetTargetMotorSpeed,
                              b2RevoluteJoint_GetMaxMotorTorque}},
                   },
    .measure = {b2RevoluteJoint_GetCurrentAngle, b2RevoluteJoint_GetCurrentSpeed,
                   b2RevoluteJoint_GetCurrentMotorTorque},
};

static const axis_ops prismatic_ops = {
    .type = b2_prismaticJoint,
    .features =
        {
                   [AXIS_SPRING] = {3,
                             b2PrismaticJoint_IsSpringEnabled,
                             b2PrismaticJoint_EnableSpring,
                             set_prismatic_spring,
                             {b2PrismaticJoint_GetSpringHertz,
                              b2PrismaticJoint_GetSpringDampingRatio,
                              b2PrismaticJoint_GetTargetTranslation}},
                   [AXIS_LIMITS] = {2,
                             b2PrismaticJoint_IsLimitEnabled,
                             b2PrismaticJoint_EnableLimit,
                             set_prismatic_limits,
                             {b2PrismaticJoint_GetLowerLimit, b2PrismaticJoint_GetUpperLimit}},
                   [AXIS_MOTOR]  = {2,
                             b2PrismaticJoint_IsMotorEnabled,
                             b2PrismaticJoint_EnableMotor,
                             set_prismatic_motor,
                             {b2PrismaticJoint_GetTargetMotorSpeed,
                              b2PrismaticJoint_GetMaxMotorForce}},
                   },
    .measure = {b2PrismaticJoint_GetCurrentTranslation, b2PrismaticJoint_GetCurrentSpeed,
                   b2PrismaticJoint_GetCurrentMotorForce},
};

static const axis_ops wheel_ops = {
    .type = b2_wheelJoint,
    .features =
        {
                   [AXIS_SPRING] = {2,
                             b2WheelJoint_IsSpringEnabled,
                             b2WheelJoint_EnableSpring,
                             set_wheel_spring,
                             {b2WheelJoint_GetSpringHertz, b2WheelJoint_GetSpringDampingRatio}},
                   [AXIS_LIMITS] = {2,
                             b2WheelJoint_IsLimitEnabled,
                             b2WheelJoint_EnableLimit,
                             set_wheel_limits,
                             {b2WheelJoint_GetLowerLimit, b2WheelJoint_GetUpperLimit}},
                   [AXIS_MOTOR]  = {2,
                             b2WheelJoint_IsMotorEnabled,
                             b2WheelJoint_EnableMotor,
                             set_wheel_motor,
                             {b2WheelJoint_GetTargetMotorSpeed, b2WheelJoint_GetMaxMotorTorque}},
                   },
    .measure = {[AXIS_EFFORT] = b2WheelJoint_GetCurrentMotorTorque},
};

static const axis_ops* operations(value kind) {
    switch (Long_val(kind)) {
    case JOINT_REVOLUTE:
        return &revolute_ops;
    case JOINT_PRISMATIC:
        return &prismatic_ops;
    case JOINT_WHEEL:
        return &wheel_ops;
    default:
        return NULL;
    }
}

static axis_setting read_setting(value option, int count) {
    axis_setting setting = {.enabled = Is_block(option)};
    if (setting.enabled) {
        value payload = Field(option, 0);
        for (int i = 0; i < count; ++i)
            setting.values[i] = (float)Double_val(Field(payload, i));
    }
    return setting;
}

static enum call_result open_axis(world_control* world, intnat owner, uint64_t token, value bodies,
                                  const axis_ops* ops, value config) {
    joint_endpoints  ends   = {0};
    enum call_result status = box2d_prepare_joint(world, owner, bodies, &ends);
    if (status != WORLD_OK) return status;
    axis_setting spring =
        read_setting(Field(config, CONFIG_SPRING), ops->features[AXIS_SPRING].count);
    axis_setting limits =
        read_setting(Field(config, CONFIG_LIMITS), ops->features[AXIS_LIMITS].count);
    axis_setting motor = read_setting(Field(config, CONFIG_MOTOR), ops->features[AXIS_MOTOR].count);
    union {
        b2RevoluteJointDef  hinge;
        b2PrismaticJointDef slider;
        b2WheelJointDef     wheel;
    } def;
    b2JointDef* base;
    switch (ops->type) {
    case b2_revoluteJoint:
        def.hinge = b2DefaultRevoluteJointDef();
        base      = &def.hinge.base;
        if (spring.enabled) {
            def.hinge.enableSpring = true;
            def.hinge.hertz        = spring.values[0];
            def.hinge.dampingRatio = spring.values[1];
            def.hinge.targetAngle  = spring.values[2];
        }
        if (limits.enabled) {
            def.hinge.enableLimit = true;
            def.hinge.lowerAngle  = limits.values[0];
            def.hinge.upperAngle  = limits.values[1];
        }
        if (motor.enabled) {
            def.hinge.enableMotor    = true;
            def.hinge.motorSpeed     = motor.values[0];
            def.hinge.maxMotorTorque = motor.values[1];
        }
        break;
    case b2_prismaticJoint:
        def.slider = b2DefaultPrismaticJointDef();
        base       = &def.slider.base;
        if (spring.enabled) {
            def.slider.enableSpring      = true;
            def.slider.hertz             = spring.values[0];
            def.slider.dampingRatio      = spring.values[1];
            def.slider.targetTranslation = spring.values[2];
        }
        if (limits.enabled) {
            def.slider.enableLimit      = true;
            def.slider.lowerTranslation = limits.values[0];
            def.slider.upperTranslation = limits.values[1];
        }
        if (motor.enabled) {
            def.slider.enableMotor   = true;
            def.slider.motorSpeed    = motor.values[0];
            def.slider.maxMotorForce = motor.values[1];
        }
        break;
    case b2_wheelJoint:
        def.wheel = b2DefaultWheelJointDef();
        base      = &def.wheel.base;
        if (spring.enabled) {
            def.wheel.enableSpring = true;
            def.wheel.hertz        = spring.values[0];
            def.wheel.dampingRatio = spring.values[1];
        }
        if (limits.enabled) {
            def.wheel.enableLimit      = true;
            def.wheel.lowerTranslation = limits.values[0];
            def.wheel.upperTranslation = limits.values[1];
        }
        if (motor.enabled) {
            def.wheel.enableMotor    = true;
            def.wheel.motorSpeed     = motor.values[0];
            def.wheel.maxMotorTorque = motor.values[1];
        }
        break;
    default:
        return WRONG_JOINT_KIND;
    }
    if (!box2d_fill_joint_def(base, ends, Field(config, CONFIG_COMMON))) return INVALID_JOINT_FRAME;
    joint_entry* joint = box2d_reserve_joint(world, ends, ops->type, token);
    if (joint == NULL) return REGISTRY_ALLOCATION_FAILED;
    b2JointId id = b2_nullJointId;
    switch (ops->type) {
    case b2_revoluteJoint:
        id = b2CreateRevoluteJoint(world->id, &def.hinge);
        break;
    case b2_prismaticJoint:
        id = b2CreatePrismaticJoint(world->id, &def.slider);
        break;
    case b2_wheelJoint:
        id = b2CreateWheelJoint(world->id, &def.wheel);
        break;
    default:
        break;
    }
    return box2d_register_joint(world, joint, id);
}

CAMLprim value ocaml_box2d_axis_joint_create(value handle, value owner, value token, value bodies,
                                             value request) {
    CAMLparam5(handle, owner, token, bodies, request);
    const axis_ops* ops = operations(Field(request, 0));
    if (ops == NULL) CAMLreturn(Val_int(WRONG_JOINT_KIND));
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status = open_axis(World_control(handle), Long_val(owner),
                                        (uint64_t)Int64_val(token), bodies, ops, Field(request, 1));
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_axis_joint_set_feature(value handle, value owner, value token,
                                                  value kind, value feature) {
    CAMLparam5(handle, owner, token, kind, feature);
    const axis_ops* ops = operations(kind);
    if (ops == NULL || !Is_block(feature) || Tag_val(feature) >= AXIS_FEATURE_COUNT)
        CAMLreturn(Val_int(WRONG_JOINT_KIND));
    const feature_ops* selected = &ops->features[Tag_val(feature)];
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status = box2d_resolve_typed_joint(handle, owner, token, ops->type, &id);
    if (status == WORLD_OK) {
        axis_setting setting = read_setting(Field(feature, 0), selected->count);
        if (setting.enabled) selected->set(id, setting.values);
        selected->enable(id, setting.enabled);
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_axis_joint_feature(value handle, value owner, value token, value kind,
                                              value query) {
    CAMLparam5(handle, owner, token, kind, query);
    CAMLlocal2(data, option);
    const axis_ops* ops   = operations(kind);
    intnat          index = Long_val(query);
    if (ops == NULL || index < 0 || index >= AXIS_FEATURE_COUNT)
        CAMLreturn(Val_int(WRONG_JOINT_KIND));
    const feature_ops* selected = &ops->features[index];
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    float            fields[3];
    enum call_result status = box2d_resolve_typed_joint(handle, owner, token, ops->type, &id);
    int              count  = status == WORLD_OK && selected->is_enabled(id) ? selected->count : 0;
    for (int i = 0; i < count; ++i) {
        fields[i] = selected->get[i](id);
        if (!isfinite(fields[i])) status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    option = Val_none;
    if (count > 0) {
        data = caml_alloc_float_array((mlsize_t)count);
        for (int i = 0; i < count; ++i)
            Store_double_array_field(data, i, fields[i]);
        option = caml_alloc_some(data);
    }
    CAMLreturn(caml_alloc_1(0, option));
}

CAMLprim value ocaml_box2d_axis_joint_measure(value handle, value owner, value token, value kind,
                                              value query) {
    CAMLparam5(handle, owner, token, kind, query);
    CAMLlocal1(result);
    const axis_ops* ops   = operations(kind);
    intnat          index = Long_val(query);
    if (ops == NULL || index < 0 || index >= AXIS_MEASUREMENT_COUNT || ops->measure[index] == NULL)
        CAMLreturn(Val_int(WRONG_JOINT_KIND));
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    b2JointId        id;
    enum call_result status   = box2d_resolve_typed_joint(handle, owner, token, ops->type, &id);
    float            measured = 0.0f;
    if (status == WORLD_OK) {
        measured = ops->measure[index](id);
        if (!isfinite(measured)) status = box2d_registry_inconsistent(World_control(handle));
    }
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    result = caml_copy_double(measured);
    CAMLreturn(caml_alloc_1(0, result));
}
