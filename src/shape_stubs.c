#include "resource_control.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <float.h>
#include <math.h>
#include <stdlib.h>

/* Matches Shape.config in box2d.ml. */
enum shape_config_field {
    SHAPE_DENSITY,
    SHAPE_SENSOR,
    SHAPE_CONTACT,
    SHAPE_SENSOR_EVENTS,
    SHAPE_HIT
};

static enum call_result resolve_shape(world_control* world, intnat owner, uint64_t token,
                                      shape_entry** entry) {
    enum call_result status = box2d_world_status(world, owner);
    if (status != WORLD_OK) return status;
    box2d_entry* key = box2d_registry_find(&world->shapes, token);
    if (key == NULL) return SHAPE_CLOSED;
    if (box2d_registry_find_native(&world->shapes, key->native_id) != key)
        return box2d_registry_inconsistent(world);
    status = box2d_world_validate_id(world);
    if (status != WORLD_OK) return status;
    shape_entry* shape = (shape_entry*)key;
    b2ShapeId    id    = b2LoadShapeId(key->native_id);
    if (!b2Shape_IsValid(id) ||
        b2StoreBodyId(b2Shape_GetBody(id)) != shape->body->identity.native_id)
        return box2d_registry_inconsistent(world);
    *entry = shape;
    return WORLD_OK;
}

void box2d_forget_shape(world_control* world, shape_entry* entry) {
    if (entry->previous != NULL)
        entry->previous->next = entry->next;
    else
        entry->body->first_shape = entry->next;
    if (entry->next != NULL) entry->next->previous = entry->previous;
    box2d_registry_remove(&world->shapes, &entry->identity);
    free(entry);
}

static bool valid_circle(b2BodyId id, const b2Circle* circle, float density, b2MassData* mass) {
    float radius_squared = circle->radius * circle->radius;
    if (!(radius_squared > 0.0f) || !isfinite(radius_squared) ||
        !isfinite(b2LengthSquared(circle->center)))
        return false;
    b2AABB bounds = b2ComputeCircleBounds(circle, b2Body_GetTransform(id));
    if (!b2IsValidAABB(bounds)) return false;
    *mass = b2ComputeCircleMass(circle, density);
    if (!isfinite(mass->mass) || !isfinite(mass->rotationalInertia)) return false;
    if (density == 0.0f) return true;
    return mass->mass > 0.0f && mass->rotationalInertia > 0.0f && 1.0 / mass->mass <= FLT_MAX &&
           1.0 / mass->rotationalInertia <= FLT_MAX;
}

/* Bound the terms used when Box2D combines circle masses. Absolute moments
   and a bound on the distance between centers also cover later removals. */
static bool mass_fits(const body_entry* body, b2MassData incoming) {
    double mass    = incoming.mass;
    double inertia = incoming.rotationalInertia;
    double min_x = incoming.center.x, max_x = min_x;
    double min_y = incoming.center.y, max_y = min_y;
    for (const shape_entry* shape = body->first_shape; shape != NULL; shape = shape->next) {
        mass += shape->mass.mass;
        inertia += shape->mass.rotationalInertia;
        min_x = fmin(min_x, shape->mass.center.x);
        max_x = fmax(max_x, shape->mass.center.x);
        min_y = fmin(min_y, shape->mass.center.y);
        max_y = fmax(max_y, shape->mass.center.y);
    }
    double dx = max_x - min_x, dy = max_y - min_y;
    double distance_squared = dx * dx + dy * dy;
    return mass <= FLT_MAX && mass * fmax(fabs(min_x), fabs(max_x)) <= FLT_MAX &&
           mass * fmax(fabs(min_y), fabs(max_y)) <= FLT_MAX && distance_squared <= FLT_MAX &&
           inertia + mass * distance_squared <= FLT_MAX;
}

static enum call_result open_circle(world_control* world, intnat owner, uint64_t body_token,
                                    uint64_t shape_token, value args) {
    enum call_result status = box2d_world_status(world, owner);
    if (status != WORLD_OK) return status;
    body_entry* body = NULL;
    status           = box2d_body_entry(world, body_token, &body);
    if (status != WORLD_OK) return status;

    value    config   = Field(args, 0);
    value    geometry = Field(args, 1);
    b2Circle circle   = {
          .center = {(float)Double_val(Field(geometry, 0)), (float)Double_val(Field(geometry, 1))},
          .radius = (float)Double_val(Field(geometry, 2))
    };
    b2ShapeDef def = b2DefaultShapeDef();
    value      opt = Field(config, SHAPE_DENSITY);
    if (Is_block(opt)) def.density = (float)Double_val(Field(opt, 0));
    opt = Field(config, SHAPE_SENSOR);
    if (Is_block(opt)) def.isSensor = Bool_val(Field(opt, 0));
    opt = Field(config, SHAPE_CONTACT);
    if (Is_block(opt)) def.enableContactEvents = Bool_val(Field(opt, 0));
    opt = Field(config, SHAPE_SENSOR_EVENTS);
    if (Is_block(opt)) def.enableSensorEvents = Bool_val(Field(opt, 0));
    opt = Field(config, SHAPE_HIT);
    if (Is_block(opt)) def.enableHitEvents = Bool_val(Field(opt, 0));

    b2BodyId   body_id = b2LoadBodyId(body->identity.native_id);
    b2MassData mass;
    if (!valid_circle(body_id, &circle, def.density, &mass) || !mass_fits(body, mass))
        return INVALID_CIRCLE;
    if (!box2d_registry_reserve(&world->shapes)) return REGISTRY_ALLOCATION_FAILED;
    shape_entry* entry = malloc(sizeof(*entry));
    if (entry == NULL) return REGISTRY_ALLOCATION_FAILED;
    b2ShapeId id = b2CreateCircleShape(body_id, &def, &circle);
    if (B2_IS_NULL(id)) {
        free(entry);
        return RESOURCE_CREATION_FAILED;
    }
    *entry = (shape_entry){
        .identity = {.token = shape_token, .native_id = b2StoreShapeId(id)},
        .mass     = mass,
        .body     = body,
        .next     = body->first_shape
    };
    if (!box2d_registry_insert(&world->shapes, &entry->identity)) {
        free(entry);
        return box2d_registry_inconsistent(world);
    }
    if (entry->next != NULL) entry->next->previous = entry;
    body->first_shape = entry;
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_shape_create_circle(value handle, value owner, value body, value shape,
                                               value args) {
    CAMLparam5(handle, owner, body, shape, args);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status =
        open_circle(World_control(handle), Long_val(owner), (uint64_t)Int64_val(body),
                    (uint64_t)Int64_val(shape), args);
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_shape_destroy(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    world_control* world = World_control(handle);
    if (world->owner == Long_val(owner) && !atomic_load(&world->live))
        CAMLreturn(Val_int(WORLD_OK));
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(world, Long_val(owner), (uint64_t)Int64_val(token), &entry);
    if (status == WORLD_OK) {
        b2DestroyShape(b2LoadShapeId(entry->identity.native_id), true);
        box2d_forget_shape(world, entry);
    } else if (status == WORLD_CLOSED || status == SHAPE_CLOSED) {
        status = WORLD_OK;
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_shape_find(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(World_control(handle), Long_val(owner), (uint64_t)Int64_val(token), &entry);
    box2d_gate_leave();
    CAMLreturn(Val_int(status == SHAPE_CLOSED ? RESOURCE_MISSING : status));
}

CAMLprim value ocaml_box2d_shape_body(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    CAMLlocal1(result);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(World_control(handle), Long_val(owner), (uint64_t)Int64_val(token), &entry);
    int64_t id = status == WORLD_OK ? (int64_t)entry->body->identity.token : 0;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    result = caml_copy_int64(id);
    CAMLreturn(caml_alloc_1(0, result));
}

CAMLprim value ocaml_box2d_shape_density(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    CAMLlocal1(result);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(World_control(handle), Long_val(owner), (uint64_t)Int64_val(token), &entry);
    float density =
        status == WORLD_OK ? b2Shape_GetDensity(b2LoadShapeId(entry->identity.native_id)) : 0.0f;
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    result = caml_copy_double(density);
    CAMLreturn(caml_alloc_1(0, result));
}
