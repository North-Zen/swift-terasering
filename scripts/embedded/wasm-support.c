// The least a freestanding wasm32 program needs to run the Embedded Swift smoke program (scripts/check-embedded.sh):
// an allocator over a static heap, the memory functions the compiler calls, and `putchar` imported from the host
// (scripts/embedded/run-wasm.mjs). Test support only; it is not part of the library.
typedef unsigned long size_t;

__attribute__((import_module("env"), import_name("putchar"))) int putchar(int c);

static unsigned char heap[1 << 20];
static size_t top = 0;

// A bump allocator. Each block is filled with 0xAB, because memory from a real allocator is not zeroed: a header
// field that the library forgets to set then shows up as a wrong value instead of a lucky 0.
int posix_memalign(void **out, size_t align, size_t size) {
  size_t start = (top + align - 1) & ~(align - 1);
  if (start > sizeof heap || size > sizeof heap - start) return 12; // ENOMEM
  for (size_t i = 0; i < size; i++) heap[start + i] = 0xAB;
  top = start + size;
  *out = heap + start;
  return 0;
}
void free(void *p) { (void)p; }

void *memset(void *d, int c, size_t n) { unsigned char *p = d; while (n--) *p++ = (unsigned char)c; return d; }
void *memcpy(void *d, const void *s, size_t n) {
  unsigned char *a = d; const unsigned char *b = s; while (n--) *a++ = *b++; return d;
}
void *memmove(void *d, const void *s, size_t n) {
  unsigned char *a = d; const unsigned char *b = s;
  if (a < b) { while (n--) *a++ = *b++; } else { a += n; b += n; while (n--) *--a = *--b; }
  return d;
}
int memcmp(const void *x, const void *y, size_t n) {
  const unsigned char *a = x, *b = y;
  for (; n; n--, a++, b++) if (*a != *b) return *a - *b;
  return 0;
}
// The smoke program flushes before a trap; putchar writes through at once here, so there is nothing to flush.
int fflush(void *stream) { (void)stream; return 0; }
// 128-bit multiplication, which an unoptimized (-Onone) build calls for the overflow checked multiplications; the
// toolchain ships no compiler-rt builtins for wasm32. Built from 32-bit pieces so that it calls nothing itself.
typedef unsigned long long u64;
__int128 __multi3(__int128 a, __int128 b) {
  u64 al = (u64)a, ah = (u64)((unsigned __int128)a >> 64), bl = (u64)b, bh = (u64)((unsigned __int128)b >> 64);
  u64 a0 = al & 0xffffffffu, a1 = al >> 32, b0 = bl & 0xffffffffu, b1 = bl >> 32;
  u64 p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
  u64 mid = (p00 >> 32) + (p01 & 0xffffffffu) + (p10 & 0xffffffffu);
  u64 lo = (p00 & 0xffffffffu) | (mid << 32);
  u64 hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + al * bh + ah * bl;
  return (__int128)(((unsigned __int128)hi << 64) | lo);
}
// Used by the standard library for hashing seeds; a fixed value is enough here.
void arc4random_buf(void *buf, size_t n) { memset(buf, 7, n); }
void __stack_chk_fail(void) { __builtin_trap(); }
unsigned long __stack_chk_guard = 0x5a5a5a5a;
