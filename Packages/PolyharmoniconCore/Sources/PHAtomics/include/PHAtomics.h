#ifndef PH_ATOMICS_H
#define PH_ATOMICS_H
#include <stdint.h>

// Minimal acquire/release cells for lock-free hand-off between the audio thread and control
// threads. (Swift's Synchronization.Atomic needs a newer OS than the iPad target, and the
// old OSAtomic* calls are Darwin-only.)
static inline int32_t ph_load_i32(const int32_t *p) { return __atomic_load_n(p, __ATOMIC_ACQUIRE); }
static inline void ph_store_i32(int32_t *p, int32_t v) { __atomic_store_n(p, v, __ATOMIC_RELEASE); }
static inline int32_t ph_incr_i32(int32_t *p) { return __atomic_add_fetch(p, 1, __ATOMIC_ACQ_REL); }
static inline int64_t ph_load_i64(const int64_t *p) { return __atomic_load_n(p, __ATOMIC_ACQUIRE); }
static inline void ph_store_i64(int64_t *p, int64_t v) { __atomic_store_n(p, v, __ATOMIC_RELEASE); }
#endif
