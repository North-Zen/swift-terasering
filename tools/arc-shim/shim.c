#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdatomic.h>
#include <stddef.h>
static atomic_ulong c[8];
#define W1(name, idx) void *name(void *o){ static void *(*r)(void *); if(!r) r = dlsym(RTLD_NEXT, #name); atomic_fetch_add(&c[idx],1); return r(o); }
#define W2(name, idx) void *name(void *o, unsigned n){ static void *(*r)(void *, unsigned); if(!r) r = dlsym(RTLD_NEXT, #name); atomic_fetch_add(&c[idx],1); return r(o,n); }
W1(swift_retain, 0)
W1(swift_release, 1)
W1(swift_bridgeObjectRetain, 2)
W1(swift_bridgeObjectRelease, 3)
void *swift_allocObject(void *m, size_t s, size_t a){ static void *(*r)(void*,size_t,size_t); if(!r) r=dlsym(RTLD_NEXT,"swift_allocObject"); atomic_fetch_add(&c[4],1); return r(m,s,a); }
void *swift_slowAlloc(size_t s, size_t a){ static void *(*r)(size_t,size_t); if(!r) r=dlsym(RTLD_NEXT,"swift_slowAlloc"); atomic_fetch_add(&c[5],1); return r(s,a); }
__attribute__((destructor)) static void dump(void){
  fprintf(stderr,"COUNTS retain=%lu release=%lu bridgeRetain=%lu bridgeRelease=%lu allocObject=%lu slowAlloc=%lu\n",
    c[0],c[1],c[2],c[3],c[4],c[5]);
}
