/* Load this fixture before Box2D. Any attempt to create a world must abort. */
#include <box2d/box2d.h>
#include <stdlib.h>

#ifdef TEST_WRONG_VERSION
b2Version b2GetVersion(void) {
    return (b2Version){.major = 3, .minor = 2, .revision = 1};
}
#endif

b2WorldDef b2DefaultWorldDef(void) {
    abort();
}

/* Supply the single-precision symbol that the bytecode loader needs even when
   it loads a real double-precision library. The binding must not call it. */
b2WorldId b2CreateWorld(const b2WorldDef* def) {
    (void)def;
    abort();
}
