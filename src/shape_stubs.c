#include "resource_control.h"
#include "shape_geometry.h"

#include <caml/alloc.h>
#include <caml/memory.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(INT_MIN == INT32_MIN && INT_MAX == INT32_MAX,
               "Box2D filter group indices must fit OCaml int32");

/* Matches Shape.config in box2d.ml. */
enum shape_config_field {
    SHAPE_DENSITY,
    SHAPE_SENSOR,
    SHAPE_CONTACT,
    SHAPE_SENSOR_EVENTS,
    SHAPE_HIT,
    SHAPE_MATERIAL,
    SHAPE_FILTER
};

static void apply_material(b2SurfaceMaterial* material, value coefficients) {
    material->friction    = (float)Double_val(Field(coefficients, 0));
    material->restitution = (float)Double_val(Field(coefficients, 1));
}

static b2Filter read_filter(value filter) {
    return (b2Filter){.categoryBits = (uint64_t)Int64_val(Field(filter, 0)),
                      .maskBits     = (uint64_t)Int64_val(Field(filter, 1)),
                      .groupIndex   = (int)Int32_val(Field(filter, 2))};
}

static value copy_bits(uint64_t bits) {
    /* Preserve the high bit without narrowing an out-of-range unsigned value. */
    int64_t signed_bits;
    memcpy(&signed_bits, &bits, sizeof(signed_bits));
    return caml_copy_int64(signed_bits);
}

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

void box2d_retire_shape(world_control* world, shape_entry* entry) {
    if (entry->previous != NULL)
        entry->previous->next = entry->next;
    else
        entry->body->first_shape = entry->next;
    if (entry->next != NULL) entry->next->previous = entry->previous;
    box2d_registry_retire(&world->shapes, &entry->identity);
    /* Reuse the existing entry without allocating after native destruction. */
    entry->body           = NULL;
    entry->previous       = NULL;
    entry->next           = world->retired_shapes;
    world->retired_shapes = entry;
}

void box2d_clear_retired_shapes(world_control* world) {
    while (world->retired_shapes != NULL) {
        shape_entry* entry    = world->retired_shapes;
        world->retired_shapes = entry->next;
        box2d_registry_remove(&world->shapes, &entry->identity);
        free(entry);
    }
}

bool box2d_event_shape_token(const world_control* world, b2ShapeId id, bool allow_retired,
                             int64_t* token) {
    const box2d_entry* key = box2d_registry_find_native(&world->shapes, b2StoreShapeId(id));
    if (key == NULL || key->token == 0 || key->token > INT64_MAX) return false;
    const shape_entry* entry = (const shape_entry*)key;
    if (entry->body == NULL && !allow_retired) return false;
    *token = (int64_t)key->token;
    return true;
}

/* Bound the terms used when Box2D combines shape masses. Absolute moments
   and a bound on the distance between centers also cover later removals. */
static bool mass_fits(const body_entry* body, const shape_entry* replaced, b2MassData incoming) {
    if (incoming.mass == 0.0f) return true;
    double mass    = incoming.mass;
    double inertia = incoming.rotationalInertia;
    double min_x = incoming.center.x, max_x = min_x;
    double min_y = incoming.center.y, max_y = min_y;
    for (const shape_entry* shape = body->first_shape; shape != NULL; shape = shape->next) {
        if (shape == replaced || shape->mass.mass == 0.0f) continue;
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

static enum call_result open_shape(world_control* world, intnat owner, uint64_t body_token,
                                   uint64_t shape_token, value args) {
    enum call_result status = box2d_world_status(world, owner);
    if (status != WORLD_OK) return status;
    body_entry* body = NULL;
    status           = box2d_body_entry(world, body_token, &body);
    if (status != WORLD_OK) return status;

    value      config = Field(args, 0);
    b2ShapeDef def    = b2DefaultShapeDef();
    value      opt    = Field(config, SHAPE_DENSITY);
    if (Is_block(opt)) def.density = (float)Double_val(Field(opt, 0));
    opt = Field(config, SHAPE_SENSOR);
    if (Is_block(opt)) def.isSensor = Bool_val(Field(opt, 0));
    opt = Field(config, SHAPE_CONTACT);
    if (Is_block(opt)) def.enableContactEvents = Bool_val(Field(opt, 0));
    opt = Field(config, SHAPE_SENSOR_EVENTS);
    if (Is_block(opt)) def.enableSensorEvents = Bool_val(Field(opt, 0));
    opt = Field(config, SHAPE_HIT);
    if (Is_block(opt)) def.enableHitEvents = Bool_val(Field(opt, 0));
    opt = Field(config, SHAPE_MATERIAL);
    if (Is_block(opt)) apply_material(&def.material, Field(opt, 0));
    opt = Field(config, SHAPE_FILTER);
    if (Is_block(opt)) def.filter = read_filter(Field(opt, 0));

    b2BodyId         body_id   = b2LoadBodyId(body->identity.native_id);
    b2WorldTransform transform = b2Body_GetTransform(body_id);
    if (!b2IsValidWorldTransform(transform)) return box2d_registry_inconsistent(world);
    box2d_geometry geometry;
    b2MassData     mass;
    if (!box2d_prepare_geometry(Field(args, 1), transform, def.density, &geometry, &mass) ||
        !mass_fits(body, NULL, mass))
        return INVALID_GEOMETRY;
    if (!box2d_registry_reserve(&world->shapes)) return REGISTRY_ALLOCATION_FAILED;
    shape_entry* entry = malloc(sizeof(*entry));
    if (entry == NULL) return REGISTRY_ALLOCATION_FAILED;
    b2ShapeId id = box2d_attach_geometry(body_id, &def, &geometry);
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
        const box2d_entry* existing =
            box2d_registry_find_native(&world->shapes, entry->identity.native_id);
        free(entry);
        if (existing != NULL && ((const shape_entry*)existing)->body == NULL) {
            world->failed = true;
            return RETAINED_SHAPE_COLLISION;
        }
        return box2d_registry_inconsistent(world);
    }
    if (entry->next != NULL) entry->next->previous = entry;
    body->first_shape = entry;
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_shape_create(value handle, value owner, value body, value shape,
                                        value args) {
    CAMLparam5(handle, owner, body, shape, args);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    enum call_result status =
        open_shape(World_control(handle), Long_val(owner), (uint64_t)Int64_val(body),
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
        box2d_retire_shape(world, entry);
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

static enum call_result update_density(world_control* world, shape_entry* entry, float density) {
    b2ShapeId id = b2LoadShapeId(entry->identity.native_id);
    if (b2Shape_GetDensity(id) == density) return WORLD_OK;

    b2MassData       mass;
    enum call_result status = box2d_measure_shape(id, density, &mass);
    if (status == WORLD_INVALID_ID) return box2d_registry_inconsistent(world);
    if (status != WORLD_OK) return status;
    if (!mass_fits(entry->body, entry, mass)) return INVALID_DENSITY_MASS;

    b2Shape_SetDensity(id, density, true);
    entry->mass = mass;
    return WORLD_OK;
}

CAMLprim value ocaml_box2d_shape_set_density(value handle, value owner, value token,
                                             value density) {
    CAMLparam4(handle, owner, token, density);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    world_control*   world = World_control(handle);
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(world, Long_val(owner), (uint64_t)Int64_val(token), &entry);
    if (status == WORLD_OK) status = update_density(world, entry, (float)Double_val(density));
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_shape_material(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    CAMLlocal3(friction, restitution, pair);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(World_control(handle), Long_val(owner), (uint64_t)Int64_val(token), &entry);
    b2SurfaceMaterial material = {0};
    if (status == WORLD_OK)
        material = b2Shape_GetSurfaceMaterial(b2LoadShapeId(entry->identity.native_id));
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    friction    = caml_copy_double(material.friction);
    restitution = caml_copy_double(material.restitution);
    pair        = caml_alloc_2(0, friction, restitution);
    CAMLreturn(caml_alloc_1(0, pair));
}

CAMLprim value ocaml_box2d_shape_set_material(value handle, value owner, value token,
                                              value coefficients) {
    CAMLparam4(handle, owner, token, coefficients);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(World_control(handle), Long_val(owner), (uint64_t)Int64_val(token), &entry);
    if (status == WORLD_OK) {
        b2ShapeId         id       = b2LoadShapeId(entry->identity.native_id);
        b2SurfaceMaterial material = b2Shape_GetSurfaceMaterial(id);
        apply_material(&material, coefficients);
        b2Shape_SetSurfaceMaterial(id, &material);
    }
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}

CAMLprim value ocaml_box2d_shape_filter(value handle, value owner, value token) {
    CAMLparam3(handle, owner, token);
    CAMLlocal4(categories, mask, group, result);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(World_control(handle), Long_val(owner), (uint64_t)Int64_val(token), &entry);
    b2Filter filter = {0};
    if (status == WORLD_OK) filter = b2Shape_GetFilter(b2LoadShapeId(entry->identity.native_id));
    box2d_gate_leave();
    if (status != WORLD_OK) CAMLreturn(Val_int(status));
    categories = copy_bits(filter.categoryBits);
    mask       = copy_bits(filter.maskBits);
    group      = caml_copy_int32(filter.groupIndex);
    result     = caml_alloc_3(0, categories, mask, group);
    CAMLreturn(caml_alloc_1(0, result));
}

CAMLprim value ocaml_box2d_shape_set_filter(value handle, value owner, value token, value filter) {
    CAMLparam4(handle, owner, token, filter);
    if (!box2d_gate_try_enter()) CAMLreturn(Val_int(WORLD_BUSY));
    shape_entry*     entry = NULL;
    enum call_result status =
        resolve_shape(World_control(handle), Long_val(owner), (uint64_t)Int64_val(token), &entry);
    if (status == WORLD_OK)
        b2Shape_SetFilter(b2LoadShapeId(entry->identity.native_id), read_filter(filter));
    box2d_gate_leave();
    CAMLreturn(Val_int(status));
}
