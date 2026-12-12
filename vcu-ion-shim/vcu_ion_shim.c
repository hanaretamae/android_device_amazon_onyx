/*
 * SPDX-License-Identifier: Apache-2.0
 *
 * ION for the stock vpud on the 6.18 kernel (docs/PORTING_PLAN.md,
 * "ハードウェアのvideo codecの移植").
 *
 * The stock video codec daemon (vpud, 32-bit) and its libraries
 * (libvpud_vcodec.so, libvcodec_utility.so) use MediaTek's ION to map the
 * codec buffers the kernel lends them, to find their device addresses and
 * to allocate some working buffers. 6.18 has no ION; preloaded into vpud
 * only (vpud.rc, tools/make-onyx-conn-overlay.py), this library provides
 * the ION calls they make on top of the VCU driver
 * (tools/patches/ack-6.18/0066):
 *
 *  - ion_import() of a buffer the kernel lent (its "fd" in the decoder's
 *    instance or the encoder's message is a VCU cookie): VCU_GET_BUFFER
 *    gives a dma-buf fd and the device address. The handle maps through
 *    the dma-buf.
 *  - ion_alloc_camera(): VCU_MVA_ALLOCATION, mapped through /dev/vcu at
 *    0x90000000 + device address, as the daemon maps its own.
 *  - ion_custom_ioctl(): the "get physical address" query answers the
 *    device address; buffer configuration is the IOMMU's job here; cache
 *    syncs become DMA_BUF_IOCTL_SYNC (the VCU's buffers are coherent).
 *
 * Handles are small positive ints, share fds are dups. The structures are
 * those of the 32-bit stock libraries (ion_drv.h of the BSP).
 */

#define LOG_TAG "vcu-ion-shim"

#include <errno.h>
#include <fcntl.h>
#include <linux/dma-buf.h>
#include <linux/ioctl.h>
#include <log/log.h>
#include <pthread.h>
#include <stdint.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#define EXPORT __attribute__((visibility("default")))

/* ---- The VCU driver (tools/patches/ack-6.18/0066, mtk_vcu.c) ---- */

struct vcu_mem_obj {
    uint32_t iova;
    uint32_t len;
    uint64_t pa;
    uint64_t va;
};

struct vcu_buffer_obj {
    uint32_t cookie;
    int32_t fd;
    uint64_t iova;
    uint64_t size;
};

#define VCU_MVA_ALLOCATION _IOWR('v', 1, struct vcu_mem_obj)
#define VCU_MVA_FREE _IOWR('v', 2, struct vcu_mem_obj)
#define VCU_GET_BUFFER _IOWR('v', 64, struct vcu_buffer_obj)
/* Positive 16-bit values above the daemon's fds (the encoder's are s16). */
#define VCU_BUF_COOKIE 0x4000u
#define VCU_BUF_COOKIE_TEST 0xffffc000u
#define VCU_MAP_MM 0x90000000ull

/* ---- MediaTek ION (ion_drv.h), 32-bit layouts ---- */

#define ION_CMD_SYSTEM 0
#define ION_CMD_MULTIMEDIA 1
#define ION_SYS_CACHE_SYNC 0
#define ION_SYS_GET_PHYS 1

struct ion_sys_data {
    uint32_t sys_cmd;
    union {
        struct {
            int32_t handle;
            uint32_t va;
            uint32_t size;
            uint32_t sync_type;
        } cache_sync;
        struct {
            int32_t handle;
            uint32_t phy_addr;
            uint32_t len;
        } get_phys;
    };
};

/* ---- Handles ---- */

#define MAX_HANDLES 1024
#define MAX_SHARES 1024

enum kind { FREE_SLOT, DMABUF, MVA };

struct handle {
    enum kind kind;
    int fd;           /* DMABUF: our dma-buf fd */
    uint32_t iova;
    uint32_t size;
    uint64_t cookie;  /* MVA: the VCU's cookie, for VCU_MVA_FREE */
};

struct share {
    int fd;           /* -1 when free */
    int handle;
};

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static struct handle handles[MAX_HANDLES];
static struct share shares[MAX_SHARES];
static int vcu_fd = -1;

static int vcu(void) {
    if (vcu_fd < 0) {
        vcu_fd = open("/dev/vcu", O_RDWR | O_CLOEXEC);
        if (vcu_fd < 0) ALOGE("cannot open /dev/vcu: %s", strerror(errno));
    }
    return vcu_fd;
}

static struct handle* get_handle(int h) {
    if (h < 1 || h > MAX_HANDLES || handles[h - 1].kind == FREE_SLOT) return NULL;
    return &handles[h - 1];
}

static int new_handle(const struct handle* v) {
    for (int i = 0; i < MAX_HANDLES; i++) {
        if (handles[i].kind == FREE_SLOT) {
            handles[i] = *v;
            return i + 1;
        }
    }
    ALOGE("out of handles");
    return -1;
}

static struct share* find_share(int fd) {
    for (int i = 0; i < MAX_SHARES; i++)
        if (shares[i].fd == fd && fd >= 0) return &shares[i];
    return NULL;
}

__attribute__((constructor)) static void init(void) {
    for (int i = 0; i < MAX_SHARES; i++) shares[i].fd = -1;
}

/* ---- libion_mtk ---- */

EXPORT int mt_ion_open(const char* name) {
    (void)name;
    pthread_mutex_lock(&lock);
    int fd = vcu();
    int ret = fd < 0 ? -1 : fcntl(fd, F_DUPFD_CLOEXEC, 0);
    pthread_mutex_unlock(&lock);
    return ret;
}

EXPORT int ion_alloc_camera(int ion_fd, size_t len, size_t align, unsigned int flags,
                            int* handle_out) {
    (void)ion_fd;
    (void)flags;
    struct vcu_mem_obj mem = {.len = (uint32_t)len};
    struct handle v = {.kind = MVA, .fd = -1};
    int ret = -1;

    pthread_mutex_lock(&lock);
    if (vcu() < 0) goto out;
    if (ioctl(vcu_fd, VCU_MVA_ALLOCATION, &mem)) {
        ALOGE("alloc %zu: %s", len, strerror(errno));
        goto out;
    }
    if (align > 1 && (mem.iova & (align - 1)))
        ALOGW("alloc %zu: iova %#x not aligned to %zu", len, mem.iova, align);
    v.iova = mem.iova;
    v.size = (uint32_t)len;
    v.cookie = mem.va;
    ret = new_handle(&v);
    if (ret < 0) {
        ioctl(vcu_fd, VCU_MVA_FREE, &mem);
        goto out;
    }
    *handle_out = ret;
    ret = 0;
out:
    pthread_mutex_unlock(&lock);
    return ret;
}

EXPORT int ion_custom_ioctl(int ion_fd, unsigned int cmd, void* arg) {
    (void)ion_fd;
    struct ion_sys_data* sys = arg;
    struct handle* h;
    int ret = 0;

    if (cmd != ION_CMD_SYSTEM) return 0; /* ION_CMD_MULTIMEDIA: buffer configuration */

    pthread_mutex_lock(&lock);
    switch (sys->sys_cmd) {
        case ION_SYS_GET_PHYS:
            h = get_handle(sys->get_phys.handle);
            if (!h) {
                ret = -EINVAL;
                break;
            }
            sys->get_phys.phy_addr = h->iova;
            sys->get_phys.len = h->size;
            break;
        case ION_SYS_CACHE_SYNC:
            h = get_handle(sys->cache_sync.handle);
            if (h && h->kind == DMABUF) {
                struct dma_buf_sync s = {.flags = DMA_BUF_SYNC_START | DMA_BUF_SYNC_RW};
                ioctl(h->fd, DMA_BUF_IOCTL_SYNC, &s);
                s.flags = DMA_BUF_SYNC_END | DMA_BUF_SYNC_RW;
                ioctl(h->fd, DMA_BUF_IOCTL_SYNC, &s);
            }
            break;
        default:
            break;
    }
    pthread_mutex_unlock(&lock);
    return ret;
}

/* ---- libion ---- */

EXPORT int ion_import(int ion_fd, int share_fd, int* handle_out) {
    (void)ion_fd;
    struct handle v = {.kind = DMABUF};
    int ret = -1;

    pthread_mutex_lock(&lock);
    if (((uint32_t)share_fd & VCU_BUF_COOKIE_TEST) == VCU_BUF_COOKIE) {
        struct vcu_buffer_obj b = {.cookie = (uint32_t)share_fd};

        if (vcu() < 0 || ioctl(vcu_fd, VCU_GET_BUFFER, &b)) {
            ALOGE("import buffer %#x: %s", share_fd, strerror(errno));
            goto out;
        }
        v.fd = b.fd;
        v.iova = (uint32_t)b.iova;
        v.size = (uint32_t)b.size;
    } else {
        /* Not lent by the kernel: a dma-buf without a known device address. */
        v.fd = fcntl(share_fd, F_DUPFD_CLOEXEC, 0);
        if (v.fd < 0) goto out;
        v.size = (uint32_t)lseek(v.fd, 0, SEEK_END);
        ALOGW("import fd %d: no device address", share_fd);
    }
    ret = new_handle(&v);
    if (ret < 0) {
        close(v.fd);
        goto out;
    }
    *handle_out = ret;
    ret = 0;
out:
    pthread_mutex_unlock(&lock);
    return ret;
}

EXPORT int ion_share(int ion_fd, int handle, int* share_fd) {
    (void)ion_fd;
    struct handle* h;
    int ret = -1, fd;

    pthread_mutex_lock(&lock);
    h = get_handle(handle);
    if (!h) goto out;
    fd = fcntl(h->kind == DMABUF ? h->fd : vcu_fd, F_DUPFD_CLOEXEC, 0);
    if (fd < 0) goto out;
    for (int i = 0; i < MAX_SHARES; i++) {
        if (shares[i].fd < 0) {
            shares[i].fd = fd;
            shares[i].handle = handle;
            *share_fd = fd;
            ret = 0;
            goto out;
        }
    }
    ALOGE("out of share fds");
    close(fd);
out:
    pthread_mutex_unlock(&lock);
    return ret;
}

/*
 * The daemon maps the luma plane of a two-plane frame (MM21) for the size
 * of both planes, as if the chroma followed it in one buffer; V4L2 gives
 * each plane its own buffer. It uses the mapping to check the address,
 * the decoder writes through the device addresses: the part past the
 * buffer is reserved, inaccessible, so that a use of it faults.
 */
static void* map_dmabuf(void* addr, size_t length, int prot, int flags, int fd, off_t offset,
                        uint32_t size) {
    size_t page = (size_t)sysconf(_SC_PAGESIZE);
    size_t have;
    void *va, *res;

    if (offset < 0 || (uint64_t)offset >= size || length <= size - (uint64_t)offset)
        return mmap(addr, length, prot, flags, fd, offset);
    have = ((size - (size_t)offset) + page - 1) & ~(page - 1);
    res = mmap(addr, length, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (res == MAP_FAILED) return res;
    va = mmap(res, have, prot, flags | MAP_FIXED, fd, offset);
    if (va == MAP_FAILED) {
        munmap(res, length);
        return va;
    }
    ALOGI("map fd %d: %zu of %zu bytes (the rest is reserved)", fd, have, length);
    return va;
}

EXPORT void* ion_mmap(int ion_fd, void* addr, size_t length, int prot, int flags, int share_fd,
                      off_t offset) {
    (void)ion_fd;
    struct share* s;
    struct handle* h;
    void* va = MAP_FAILED;

    pthread_mutex_lock(&lock);
    s = find_share(share_fd);
    h = s ? get_handle(s->handle) : NULL;
    if (!h) {
        va = mmap(addr, length, prot, flags, share_fd, offset);
    } else if (h->kind == DMABUF) {
        va = map_dmabuf(addr, length, prot, flags, share_fd, offset, h->size);
    } else {
        va = mmap64(addr, length, prot, flags, share_fd, (off64_t)(VCU_MAP_MM + h->iova + offset));
    }
    if (va == MAP_FAILED) ALOGE("mmap fd %d len %zu: %s", share_fd, length, strerror(errno));
    pthread_mutex_unlock(&lock);
    return va;
}

EXPORT int ion_munmap(int ion_fd, void* addr, size_t length) {
    (void)ion_fd;
    return munmap(addr, length);
}

EXPORT int ion_share_close(int ion_fd, int share_fd) {
    (void)ion_fd;
    struct share* s;

    pthread_mutex_lock(&lock);
    s = find_share(share_fd);
    if (s) s->fd = -1;
    pthread_mutex_unlock(&lock);
    return close(share_fd);
}

EXPORT int ion_free(int ion_fd, int handle) {
    (void)ion_fd;
    struct handle* h;
    int ret = 0;

    pthread_mutex_lock(&lock);
    h = get_handle(handle);
    if (!h) {
        ret = -EINVAL;
    } else if (h->kind == DMABUF) {
        close(h->fd);
        h->kind = FREE_SLOT;
    } else {
        struct vcu_mem_obj mem = {.iova = h->iova, .len = h->size, .va = h->cookie};

        if (ioctl(vcu_fd, VCU_MVA_FREE, &mem)) ALOGE("free iova %#x: %s", h->iova, strerror(errno));
        h->kind = FREE_SLOT;
    }
    pthread_mutex_unlock(&lock);
    return ret;
}
