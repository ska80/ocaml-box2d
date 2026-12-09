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
};

typedef struct shape_entry shape_entry;

typedef struct world_control {
    intnat               owner; /* Immutable after allocation. */
    b2WorldId            id;    /* Native IDs and registries are accessed only under the gate. */
    bool                 failed;
    atomic_bool          live;
    box2d_registry       bodies;
    box2d_registry       shapes;
    shape_entry*         retired_shapes;
    int64_t              step_sequence;
    box2d_event_snapshot movement;
    box2d_event_snapshot next_movement;
    box2d_event_snapshot sensor_begin;
    box2d_event_snapshot next_sensor_begin;
    box2d_event_snapshot sensor_end;
    box2d_event_snapshot next_sensor_end;
} world_control;

#define World_control(v) (*(world_control**)Data_custom_val(v))

/* Call with the native gate held. The status check does not call Box2D. */
enum call_result box2d_world_status(const world_control* world, intnat owner);
enum call_result box2d_world_validate_id(world_control* world);
enum call_result box2d_registry_inconsistent(world_control* world);

/* Stage all families before publishing any of them. The gate stays held. */
enum call_result box2d_stage_movement(world_control* world);
enum call_result box2d_stage_sensors(world_control* world);
void             box2d_clear_retired_shapes(world_control* world);

/* Kept out of the capture translation unit so the native test can wrap it. */
void* box2d_snapshot_resize(void* storage, size_t bytes);
bool  box2d_movement_buffer_valid(value buffer);
