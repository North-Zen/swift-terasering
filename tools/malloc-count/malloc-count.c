// LD_PRELOAD shim that counts calls to malloc, calloc, realloc, posix_memalign, aligned_alloc and memalign made by the
// process and by the libraries it loads. Prints "MALLOCS <n>" on stderr at exit. Linux with glibc only.
// Used by scripts/bench-linux.sh to check that a baseline really allocates on every iteration. Not part of the library.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern void *__libc_malloc(size_t);
extern void *__libc_calloc(size_t, size_t);
extern void *__libc_realloc(void *, size_t);
extern void *__libc_memalign(size_t, size_t);

static volatile unsigned long mallocs = 0;

void *malloc(size_t n) { __atomic_fetch_add(&mallocs, 1, __ATOMIC_RELAXED); return __libc_malloc(n); }
void *calloc(size_t a, size_t b) { __atomic_fetch_add(&mallocs, 1, __ATOMIC_RELAXED); return __libc_calloc(a, b); }
void *realloc(void *p, size_t n) { __atomic_fetch_add(&mallocs, 1, __ATOMIC_RELAXED); return __libc_realloc(p, n); }
void *memalign(size_t a, size_t n) { __atomic_fetch_add(&mallocs, 1, __ATOMIC_RELAXED); return __libc_memalign(a, n); }
void *aligned_alloc(size_t a, size_t n) { __atomic_fetch_add(&mallocs, 1, __ATOMIC_RELAXED); return __libc_memalign(a, n); }
int posix_memalign(void **out, size_t a, size_t n) {
    __atomic_fetch_add(&mallocs, 1, __ATOMIC_RELAXED);
    void *p = __libc_memalign(a, n);
    if (!p) return 12;
    *out = p;
    return 0;
}

__attribute__((destructor)) static void report(void) {
    unsigned long n = mallocs;   // read before printing, because printing may allocate
    fprintf(stderr, "MALLOCS %lu\n", n);
}
