#include "registry.h"

#include <stdlib.h>

struct box2d_index_slot {
    uint64_t     key;   /* Zero means this slot has never been used. */
    box2d_entry* entry; /* NULL with a nonzero key keeps the probe chain intact. */
};

static size_t slot_index(uint64_t key, size_t capacity) {
    key ^= key >> 30;
    key *= UINT64_C(0xbf58476d1ce4e5b9);
    key ^= key >> 27;
    key *= UINT64_C(0x94d049bb133111eb);
    key ^= key >> 31;
    return (size_t)key & (capacity - 1);
}

static box2d_index_slot* find_slot(const box2d_index* index, uint64_t key) {
    if (key == 0 || index->capacity == 0) return NULL;
    size_t i = slot_index(key, index->capacity);
    for (;;) {
        box2d_index_slot* slot = &index->slots[i];
        if (slot->key == 0) return NULL;
        if (slot->entry != NULL && slot->key == key) return slot;
        i = (i + 1) & (index->capacity - 1);
    }
}

static void insert_slot(box2d_index* index, uint64_t key, box2d_entry* entry) {
    size_t i = slot_index(key, index->capacity);
    while (index->slots[i].entry != NULL)
        i = (i + 1) & (index->capacity - 1);
    box2d_index_slot* slot = &index->slots[i];
    if (slot->key == 0) ++index->used;
    slot->key   = key;
    slot->entry = entry;
    ++index->count;
}

static bool reserve_slot(box2d_index* index) {
    if (index->used < index->capacity / 2) return true;
    size_t capacity = index->capacity;
    if (capacity == 0) {
        capacity = 16;
    } else if (index->count >= capacity / 2) {
        if (capacity > SIZE_MAX / 2) return false;
        capacity *= 2;
    }
    if (capacity > SIZE_MAX / sizeof(box2d_index_slot)) return false;
    box2d_index next = {.slots = calloc(capacity, sizeof(box2d_index_slot)), .capacity = capacity};
    if (next.slots == NULL) return false;
    for (size_t i = 0; i < index->capacity; ++i) {
        const box2d_index_slot* slot = &index->slots[i];
        if (slot->entry != NULL) insert_slot(&next, slot->key, slot->entry);
    }
    free(index->slots);
    *index = next;
    return true;
}

bool box2d_registry_reserve(box2d_registry* registry) {
    return reserve_slot(&registry->tokens) && reserve_slot(&registry->native_ids);
}

box2d_entry* box2d_registry_find(const box2d_registry* registry, uint64_t token) {
    const box2d_index_slot* slot = find_slot(&registry->tokens, token);
    return slot == NULL ? NULL : slot->entry;
}

box2d_entry* box2d_registry_find_native(const box2d_registry* registry, uint64_t id) {
    const box2d_index_slot* slot = find_slot(&registry->native_ids, id);
    return slot == NULL ? NULL : slot->entry;
}

bool box2d_registry_insert(box2d_registry* registry, box2d_entry* entry) {
    if (entry->token == 0 || entry->native_id == 0 ||
        box2d_registry_find(registry, entry->token) != NULL ||
        box2d_registry_find_native(registry, entry->native_id) != NULL)
        return false;
    insert_slot(&registry->tokens, entry->token, entry);
    insert_slot(&registry->native_ids, entry->native_id, entry);
    return true;
}

static void remove_slot(box2d_index* index, uint64_t key) {
    box2d_index_slot* slot = find_slot(index, key);
    if (slot != NULL) {
        slot->entry = NULL;
        --index->count;
    }
}

void box2d_registry_retire(box2d_registry* registry, const box2d_entry* entry) {
    remove_slot(&registry->tokens, entry->token);
}

void box2d_registry_remove(box2d_registry* registry, const box2d_entry* entry) {
    box2d_registry_retire(registry, entry);
    remove_slot(&registry->native_ids, entry->native_id);
}

void box2d_registry_clear(box2d_registry* registry) {
    for (size_t i = 0; i < registry->tokens.capacity; ++i) {
        free(registry->tokens.slots[i].entry);
    }
    free(registry->tokens.slots);
    free(registry->native_ids.slots);
    *registry = (box2d_registry){0};
}
