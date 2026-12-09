#pragma once

#include "world_control.h"

typedef struct joint_link joint_link;

typedef struct {
    box2d_entry  identity;
    shape_entry* first_shape;
    joint_link*  first_joint;
} body_entry;

struct shape_entry {
    box2d_entry  identity;
    b2MassData   mass;
    body_entry*  body;
    shape_entry* previous;
    shape_entry* next;
};

/* Internal entry lookup after checking ownership and world liveness.
   The lookup-only variant does not call Box2D. */
enum call_result box2d_body_lookup(world_control* world, uint64_t token, box2d_entry** entry);
enum call_result box2d_body_entry(world_control* world, uint64_t token, body_entry** entry);
/* The native resources must already have been destroyed, directly or by cascade. */
void             box2d_retire_shape(world_control* world, shape_entry* entry);
void             box2d_forget_body_joints(world_control* world, body_entry* body);

/* Resolve a captured ID without calling Box2D. Only end events allow retirement. */
bool box2d_event_shape_token(const world_control* world, b2ShapeId id, bool allow_retired,
                             int64_t* token);
