#pragma once

#include "event_buffers.h"
#include "native_stubs.h"
#include "registry.h"

#include <box2d/box2d.h>
#include <stdatomic.h>

/* Constant constructors of World.call_result in box2d.ml. A read result with
   a payload uses block tag zero, not one of these immediate values. */
enum call_result {
    WORLD_OK,
    WORLD_BUSY,
    WORLD_WRONG_DOMAIN,
    WORLD_CLOSED,
    WORLD_FAILED,
    WORLD_INVALID_ID,
    WORLD_INVALID_SUBSTEPS,
    WORLD_INVALID_DT,
    BODY_CLOSED,
    SHAPE_CLOSED,
    RESOURCE_MISSING,
    RESOURCE_CREATION_FAILED,
    REGISTRY_ALLOCATION_FAILED,
    INVALID_GEOMETRY,
    INVALID_DENSITY_MASS,
    STEP_SEQUENCE_LIMIT,
    SNAPSHOT_ALLOCATION_FAILED,
    INVALID_MOVEMENT_SNAPSHOT,
    INVALID_MOVEMENT_BUFFER,
    INVALID_SENSOR_SNAPSHOT,
    INVALID_SENSOR_BUFFER,
    RETAINED_SHAPE_COLLISION,
    INVALID_CONTACT_SNAPSHOT,
    INVALID_CONTACT_BUFFER,
    INVALID_TRANSFORM_BUFFER,
    OVERLAPPING_TRANSFORM_BUFFERS,
    TRANSFORM_ALLOCATION_FAILED,
    JOINT_CLOSED,
    SAME_JOINT_BODY,
    INVALID_JOINT_FRAME,
    WRONG_JOINT_KIND,
    INVALID_JOINT_SNAPSHOT,
    INVALID_JOINT_BUFFER,
    INVALID_QUERY_CAST,
    INVALID_QUERY_BOUNDS,
    INVALID_QUERY_BUFFER,
    INVALID_QUERY_RESULT,
    QUERY_ALLOCATION_FAILED,
    INVALID_DEBUG_CAPACITY,
    INVALID_DEBUG_GEOMETRY,
    DEBUG_ALLOCATION_FAILED,
};

enum box2d_event_family {
    EVENT_MOVEMENT,
    EVENT_SENSOR_BEGIN,
    EVENT_SENSOR_END,
    EVENT_CONTACT_BEGIN,
    EVENT_CONTACT_END,
    EVENT_CONTACT_HIT,
    EVENT_JOINT_THRESHOLD,
    EVENT_FAMILY_COUNT,
};

typedef struct shape_entry shape_entry;

typedef struct {
    void*  storage;
    size_t capacity;
} box2d_query_storage;

typedef struct world_control {
    intnat               owner; /* Immutable after allocation. */
    b2WorldId            id;    /* Native IDs and registries are accessed only under the gate. */
    bool                 failed;
    atomic_bool          live;
    box2d_registry       bodies;
    box2d_registry       shapes;
    box2d_registry       joints;
    shape_entry*         retired_shapes;
    int64_t              step_sequence;
    box2d_event_snapshot events[EVENT_FAMILY_COUNT];
    box2d_event_snapshot next_events[EVENT_FAMILY_COUNT];
    void*                transform_storage;
    size_t               transform_capacity;
    box2d_query_storage  query_hits;
    box2d_query_storage  query_overlaps;
} world_control;

#define World_control(v) (*(world_control**)Data_custom_val(v))

/* Call with the native gate held. The status check does not call Box2D. */
enum call_result box2d_world_status(const world_control* world, intnat owner);
enum call_result box2d_world_validate_id(world_control* world);
enum call_result box2d_registry_inconsistent(world_control* world);

/* Stage all families before publishing any of them. The gate stays held. */
enum call_result box2d_stage_movement(world_control* world);
enum call_result box2d_stage_sensors(world_control* world);
enum call_result box2d_stage_contacts(world_control* world);
enum call_result box2d_stage_joint_events(world_control* world);
void             box2d_clear_retired_shapes(world_control* world);

/* Kept out of the capture translation unit so the native test can wrap it. */
void*            box2d_snapshot_resize(void* storage, size_t bytes);
bool             box2d_movement_buffer_valid(value buffer);
bool             box2d_contact_buffer_valid(value buffer, bool hit);
bool             box2d_joint_event_buffer_valid(value buffer);
bool             box2d_query_buffer_valid(value buffer, bool hits);
enum call_result box2d_transform_buffer_status(value tokens, value buffer);
