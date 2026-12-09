#include "world_control.h"

#include <pthread.h>
#include <stdlib.h>

static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;

bool box2d_gate_try_enter(void) {
    return pthread_mutex_trylock(&gate) == 0;
}

void box2d_gate_enter_cleanup(void) {
    if (pthread_mutex_lock(&gate) != 0) abort();
}

void box2d_gate_leave(void) {
    if (pthread_mutex_unlock(&gate) != 0) abort();
}

void* box2d_snapshot_resize(void* storage, size_t bytes) {
    return realloc(storage, bytes);
}
