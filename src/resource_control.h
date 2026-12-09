#pragma once

#include "world_control.h"

typedef struct shape_entry shape_entry;

typedef struct {
    box2d_entry  identity;
    shape_entry* first_shape;
} body_entry;

struct shape_entry {
    box2d_entry  identity;
    b2MassData   mass;
    body_entry*  body;
    shape_entry* previous;
    shape_entry* next;
};

/* Internal entry lookup after checking ownership and world liveness. */
enum call_result box2d_body_entry(world_control* world, uint64_t token, body_entry** entry);
/* The Box2D resource must already have been destroyed, directly or by cascade. */
void             box2d_forget_shape(world_control* world, shape_entry* entry);
