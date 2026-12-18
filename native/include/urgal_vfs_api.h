#ifndef URGAL_VFS_API_H
#define URGAL_VFS_API_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Urgal Universal VFS C ABI (Layer 1 — Cross-Engine Patch & SAF Boundary)
 *
 * All dlopen engine cores (e.g., liburgal_siglus_core) consume game resources,
 * overlay patches, and save paths exclusively through this callback table so
 * Android SAF (content://), archive-entry overlays, and multi-engine patch
 * stacks share one host implementation.
 */
#define URGAL_VFS_ABI_VERSION_1 1u

typedef enum UrgalVfsKind {
    URGAL_VFS_KIND_NONE = 0,
    URGAL_VFS_KIND_FILE = 1,
    URGAL_VFS_KIND_DIR  = 2,
} UrgalVfsKind;

typedef enum UrgalVfsSeekOrigin {
    URGAL_VFS_SEEK_SET = 0,
    URGAL_VFS_SEEK_CUR = 1,
    URGAL_VFS_SEEK_END = 2,
} UrgalVfsSeekOrigin;

typedef struct UrgalVfsStat {
    uint32_t kind;          /* UrgalVfsKind */
    uint32_t flags;         /* bit0: readonly, bit1: from_overlay_patch */
    uint64_t size_bytes;
    int64_t  mtime_unix_ms; /* 0 if unavailable (e.g. Android SAF) */
} UrgalVfsStat;

typedef struct UrgalVfsFileHandle {
    void* opaque;
} UrgalVfsFileHandle;

/* Invoked once per child entry during read_dir; return 0 to continue, non-zero to stop. */
typedef int32_t (*UrgalVfsDirEntryCb)(
    void* user_data,
    const char* name_utf8,
    uint32_t name_len,
    uint32_t kind /* UrgalVfsKind */
);

/* Host-side buffer allocator callback for zero-copy read_all across allocator boundaries. */
typedef int32_t (*UrgalVfsAllocCb)(
    void* user_data,
    size_t len,
    uint8_t** out_ptr
);

typedef struct UrgalVfsV1 {
    uint32_t abi_version;
    uint32_t struct_size;
    void*    ctx;

    /* Metadata query: returns 0 on success, negative errno on error. */
    int32_t (*stat)(void* ctx, const char* path_utf8, UrgalVfsStat* out_stat);

    /* Directory enumeration: invokes cb for each direct child entry. */
    int32_t (*read_dir)(void* ctx, const char* path_utf8, UrgalVfsDirEntryCb cb, void* cb_user_data);

    /* Streaming random-access read handle (backs Read + Seek). */
    int32_t (*open_read)(void* ctx, const char* path_utf8, UrgalVfsFileHandle* out_handle);
    int64_t (*file_read)(void* ctx, UrgalVfsFileHandle handle, uint8_t* dst, size_t len);
    int64_t (*file_seek)(void* ctx, UrgalVfsFileHandle handle, int64_t offset, uint32_t origin);
    void    (*file_close)(void* ctx, UrgalVfsFileHandle handle);

    /* Optional fast-path whole-file read (may be NULL; caller falls back to open_read + file_read). */
    int32_t (*read_all)(void* ctx, const char* path_utf8, UrgalVfsAllocCb alloc_cb, void* cb_user_data);

    /* Optional archive-entry overlay lookup (may be NULL if host does not provide entry overlays). */
    int32_t (*read_archive_entry)(
        void* ctx,
        const char* archive_id_utf8,
        const char* inner_path_utf8,
        UrgalVfsAllocCb alloc_cb,
        void* cb_user_data
    );

    /* Writable overlay / save-dir operations. */
    int32_t (*write_all)(void* ctx, const char* path_utf8, const uint8_t* data, size_t len);
    int32_t (*create_dir_all)(void* ctx, const char* path_utf8);
    int32_t (*remove_file)(void* ctx, const char* path_utf8);
    int32_t (*remove_dir_all)(void* ctx, const char* path_utf8);

    /* Optional lexical/platform canonicalization (may be NULL). */
    int32_t (*canonicalize)(void* ctx, const char* path_utf8, char* out_buf, size_t out_cap, size_t* out_len);
} UrgalVfsV1;

#ifdef __cplusplus
}
#endif

#endif /* URGAL_VFS_API_H */
