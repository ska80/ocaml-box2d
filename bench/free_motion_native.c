#define _POSIX_C_SOURCE 200809L
#include "perf_clock.h"
#include "registry.h"

#include <box2d/box2d.h>
#include <box2d/constants.h>
#include <inttypes.h>
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ROW_BYTES      (sizeof(int64_t) + 4 * sizeof(float) + sizeof(int32_t))
#define PAIR_BYTES     (2 * sizeof(int64_t))
#define HIT_COMPONENTS 5

typedef struct {
    void*   storage;
    size_t  capacity;
    int64_t metadata[3];
} buffer;

typedef struct {
    int64_t* bodies;
    float *  x, *y, *cosine, *sine;
    int32_t* asleep;
} columns;

typedef struct {
    uint64_t native, capture, step_total, transfer, application, total;
} sample;

typedef struct {
    size_t   count, bytes;
    uint64_t ns;
} growth;

static void require(bool ok, const char* error) {
    if (!ok) {
        fprintf(stderr, "%s\n", error);
        exit(EXIT_FAILURE);
    }
}

static int argument(const char* text, int lower, int upper) {
    char* end;
    long  n = strtol(text, &end, 10);
    require(text != end && *end == '\0' && n >= lower && n <= upper, "Unsupported benchmark size");
    return (int)n;
}

static columns split(buffer b) {
    int64_t* bodies = b.storage;
    float*   x      = (float*)(bodies + b.capacity);
    return (columns){bodies,
                     x,
                     x + b.capacity,
                     x + 2 * b.capacity,
                     x + 3 * b.capacity,
                     (int32_t*)(x + 4 * b.capacity)};
}

static void reserve(buffer* bank, size_t count, size_t row_bytes, growth* warm) {
    if (bank->capacity >= count) return;
    size_t capacity = 16;
    while (capacity < count)
        capacity *= 2;
    size_t   bytes   = capacity * row_bytes;
    uint64_t start   = perf_now_ns();
    void*    storage = realloc(bank->storage, bytes);
    warm->ns += perf_now_ns() - start;
    require(storage != NULL, "Could not grow the C movement bank");
    bank->storage  = storage;
    bank->capacity = capacity;
    ++warm->count;
    warm->bytes += bytes;
}

static void register_identity(box2d_registry* registry, uint64_t key, int i) {
    /* Equivalent local identities, without inspecting Box2D's ID layout.
       Use the same native-key index as the binding for a matched copy. */
    require(box2d_registry_reserve(registry), "Could not reserve the C identity registry");
    box2d_entry* entry = malloc(sizeof(*entry));
    require(entry != NULL, "Could not reserve a C identity");
    *entry = (box2d_entry){.token = (uint64_t)i + 1, .native_id = key};
    require(box2d_registry_insert(registry, entry), "Duplicate C resource identity");
}

static void register_body(box2d_registry* registry, b2BodyId id, int i) {
    register_identity(registry, b2StoreBodyId(id), i);
}

static void prepare_motion(b2WorldId world, int count, int active, box2d_registry* registry) {
    b2ShapeDef shape  = b2DefaultShapeDef();
    b2Circle   circle = {.center = b2Vec2_zero, .radius = 0.25f};
    for (int i = 0; i < count; ++i) {
        bool      moving = i < active;
        int       row    = moving ? i : i - active;
        int       band   = moving ? 0 : 2048;
        b2BodyDef def    = b2DefaultBodyDef();
        def.type         = b2_dynamicBody;
        def.position     = (b2Pos){(float)((row % 256) * 3), (float)((row / 256) * 3 + band)};
        def.rotation     = b2MakeRot(0.0f);
        if (moving && active < count) def.enableSleep = false;
        b2BodyId id = b2CreateBody(world, &def);
        require(B2_IS_NON_NULL(id), "Could not create a C body");
        require(B2_IS_NON_NULL(b2CreateCircleShape(id, &shape, &circle)),
                "Could not create a C circle");
        if (moving)
            b2Body_SetLinearVelocity(id, (b2Vec2){1.5f, 0.25f});
        else {
            b2Body_SetAwake(id, false);
            require(!b2Body_IsAwake(id), "Could not set the idle C body asleep");
        }
        register_body(registry, id, i);
    }
}

static double stack_x(int i) {
    return 3.0 * (double)(i / 5);
}
static double stack_rest_y(int i) {
    return 0.4375 + 0.875 * (double)(i % 5);
}
static double stack_start_y(int i) {
    return stack_rest_y(i) + 0.03125 * (double)(i % 5 + 1);
}

static void prepare_stacks(b2WorldId world, int count, box2d_registry* registry) {
    int       column_count = (count + 4) / 5;
    float     half_span    = 1.5f * (float)(column_count - 1);
    b2BodyDef floor_def    = b2DefaultBodyDef();
    floor_def.position     = (b2Pos){half_span, -0.25f};
    floor_def.rotation     = b2MakeRot(0.0f);
    b2BodyId floor         = b2CreateBody(world, &floor_def);
    require(B2_IS_NON_NULL(floor), "Could not create the stack floor");
    b2ShapeDef shape     = b2DefaultShapeDef();
    b2Polygon  floor_box = b2MakeBox(half_span + 1.25f, 0.25f);
    require(B2_IS_NON_NULL(b2CreatePolygonShape(floor, &shape, &floor_box)),
            "Could not create the stack floor shape");
    b2Polygon box = b2MakeBox(0.4375f, 0.4375f);
    for (int i = 0; i < count; ++i) {
        b2BodyDef def = b2DefaultBodyDef();
        def.type      = b2_dynamicBody;
        def.position  = (b2Pos){(float)stack_x(i), (float)stack_start_y(i)};
        def.rotation  = b2MakeRot(0.0f);
        b2BodyId id   = b2CreateBody(world, &def);
        require(B2_IS_NON_NULL(id), "Could not create a stack body");
        require(B2_IS_NON_NULL(b2CreatePolygonShape(id, &shape, &box)),
                "Could not create a stack box");
        register_body(registry, id, i);
    }
}

typedef struct {
    int drift_um, height_um, sine_ppm;
} stability;

static stability check_stability(bool stacking, buffer b, int count) {
    if (!stacking) return (stability){-1, -1, -1};
    columns data = split(b);
    bool*   seen = calloc((size_t)count, sizeof(*seen));
    require(seen != NULL, "Could not allocate stack validation array");
    double drift = 0.0, height = 0.0, tilt = 0.0;
    for (int row = 0; row < count; ++row) {
        int64_t token = data.bodies[row];
        require(token > 0 && token <= count, "Unknown stack row");
        int i = (int)token - 1;
        require(!seen[i] && data.cosine[row] > 0.0f, "Duplicate row or overturned C box");
        seen[i] = true;
        drift   = fmax(drift, fabs((double)data.x[row] - stack_x(i)));
        height  = fmax(height, fabs((double)data.y[row] - stack_rest_y(i)));
        tilt    = fmax(tilt, fabs((double)data.sine[row]));
    }
    free(seen);
    if (drift > 0.1 || height > 0.05 || tilt > 0.05) {
        fprintf(stderr, "Unstable C stack: drift %.6f m, height error %.6f m, tilt sine %.6f\n",
                drift, height, tilt);
        exit(EXIT_FAILURE);
    }
    return (stability){(int)ceil(drift * 1e6), (int)ceil(height * 1e6), (int)ceil(tilt * 1e6)};
}

/* A static target and a dynamic visitor per cell. Half the targets are
   sensors. Each family has both parities, so every measured step has
   begins and ends. */
static b2Vec2 cell(int i) {
    return (b2Vec2){(float)((i % 256) * 4), (float)((i / 256) * 4)};
}

static void prepare_events(b2WorldId world, int count, box2d_registry* bodies,
                           box2d_registry* shapes, b2BodyId* visitors) {
    b2Circle   circle                 = {.center = b2Vec2_zero, .radius = 0.5f};
    b2ShapeDef visitor_shape          = b2DefaultShapeDef();
    visitor_shape.enableSensorEvents  = true;
    visitor_shape.enableContactEvents = true;
    visitor_shape.enableHitEvents     = true;
    for (int i = 0; i < count; ++i) {
        b2Vec2    p      = cell(i);
        bool      sensor = i % 4 >= 2;
        b2BodyDef fixed  = b2DefaultBodyDef();
        fixed.position   = (b2Pos){p.x, p.y};
        fixed.rotation   = b2MakeRot(0.0f);
        b2BodyId target  = b2CreateBody(world, &fixed);
        require(B2_IS_NON_NULL(target), "Could not create an event target");
        b2ShapeDef target_shape          = b2DefaultShapeDef();
        target_shape.isSensor            = sensor;
        target_shape.enableSensorEvents  = sensor;
        target_shape.enableContactEvents = !sensor;
        target_shape.enableHitEvents     = !sensor;
        b2ShapeId a                      = b2CreateCircleShape(target, &target_shape, &circle);
        require(B2_IS_NON_NULL(a), "Could not attach the target shape");
        b2BodyDef moving = b2DefaultBodyDef();
        moving.type      = b2_dynamicBody;
        moving.position  = (b2Pos){p.x, p.y + 2.0f};
        moving.rotation  = b2MakeRot(0.0f);
        b2BodyId visitor = b2CreateBody(world, &moving);
        require(B2_IS_NON_NULL(visitor), "Could not create an event visitor");
        b2ShapeId b = b2CreateCircleShape(visitor, &visitor_shape, &circle);
        require(B2_IS_NON_NULL(b), "Could not attach the visitor shape");
        visitors[i] = visitor;
        register_body(bodies, visitor, i);
        register_identity(shapes, b2StoreShapeId(a), 2 * i);
        register_identity(shapes, b2StoreShapeId(b), 2 * i + 1);
    }
}

static void place_visitors(const b2BodyId* visitors, int count, int tick) {
    for (int i = 0; i < count; ++i) {
        b2Vec2 p      = cell(i);
        bool   inside = (i + tick) % 2 != 0;
        float  speed  = inside && i % 4 < 2 ? -4.0f : 0.0f;
        b2Body_SetTransform(visitors[i], (b2Pos){p.x, p.y + (inside ? 0.875f : 2.0f)},
                            b2MakeRot(0.0f));
        b2Body_SetLinearVelocity(visitors[i], (b2Vec2){0.0f, speed});
    }
}

enum family { SENSOR_BEGIN, SENSOR_END, CONTACT_BEGIN, CONTACT_END, CONTACT_HIT, FAMILY_COUNT };
typedef struct {
    buffer rows[FAMILY_COUNT];
} event_buffers;

static size_t event_bytes(int family) {
    return PAIR_BYTES + (family == CONTACT_HIT ? HIT_COMPONENTS * sizeof(float) : 0);
}

static int64_t shape_token(const box2d_registry* shapes, b2ShapeId id) {
    const box2d_entry* entry = box2d_registry_find_native(shapes, b2StoreShapeId(id));
    require(entry != NULL && entry->token > 0 && entry->token <= INT64_MAX,
            "Invalid C event shape identity");
    return (int64_t)entry->token;
}

static void shape_pair(buffer* target, int i, const box2d_registry* shapes, b2ShapeId a,
                       b2ShapeId b) {
    int64_t* tokens                      = target->storage;
    tokens[i]                            = shape_token(shapes, a);
    tokens[target->capacity + (size_t)i] = shape_token(shapes, b);
}

static float* hit_components(buffer rows) {
    return (float*)((int64_t*)rows.storage + 2 * rows.capacity);
}

static void capture_shape_events(event_buffers* next, const box2d_registry* shapes,
                                 b2SensorEvents sensors, b2ContactEvents contacts, int expected,
                                 int sequence, growth* warm) {
    int endings = sequence == 1 ? 0 : expected;
    if (sensors.beginCount != expected || sensors.endCount != endings ||
        contacts.beginCount != expected || contacts.endCount != endings ||
        contacts.hitCount != expected) {
        fprintf(
            stderr,
            "Tick %d: expected %d starts/hits and %d ends; got sensor %d/%d, contact %d/%d/%d\n",
            sequence, expected, endings, sensors.beginCount, sensors.endCount, contacts.beginCount,
            contacts.endCount, contacts.hitCount);
        exit(EXIT_FAILURE);
    }
    require(sensors.beginEvents && contacts.beginEvents && contacts.hitEvents &&
                (endings == 0 || (sensors.endEvents && contacts.endEvents)),
            "Missing native event array");
    int counts[] = {sensors.beginCount, sensors.endCount, contacts.beginCount, contacts.endCount,
                    contacts.hitCount};
    for (int family = 0; family < FAMILY_COUNT; ++family) {
        buffer* target = &next->rows[family];
        reserve(target, (size_t)counts[family], event_bytes(family), warm);
        target->metadata[0] = counts[family];
        target->metadata[1] = 1;
        target->metadata[2] = sequence;
    }
    for (int i = 0; i < sensors.beginCount; ++i) {
        const b2SensorBeginTouchEvent* e = &sensors.beginEvents[i];
        shape_pair(&next->rows[SENSOR_BEGIN], i, shapes, e->sensorShapeId, e->visitorShapeId);
    }
    for (int i = 0; i < sensors.endCount; ++i) {
        const b2SensorEndTouchEvent* e = &sensors.endEvents[i];
        shape_pair(&next->rows[SENSOR_END], i, shapes, e->sensorShapeId, e->visitorShapeId);
    }
    for (int i = 0; i < contacts.beginCount; ++i) {
        const b2ContactBeginTouchEvent* e = &contacts.beginEvents[i];
        shape_pair(&next->rows[CONTACT_BEGIN], i, shapes, e->shapeIdA, e->shapeIdB);
    }
    for (int i = 0; i < contacts.endCount; ++i) {
        const b2ContactEndTouchEvent* e = &contacts.endEvents[i];
        shape_pair(&next->rows[CONTACT_END], i, shapes, e->shapeIdA, e->shapeIdB);
    }
    buffer* hits = &next->rows[CONTACT_HIT];
    if (contacts.hitCount > 0) {
        float* components = hit_components(*hits);
        for (int i = 0; i < contacts.hitCount; ++i) {
            const b2ContactHitEvent* e = &contacts.hitEvents[i];
            shape_pair(hits, i, shapes, e->shapeIdA, e->shapeIdB);
            float fields[] = {e->point.x, e->point.y, e->normal.x, e->normal.y, e->approachSpeed};
            require(e->approachSpeed > 0.0f, "Invalid C contact speed");
            for (int j = 0; j < HIT_COMPONENTS; ++j) {
                require(isfinite(fields[j]), "Invalid C hit component");
                components[(size_t)j * hits->capacity + (size_t)i] = fields[j];
            }
        }
    }
}

static void capture(b2WorldId world, const box2d_registry* registry, int count, int sequence,
                    buffer* next, growth* warm, event_buffers* shape_events,
                    const box2d_registry* shapes) {
    b2BodyEvents events = b2World_GetBodyEvents(world);
    require(events.moveCount == count && (count == 0 || events.moveEvents != NULL),
            "Wrong C movement count");
    if (count > 0) {
        reserve(next, (size_t)count, ROW_BYTES, warm);
        columns dest = split(*next);
        for (int i = 0; i < count; ++i) {
            const b2BodyMoveEvent* event = &events.moveEvents[i];
            const box2d_entry*     entry =
                box2d_registry_find_native(registry, b2StoreBodyId(event->bodyId));
            b2WorldTransform pose = event->transform;
            require(entry != NULL && entry->token > 0 && entry->token <= INT64_MAX &&
                        isfinite(pose.p.x) && isfinite(pose.p.y) && isfinite(pose.q.c) &&
                        isfinite(pose.q.s),
                    "Invalid C movement row");
            dest.bodies[i] = (int64_t)entry->token;
            dest.x[i]      = pose.p.x;
            dest.y[i]      = pose.p.y;
            dest.cosine[i] = pose.q.c;
            dest.sine[i]   = pose.q.s;
            dest.asleep[i] = event->fellAsleep ? 1 : 0;
        }
    }
    b2SensorEvents  sensors  = b2World_GetSensorEvents(world);
    b2ContactEvents contacts = b2World_GetContactEvents(world);
    b2JointEvents   joints   = b2World_GetJointEvents(world);
    require(joints.count == 0, "Unexpected joint report");
    if (shape_events != NULL)
        capture_shape_events(shape_events, shapes, sensors, contacts, count / 4, sequence, warm);
    else
        require(sensors.beginCount == 0 && sensors.endCount == 0 && contacts.beginCount == 0 &&
                    contacts.endCount == 0 && contacts.hitCount == 0,
                "This benchmark should have only movement events");
    next->metadata[0] = count;
    next->metadata[1] = 1;
    next->metadata[2] = sequence;
}

static void copy_into(buffer source, buffer* target) {
    size_t count = (size_t)source.metadata[0];
    require(target->capacity >= count, "Short C output buffer");
    if (count > 0) {
        columns src = split(source), dest = split(*target);
        memcpy(dest.bodies, src.bodies, count * sizeof(int64_t));
        memcpy(dest.x, src.x, count * sizeof(float));
        memcpy(dest.y, src.y, count * sizeof(float));
        memcpy(dest.cosine, src.cosine, count * sizeof(float));
        memcpy(dest.sine, src.sine, count * sizeof(float));
        memcpy(dest.asleep, src.asleep, count * sizeof(int32_t));
    }
    memcpy(target->metadata, source.metadata, sizeof(source.metadata));
}

static double process(buffer b) {
    size_t count = (size_t)b.metadata[0];
    if (count == 0) return 0.0;
    columns data = split(b);
    double  sum  = 0.0;
    for (size_t i = 0; i < count; ++i) {
        require(data.bodies[i] > 0, "Invalid C output identity");
        sum += (double)data.x[i] + data.y[i] + data.cosine[i] + data.sine[i] + data.asleep[i];
    }
    return sum;
}

static void copy_events(const event_buffers* source, event_buffers* dest) {
    for (int family = 0; family < FAMILY_COUNT; ++family) {
        buffer  from = source->rows[family];
        buffer* to   = &dest->rows[family];
        size_t  size = (size_t)from.metadata[0];
        require(to->capacity >= size, "Short C event output buffer");
        if (size > 0) {
            const int64_t* a = from.storage;
            int64_t*       b = to->storage;
            memcpy(b, a, size * sizeof(*a));
            memcpy(b + to->capacity, a + from.capacity, size * sizeof(*a));
            if (family == CONTACT_HIT) {
                const float* input  = hit_components(from);
                float*       output = hit_components(*to);
                for (int field = 0; field < HIT_COMPONENTS; ++field)
                    memcpy(output + (size_t)field * to->capacity,
                           input + (size_t)field * from.capacity, size * sizeof(*input));
            }
        }
        memcpy(to->metadata, from.metadata, sizeof(from.metadata));
    }
}

static double process_events(const event_buffers* events) {
    double sum = 0.0;
    for (int family = 0; family < FAMILY_COUNT; ++family) {
        buffer         rows   = events->rows[family];
        size_t         count  = (size_t)rows.metadata[0];
        const int64_t* tokens = rows.storage;
        const float*   hit    = family == CONTACT_HIT ? hit_components(rows) : NULL;
        for (size_t i = 0; i < count; ++i) {
            require(tokens[i] > 0 && tokens[i + rows.capacity] > 0,
                    "Invalid copied C shape identity");
            double row = 1.0;
            if (hit != NULL) {
                for (int field = 0; field < HIT_COMPONENTS; ++field)
                    row += (double)hit[(size_t)field * rows.capacity + i];
            }
            sum += row;
        }
    }
    return sum;
}

static uint32_t mix_word(uint32_t state, uint32_t word) {
    return (state ^ word) * UINT32_C(16777619);
}

/* Outside timing: mix row counts, logical identities, and hit float bits in
   native family order. The OCaml side maps binding tokens to these labels. */
static uint32_t event_fingerprint(const event_buffers* events) {
    uint32_t hash = UINT32_C(2166136261);
    for (int family = 0; family < FAMILY_COUNT; ++family) {
        buffer         rows   = events->rows[family];
        size_t         count  = (size_t)rows.metadata[0];
        const int64_t* tokens = rows.storage;
        const float*   hit    = family == CONTACT_HIT ? hit_components(rows) : NULL;
        hash                  = mix_word(hash, (uint32_t)count);
        for (size_t i = 0; i < count; ++i) {
            hash = mix_word(hash, (uint32_t)tokens[i]);
            hash = mix_word(hash, (uint32_t)tokens[i + rows.capacity]);
            if (hit != NULL) {
                for (int field = 0; field < HIT_COMPONENTS; ++field) {
                    uint32_t bits;
                    memcpy(&bits, &hit[(size_t)field * rows.capacity + i], sizeof(bits));
                    hash = mix_word(hash, bits);
                }
            }
        }
    }
    return hash;
}

int main(int argc, char** argv) {
    require(argc == 7, "Use free_motion_native <bodies> <warmup ticks> <measured ticks> <workers> "
                       "<active percent> <scene>");
    int  count     = argument(argv[1], 1, 100000);
    int  warmup    = argument(argv[2], 2, 100000);
    int  ticks     = argument(argv[3], 1, 100000);
    int  workers   = argument(argv[4], 1, B2_MAX_WORKERS);
    int  active    = count * argument(argv[5], 0, 100) / 100;
    bool stacking  = strcmp(argv[6], "stacking") == 0;
    bool reporting = strcmp(argv[6], "events") == 0;
    require(stacking || reporting || strcmp(argv[6], "motion") == 0, "Unknown benchmark scene");
    require((!stacking && !reporting) || active == count, "The scene requires all bodies awake");
    require(!reporting || count % 4 == 0, "The event scene needs a multiple of four visitors");
    b2Version version = b2GetVersion();
    require(version.major == 3 && version.minor == 2 && version.revision == 0 &&
                !b2IsDoublePrecision(),
            "Expected single-precision Box2D 3.2.0");
    require(perf_now_ns() > 0, "CLOCK_MONOTONIC unavailable");
    sample* samples = malloc((size_t)ticks * sizeof(*samples));
    require(samples != NULL, "Could not allocate samples");
    b2WorldDef def       = b2DefaultWorldDef();
    def.workerCount      = workers;
    def.gravity          = (b2Vec2){0.0f, stacking ? -10.0f : 0.0f};
    def.enableSleep      = active < count;
    def.enableContinuous = false;
    b2WorldId world      = b2CreateWorld(&def);
    require(B2_IS_NON_NULL(world), "Could not create the C world");
    box2d_registry registry = {0}, shapes = {0};
    b2BodyId*      visitors = NULL;
    if (stacking)
        prepare_stacks(world, count, &registry);
    else if (reporting) {
        visitors = malloc((size_t)count * sizeof(*visitors));
        require(visitors != NULL, "Could not allocate the visitor handles");
        prepare_events(world, count, &registry, &shapes, visitors);
    } else
        prepare_motion(world, count, active, &registry);
    event_buffers staged_events[2] = {0}, copied_events = {0};
    buffer        banks[2]    = {0};
    uint64_t      start       = perf_now_ns();
    buffer        destination = {.capacity = (size_t)active};
    if (active > 0) destination.storage = malloc((size_t)active * ROW_BYTES);
    if (reporting) {
        size_t capacity = (size_t)(count / 4);
        for (int family = 0; family < FAMILY_COUNT; ++family) {
            buffer* output  = &copied_events.rows[family];
            output->storage = malloc(capacity * event_bytes(family));
            require(output->storage != NULL, "Could not allocate the C event output");
            output->capacity = capacity;
        }
    }
    uint64_t caller_alloc = perf_now_ns() - start;
    require(active == 0 || destination.storage != NULL, "Could not allocate the C output buffer");
    growth    warm       = {0};
    size_t    warm_bytes = 0, grows = 0;
    double    checksum         = 0.0;
    stability warm_quality     = {0};
    uint32_t  warm_fingerprint = 0;
    for (int i = 0; i < warmup + ticks; ++i) {
        if (i == warmup) {
            warm_quality = check_stability(stacking, destination, count);
            if (reporting) warm_fingerprint = event_fingerprint(&copied_events);
            warm_bytes = b2GetByteCount();
            grows      = warm.count;
        }
        if (reporting) place_visitors(visitors, count, i + 1);
        uint64_t t0 = perf_now_ns();
        b2World_Step(world, (float)(1.0 / 60.0), 4);
        uint64_t       native_end  = perf_now_ns();
        buffer*        next        = &banks[i % 2];
        event_buffers* next_events = reporting ? &staged_events[i % 2] : NULL;
        capture(world, &registry, active, i + 1, next, &warm, next_events, &shapes);
        uint64_t t1 = perf_now_ns();
        copy_into(*next, &destination);
        if (reporting) copy_events(next_events, &copied_events);
        uint64_t t2  = perf_now_ns();
        double   sum = process(destination);
        if (reporting) sum += process_events(&copied_events);
        if (i >= warmup) checksum += sum;
        uint64_t t3 = perf_now_ns();
        if (i >= warmup) {
            samples[i - warmup] =
                (sample){native_end - t0, t1 - native_end, t1 - t0, t2 - t1, t3 - t2, t3 - t0};
        }
    }
    size_t    end_bytes       = b2GetByteCount();
    stability end_quality     = check_stability(stacking, destination, count);
    uint32_t  end_fingerprint = reporting ? event_fingerprint(&copied_events) : 0;
    require(warm.count == grows, "The C snapshot banks grew during the timed loop");
    free(visitors);
    for (int family = 0; family < FAMILY_COUNT; ++family) {
        free(staged_events[0].rows[family].storage);
        free(staged_events[1].rows[family].storage);
        free(copied_events.rows[family].storage);
    }
    box2d_registry_clear(&shapes);
    free(destination.storage);
    free(banks[0].storage);
    free(banks[1].storage);
    box2d_registry_clear(&registry);
    b2DestroyWorld(world);
    printf("summary,%.17g,%zu,%zu,%zu,%zu,%" PRIu64 ",%" PRIu64
           ",0,0,0,0,0,0,%zu,%d,%d,%d,%d,%d,%d,%08" PRIx32 ",%08" PRIx32 "\n",
           checksum, warm_bytes, end_bytes, grows, warm.bytes, warm.ns, caller_alloc,
           b2GetByteCount(), warm_quality.drift_um, warm_quality.height_um, warm_quality.sine_ppm,
           end_quality.drift_um, end_quality.height_um, end_quality.sine_ppm, warm_fingerprint,
           end_fingerprint);
    for (int i = 0; i < ticks; ++i) {
        sample s = samples[i];
        printf("%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 "\n",
               s.native, s.capture, s.step_total, s.transfer, s.application, s.total);
    }
    free(samples);
    return EXIT_SUCCESS;
}
