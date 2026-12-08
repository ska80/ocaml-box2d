#pragma once

#include <box2d/base.h>
#include <caml/mlvalues.h>

/* A process-wide gate. Never call an allocating OCaml function while it is held. */
bool box2d_gate_try_enter(void);
void box2d_gate_enter_cleanup(void);
void box2d_gate_leave(void);

struct box2d_runtime_info {
    b2Version version;
    bool      double_precision;
};

/* Read while holding the gate. Copy to OCaml only after leaving it. */
struct box2d_runtime_info box2d_read_runtime_info(void);
bool                      box2d_runtime_is_compatible(struct box2d_runtime_info info);
value                     box2d_copy_runtime_info(struct box2d_runtime_info info);

/* Used by the test fixture with the gate held. */
int box2d_live_world_count(void);
