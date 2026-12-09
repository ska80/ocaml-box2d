#pragma once

#include "world_control.h"

typedef struct {
    b2ShapeType type;
    union {
        b2Circle  circle;
        b2Capsule capsule;
        b2Polygon polygon;
        b2Segment segment;
    } data;
} box2d_geometry;

/* Read geometry values with the OCaml runtime and native gate held. The result
   contains only copied native data. */
bool      box2d_prepare_geometry(value source, b2WorldTransform transform, float density,
                                 box2d_geometry* geometry, b2MassData* mass);
b2ShapeId box2d_attach_geometry(b2BodyId body, const b2ShapeDef* def,
                                const box2d_geometry* geometry);

/* Validate mass at a new density without changing the live native shape. */
enum call_result box2d_measure_shape(b2ShapeId shape, float density, b2MassData* mass);
