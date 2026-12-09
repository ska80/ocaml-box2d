#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* The first member of an owned allocation. Both indices point to this entry. */
typedef struct {
    uint64_t token;
    uint64_t native_id;
} box2d_entry;

typedef struct box2d_index_slot box2d_index_slot;

typedef struct {
    box2d_index_slot* slots;
    size_t            capacity;
    size_t            count;
    size_t            used;
} box2d_index;

/* One registry per world and resource type. All access requires the native gate,
   except finalization when no handles to the world remain. */
typedef struct {
    box2d_index tokens;
    box2d_index native_ids;
} box2d_registry;

bool         box2d_registry_reserve(box2d_registry* registry);
box2d_entry* box2d_registry_find(const box2d_registry* registry, uint64_t token);
box2d_entry* box2d_registry_find_native(const box2d_registry* registry, uint64_t id);
/* Call after reserve succeeds. Returns false on a duplicate or zero key. */
bool         box2d_registry_insert(box2d_registry* registry, box2d_entry* entry);
/* Remove live token access but keep the native key for end events. */
void         box2d_registry_retire(box2d_registry* registry, const box2d_entry* entry);
/* Remove both keys without freeing the entry. */
void         box2d_registry_remove(box2d_registry* registry, const box2d_entry* entry);
/* Free the indices and live entries. Remove retired entries first. */
void         box2d_registry_clear(box2d_registry* registry);
