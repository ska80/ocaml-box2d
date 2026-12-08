/* A replacement library for the loader test. Do not link this into Box2d. */
#include <box2d/base.h>

b2Version b2GetVersion(void) {
    return (b2Version){.major = 3, .minor = 2, .revision = 1};
}

bool b2IsDoublePrecision(void) {
    return false;
}
