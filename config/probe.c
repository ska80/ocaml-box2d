#include <box2d/box2d.h>
#include <float.h>

#if defined(BOX2D_DOUBLE_PRECISION)
    #error "Box2D double precision is not supported"
#endif

#if !defined(B2_VERSION_MAJOR) || !defined(B2_VERSION_MINOR) || !defined(B2_VERSION_REVISION) || \
    B2_VERSION_MAJOR != 3 || B2_VERSION_MINOR != 2 || B2_VERSION_REVISION != 0
    #error "Box2D headers must be version 3.2.0"
#endif

_Static_assert(sizeof(float) == 4 && FLT_RADIX == 2 && FLT_MANT_DIG == 24 && FLT_MAX_EXP == 128,
               "Box2D requires 32-bit floats");
_Static_assert(sizeof(b2Pos) == 2 * sizeof(float), "Box2D requires single-precision positions");

// Compile and link only. Double precision uses a different symbol for b2CreateWorld.
int main(void) {
    b2Version version = b2GetVersion();
    if (version.major != B2_VERSION_MAJOR || version.minor != B2_VERSION_MINOR ||
        version.revision != B2_VERSION_REVISION || b2IsDoublePrecision())
        return 1;

    b2WorldDef def   = b2DefaultWorldDef();
    b2WorldId  world = b2CreateWorld(&def);
    b2DestroyWorld(world);
    return 0;
}
