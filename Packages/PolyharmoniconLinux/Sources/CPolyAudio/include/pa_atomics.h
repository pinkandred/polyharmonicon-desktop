#ifndef PA_ATOMICS_H
#define PA_ATOMICS_H
#include <stdint.h>
// Acquire/release cells for lock-free hand-off between the audio thread and control threads (tape recorder ring, meters).
static inline int32_t pa_load_i32(const int32_t *p) { return __atomic_load_n(p, __ATOMIC_ACQUIRE); }
static inline void pa_store_i32(int32_t *p, int32_t v) { __atomic_store_n(p, v, __ATOMIC_RELEASE); }
static inline int64_t pa_load_i64(const int64_t *p) { return __atomic_load_n(p, __ATOMIC_ACQUIRE); }
static inline void pa_store_i64(int64_t *p, int64_t v) { __atomic_store_n(p, v, __ATOMIC_RELEASE); }
#endif
