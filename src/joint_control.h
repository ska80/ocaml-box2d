#pragma once

#include "resource_control.h"

/* Constructor order of Joint.joint_kind in box2d.ml. */
enum box2d_joint_kind {
    JOINT_DISTANCE,
    JOINT_REVOLUTE,
    JOINT_PRISMATIC,
    JOINT_WELD,
    JOINT_WHEEL,
    JOINT_MOTOR
};

typedef struct joint_entry joint_entry;

typedef struct {
    body_entry* a;
    body_entry* b;
} joint_endpoints;

/* The caller holds the native gate across the entire creation or lookup. */
enum call_result box2d_prepare_joint(world_control* world, intnat owner, value bodies,
                                     joint_endpoints* ends);
bool             box2d_fill_joint_def(b2JointDef* def, joint_endpoints ends, value config);
joint_entry*     box2d_reserve_joint(world_control* world, joint_endpoints ends, b2JointType type,
                                     uint64_t token);
enum call_result box2d_register_joint(world_control* world, joint_entry* joint, b2JointId id);
enum call_result box2d_resolve_typed_joint(value handle, value owner, value token,
                                           b2JointType expected, b2JointId* id);
