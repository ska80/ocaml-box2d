#include "native_stubs.h"

#include <box2d/box2d.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* Matches Replay_fixture.plan. Only this test uses the direct C fixture. */
enum plan_field { LANES, TICKS, DT, SUBSTEPS, IMPULSE, REPLACE_DISK, REMOVE_JOINT };
enum body_slot { FLOOR, FALLING, ANCHOR, BOB, BODY_COUNT };
enum shape_slot { FLOOR_SHAPE, SENSOR, FIRST_DISK, BOB_SHAPE, SECOND_DISK, SHAPE_COUNT };

typedef struct {
    b2BodyId  bodies[BODY_COUNT];
    uint64_t  shapes[SHAPE_COUNT];
    b2ShapeId disk;
    b2JointId joint;
} lane;

typedef struct {
    unsigned char* data;
    size_t         capacity;
    size_t         size;
    const char*    error;
} writer;

_Static_assert(sizeof(float) == sizeof(uint32_t), "the replay codec needs 32-bit floats");

static void store_word(unsigned char* where, uint32_t word) {
    where[0] = (unsigned char)word;
    where[1] = (unsigned char)(word >> 8);
    where[2] = (unsigned char)(word >> 16);
    where[3] = (unsigned char)(word >> 24);
}

static void word(writer* out, uint32_t value) {
    if (out->error != NULL) return;
    if (out->capacity - out->size < 4) {
        out->error = "Native replay exceeded trace capacity";
        return;
    }
    store_word(out->data + out->size, value);
    out->size += 4;
}

static void single(writer* out, float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    word(out, bits);
}

static void pair(writer* out, uint32_t a, uint32_t b) {
    word(out, a);
    word(out, b);
}

static void pose(writer* out, float x, float y, float c, float s) {
    single(out, x);
    single(out, y);
    single(out, c);
    single(out, s);
}

static void identity(writer* out, uint32_t id) {
    if (id == 0) {
        if (out->error == NULL) out->error = "Native replay reported an unknown identity";
        return;
    }
    word(out, id);
}

static uint32_t body_label(const lane* scene, int lanes, b2BodyId id) {
    uint64_t key = b2StoreBodyId(id);
    for (int i = 0; i < lanes; ++i) {
        for (int j = 0; j < BODY_COUNT; ++j) {
            if (b2StoreBodyId(scene[i].bodies[j]) == key) return (uint32_t)(i * BODY_COUNT + j + 1);
        }
    }
    return 0;
}

static uint32_t shape_label(const lane* scene, int lanes, b2ShapeId id) {
    uint64_t key = b2StoreShapeId(id);
    if (key == 0) return 0;
    for (int i = 0; i < lanes; ++i) {
        for (int j = 0; j < SHAPE_COUNT; ++j) {
            if (scene[i].shapes[j] == key) return (uint32_t)(i * SHAPE_COUNT + j + 1);
        }
    }
    return 0;
}

static uint32_t joint_label(const lane* scene, int lanes, b2JointId id) {
    uint64_t key = b2StoreJointId(id);
    if (key == 0) return 0;
    for (int i = 0; i < lanes; ++i) {
        if (b2StoreJointId(scene[i].joint) == key) return (uint32_t)(i + 1);
    }
    return 0;
}

static void shapes(writer* out, const lane* scene, int lanes, b2ShapeId a, b2ShapeId b) {
    identity(out, shape_label(scene, lanes, a));
    identity(out, shape_label(scene, lanes, b));
}

static b2BodyId body(b2WorldId world, b2BodyType type, float x, float y) {
    b2BodyDef def = b2DefaultBodyDef();
    def.type      = type;
    def.position  = (b2Pos){x, y};
    def.rotation  = b2MakeRot(0.0f);
    return b2CreateBody(world, &def);
}

static b2ShapeId falling_disk(b2BodyId id, float radius) {
    b2ShapeDef def          = b2DefaultShapeDef();
    def.enableSensorEvents  = true;
    def.enableContactEvents = true;
    def.enableHitEvents     = true;
    b2Circle geometry       = {.center = b2Vec2_zero, .radius = radius};
    return b2CreateCircleShape(id, &def, &geometry);
}

/* Same ordered recipe as Replay_fixture.build_lane. Do not use registry order. */
static bool build_lane(b2WorldId world, lane* item, int i) {
    float      x        = (float)i * 8.0f;
    b2ShapeDef solid    = b2DefaultShapeDef();
    item->bodies[FLOOR] = body(world, b2_staticBody, x, -0.25f);
    if (B2_IS_NULL(item->bodies[FLOOR])) return false;
    b2Polygon box = b2MakeBox(1.5f, 0.25f);
    item->shapes[FLOOR_SHAPE] =
        b2StoreShapeId(b2CreatePolygonShape(item->bodies[FLOOR], &solid, &box));

    b2ShapeDef sensor         = b2DefaultShapeDef();
    sensor.isSensor           = true;
    sensor.enableSensorEvents = true;
    b2Circle sensor_geometry  = {
         .center = {0.0f, 1.0f},
           .radius = 1.0f
    };
    item->shapes[SENSOR] =
        b2StoreShapeId(b2CreateCircleShape(item->bodies[FLOOR], &sensor, &sensor_geometry));

    item->bodies[FALLING] = body(world, b2_dynamicBody, x, 2.5f);
    if (B2_IS_NULL(item->bodies[FALLING])) return false;
    item->disk               = falling_disk(item->bodies[FALLING], 0.5f);
    item->shapes[FIRST_DISK] = b2StoreShapeId(item->disk);

    item->bodies[ANCHOR] = body(world, b2_staticBody, x + 3.0f, 4.0f);
    item->bodies[BOB]    = body(world, b2_dynamicBody, x + 3.0f, 3.0f);
    if (B2_IS_NULL(item->bodies[ANCHOR]) || B2_IS_NULL(item->bodies[BOB])) return false;
    b2Circle bob            = {.center = b2Vec2_zero, .radius = 0.25f};
    item->shapes[BOB_SHAPE] = b2StoreShapeId(b2CreateCircleShape(item->bodies[BOB], &solid, &bob));
    for (int j = 0; j < SECOND_DISK; ++j) {
        if (item->shapes[j] == 0) return false;
    }
    b2DistanceJointDef def = b2DefaultDistanceJointDef();
    def.base.bodyIdA       = item->bodies[ANCHOR];
    def.base.bodyIdB       = item->bodies[BOB];
    item->joint            = b2CreateDistanceJoint(world, &def);
    if (B2_IS_NULL(item->joint)) return false;
    b2Joint_SetForceThreshold(item->joint, 0.0f);
    return true;
}

static void push_bobs(lane* scene, int lanes) {
    for (int i = 0; i < lanes; ++i) {
        b2BodyId bob     = scene[i].bodies[BOB];
        b2Vec2   impulse = {(float)((i % 7) - 3) * 0.03125f, 0.0f};
        b2Body_ApplyLinearImpulse(bob, impulse, b2Body_GetPosition(bob), true);
    }
}

static bool replace_disks(lane* scene, int lanes) {
    for (int i = 0; i < lanes; ++i) {
        lane* item = &scene[i];
        b2DestroyShape(item->disk, true);
        b2BodyId falling = item->bodies[FALLING];
        b2Body_SetTransform(falling, (b2Pos){(float)i * 8.0f, 2.5f}, b2MakeRot(0.0f));
        b2Body_SetLinearVelocity(falling, b2Vec2_zero);
        b2Body_SetAngularVelocity(falling, 0.0f);
        item->disk = falling_disk(falling, 0.375f);
        if (B2_IS_NULL(item->disk)) return false;
        item->shapes[SECOND_DISK] = b2StoreShapeId(item->disk);
    }
    return true;
}

static void remove_joints(lane* scene, int lanes) {
    for (int i = 0; i < lanes; i += 4) {
        b2DestroyJoint(scene[i].joint);
        scene[i].joint = b2_nullJointId;
    }
}

static void body_states(writer* out, const lane* scene, int lanes) {
    word(out, (uint32_t)(lanes * BODY_COUNT));
    for (int i = 0; i < lanes; ++i) {
        for (int j = 0; j < BODY_COUNT; ++j) {
            b2BodyId         id = scene[i].bodies[j];
            b2WorldTransform t  = b2Body_GetTransform(id);
            b2Vec2           v  = b2Body_GetLinearVelocity(id);
            word(out, (uint32_t)(i * BODY_COUNT + j + 1));
            pose(out, t.p.x, t.p.y, t.q.c, t.q.s);
            single(out, v.x);
            single(out, v.y);
            single(out, b2Body_GetAngularVelocity(id));
            word(out, b2Body_IsAwake(id) ? 1 : 0);
        }
    }
}

static void events(writer* out, b2WorldId world, const lane* scene, int lanes) {
    b2BodyEvents movement = b2World_GetBodyEvents(world);
    word(out, (uint32_t)movement.moveCount);
    for (int i = 0; i < movement.moveCount; ++i) {
        const b2BodyMoveEvent* move = &movement.moveEvents[i];
        b2WorldTransform       t    = move->transform;
        identity(out, body_label(scene, lanes, move->bodyId));
        pose(out, t.p.x, t.p.y, t.q.c, t.q.s);
        word(out, move->fellAsleep ? 1 : 0);
    }
    b2SensorEvents sensor = b2World_GetSensorEvents(world);
    word(out, (uint32_t)sensor.beginCount);
    for (int i = 0; i < sensor.beginCount; ++i) {
        const b2SensorBeginTouchEvent* e = &sensor.beginEvents[i];
        shapes(out, scene, lanes, e->sensorShapeId, e->visitorShapeId);
    }
    word(out, (uint32_t)sensor.endCount);
    for (int i = 0; i < sensor.endCount; ++i) {
        const b2SensorEndTouchEvent* e = &sensor.endEvents[i];
        shapes(out, scene, lanes, e->sensorShapeId, e->visitorShapeId);
    }
    b2ContactEvents contact = b2World_GetContactEvents(world);
    word(out, (uint32_t)contact.beginCount);
    for (int i = 0; i < contact.beginCount; ++i) {
        const b2ContactBeginTouchEvent* e = &contact.beginEvents[i];
        shapes(out, scene, lanes, e->shapeIdA, e->shapeIdB);
    }
    word(out, (uint32_t)contact.endCount);
    for (int i = 0; i < contact.endCount; ++i) {
        const b2ContactEndTouchEvent* e = &contact.endEvents[i];
        shapes(out, scene, lanes, e->shapeIdA, e->shapeIdB);
    }
    word(out, (uint32_t)contact.hitCount);
    for (int i = 0; i < contact.hitCount; ++i) {
        const b2ContactHitEvent* e = &contact.hitEvents[i];
        shapes(out, scene, lanes, e->shapeIdA, e->shapeIdB);
        pose(out, e->point.x, e->point.y, e->normal.x, e->normal.y);
        single(out, e->approachSpeed);
    }
    b2JointEvents joints = b2World_GetJointEvents(world);
    word(out, (uint32_t)joints.count);
    for (int i = 0; i < joints.count; ++i)
        identity(out, joint_label(scene, lanes, joints.jointEvents[i].jointId));
}

CAMLprim value ocaml_box2d_test_replay_native(value workers, value plan, value output) {
    CAMLparam3(workers, plan, output);
    intnat lane_count = Long_val(Field(plan, LANES));
    intnat ticks      = Long_val(Field(plan, TICKS));
    intnat substeps   = Long_val(Field(plan, SUBSTEPS));
    double dt         = Double_val(Field(plan, DT));
    if (lane_count < 1 || lane_count > 512 || ticks < 1 || ticks > 1000 || substeps < 1 ||
        substeps > 64 || !isfinite(dt) || dt < 1.0 / 1000.0 || dt > 1.0 ||
        (Long_val(workers) != 1 && Long_val(workers) != 4))
        caml_invalid_argument("Unsupported test replay plan");
    int    lanes       = (int)lane_count;
    intnat impulse     = Long_val(Field(plan, IMPULSE));
    intnat replacement = Long_val(Field(plan, REPLACE_DISK));
    intnat remove      = Long_val(Field(plan, REMOVE_JOINT));
    writer out         = {.data = Bytes_val(output), .capacity = caml_string_length(output)};
    lane*  scene       = calloc((size_t)lanes, sizeof(*scene));
    if (scene == NULL) caml_raise_out_of_memory();
    if (!box2d_gate_try_enter()) {
        free(scene);
        caml_failwith("Could not hold the gate for the native replay");
    }
    b2WorldDef def       = b2DefaultWorldDef();
    def.gravity          = (b2Vec2){0.0f, -10.0f};
    def.enableSleep      = false;
    def.enableContinuous = false;
    def.workerCount      = Int_val(workers);
    b2WorldId world      = b2CreateWorld(&def);
    if (B2_IS_NULL(world)) out.error = "Could not create the native replay world";
    for (int i = 0; i < lanes && out.error == NULL; ++i) {
        if (!build_lane(world, &scene[i], i)) out.error = "Could not create a native replay lane";
    }
    for (int tick = 1; tick <= ticks && out.error == NULL; ++tick) {
        if (tick == impulse) push_bobs(scene, lanes);
        if (tick == replacement && !replace_disks(scene, lanes)) {
            out.error = "Could not replace a native replay disk";
            break;
        }
        if (tick == remove) remove_joints(scene, lanes);
        b2World_Step(world, (float)dt, (int)substeps);
        size_t frame = out.size;
        pair(&out, 0, (uint32_t)tick);
        body_states(&out, scene, lanes);
        events(&out, world, scene, lanes);
        if (out.error == NULL) store_word(out.data + frame, (uint32_t)(out.size - frame));
    }
    if (B2_IS_NON_NULL(world)) b2DestroyWorld(world);
    box2d_gate_leave();
    free(scene);
    if (out.error != NULL) caml_failwith(out.error);
    CAMLreturn(Val_long((intnat)out.size));
}
