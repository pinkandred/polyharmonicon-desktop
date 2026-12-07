/* LD_PRELOAD shim: counts malloc/calloc/realloc/posix_memalign calls (exported counter `ph_malloc_count`, glibc internals underneath).
 * The lab's `noalloc` command reads it around the engines' process() loops. */
#include <stddef.h>
volatile unsigned long ph_malloc_count = 0;
extern void *__libc_malloc(size_t); extern void *__libc_calloc(size_t, size_t); extern void *__libc_realloc(void *, size_t);
extern void *__libc_memalign(size_t, size_t);
void *malloc(size_t n) { ph_malloc_count++; return __libc_malloc(n); }
void *calloc(size_t a, size_t b) { ph_malloc_count++; return __libc_calloc(a, b); }
void *realloc(void *p, size_t n) { ph_malloc_count++; return __libc_realloc(p, n); }
int posix_memalign(void **out, size_t al, size_t n) { ph_malloc_count++; void *p = __libc_memalign(al, n); if (!p) return 12; *out = p; return 0; }
void *aligned_alloc(size_t al, size_t n) { ph_malloc_count++; return __libc_memalign(al, n); }
