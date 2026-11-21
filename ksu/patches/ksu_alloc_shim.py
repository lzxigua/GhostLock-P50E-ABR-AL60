#!/usr/bin/env python3
"""Insert a 2-line allocation shim into ksu.c (unity build, before the KSU .c includes).

Reason: the shipped JAD-AL00 kernel was built with ARCH_DMA_MINALIGN=128
(KMALLOC_SHIFT_LOW=7), while the open-source asm/cache.h used for out-of-tree
builds says 64 (=6).  The inlined kmalloc()/kzalloc() from include/linux/slab.h
then indexes kmalloc_caches[type][6] -- a slot create_kmalloc_caches() never
fills because it loops from KMALLOC_SHIFT_LOW(=7) -- so the cache pointer is
NULL and kmem_cache_alloc_trace() faults at +0x18.

Routing the module's allocations through the out-of-line __kmalloc() uses the
kernel's own index math and is immune to that mismatch.  This is the *only*
source change needed (2 macros), it is tagged and idempotent.

usage: ksu_alloc_shim.py <path-to-ksu.c>
"""
import sys

ANCHOR = "// unity build"

SHIM = """/* --- JAD-AL00-KSU-ALLOC-SHIM -------------------------------------------
 * shipped kernel: ARCH_DMA_MINALIGN=128 -> KMALLOC_SHIFT_LOW=7
 * our headers  : ARCH_DMA_MINALIGN=64  -> KMALLOC_SHIFT_LOW=6
 * inline kmalloc() would read kmalloc_caches[type][6] == NULL.
 * Use the out-of-line kernel helpers instead (they use the kernel's own
 * index math).  __GFP_ZERO is handled by slab_want_init_on_alloc().
 * ---------------------------------------------------------------------- */
#define kzalloc(size, flags) __kmalloc((size), (flags) | __GFP_ZERO)
#define kmalloc(size, flags) __kmalloc((size), (flags))
#define kcalloc(n, size, flags) __kmalloc((n) * (size), (flags) | __GFP_ZERO)
#define kmalloc_array(n, size, flags) __kmalloc((n) * (size), (flags))
#define kvcalloc(n, size, flags) __kmalloc((n) * (size), (flags) | __GFP_ZERO)
/* --- end JAD-AL00-KSU-ALLOC-SHIM --------------------------------------- */

"""


def main(path):
    src = open(path, "r", encoding="utf-8", errors="replace").read()
    if "JAD-AL00-KSU-ALLOC-SHIM" in src:
        print("alloc-shim: already present, skip")
        return 0
    idx = src.find(ANCHOR)
    if idx < 0:
        print("alloc-shim: ANCHOR_NOT_FOUND")
        return 1
    out = src[:idx] + SHIM + src[idx:]
    open(path, "w", encoding="utf-8", newline="\n").write(out)
    print("alloc-shim: inserted before '%s'" % ANCHOR)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
