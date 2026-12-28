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

#define URGAL_VFS_FLAG_READONLY           (1u << 0)
#define URGAL_VFS_FLAG_FROM_OVERLAY_PATCH (1u << 1)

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
    uint32_t flags;         /* bitmask of URGAL_VFS_FLAG_* */
    uint64_t size_bytes;
    int64_t  mtime_unix_ms; /* 0 if unavailable (e.g. Android SAF) */
} UrgalVfsStat;

typedef struct UrgalVfsFileHandle {
    void* opaque;
} UrgalVfsFileHandle;

/*
 * Invoked once per direct child entry during read_dir.
 * Return 0 to continue enumeration; return a non-zero value to stop early
 * (read_dir returns 0 on normal completion or early stop unless an I/O error occurred).
 */
typedef int32_t (*UrgalVfsDirEntryCb)(
    void* user_data,
    const char* name_utf8,
    uint32_t name_len,
    uint32_t kind /* UrgalVfsKind */
);

/*
 * Host-side buffer allocator callback for zero-copy read_all / read_archive_entry.
 * On success returns 0 and sets *out_ptr to a writable buffer of at least `len` bytes
 * (for len == 0, *out_ptr may be NULL and the caller must not dereference it).
 * Returning a non-zero error code aborts the read and is propagated by read_all.
 */
typedef int32_t (*UrgalVfsAllocCb)(
    void* user_data,
    size_t len,
    uint8_t** out_ptr
);

typedef struct UrgalVfsV1 {
    uint32_t abi_version;
    uint32_t struct_size;
    void*    ctx;

    /*
     * Paths are logical and relative. The Urgal host reserves the first
     * component "@save" for the configured save directory. Such reads and
     * writes do not fall back to game files or patch overlays. Legacy
     * unscoped write paths still use the configured save directory.
     *
     * Metadata query: returns 0 on success, negative errno on error.
     */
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

    /*
     * Writable overlay / save-dir operations. The physical Urgal host stages
     * write_all beside the destination and replaces in one operation. Staging
     * failure leaves the previous destination bytes unchanged.
     */
    int32_t (*write_all)(void* ctx, const char* path_utf8, const uint8_t* data, size_t len);
    int32_t (*create_dir_all)(void* ctx, const char* path_utf8);
    int32_t (*remove_file)(void* ctx, const char* path_utf8);
    int32_t (*remove_dir_all)(void* ctx, const char* path_utf8);

    /* Optional lexical/platform canonicalization (may be NULL). */
    int32_t (*canonicalize)(void* ctx, const char* path_utf8, char* out_buf, size_t out_cap, size_t* out_len);
} UrgalVfsV1;

/*
 * Optional owner-issued native read descriptor. The V1 base layout above
 * never changes; old callers read its prefix and ignore extended size.
 * A successful open transfers an independent read-only regular OS file
 * handle to the caller (POSIX close or Windows CloseHandle). It is not a
 * session VFS token and does not retain the host/provider context. The
 * descriptor may be read on another thread after the original VFS session
 * is gone. On failure no handle ownership transfers.
 */
#define URGAL_VFS_OWNED_READ_VERSION_1 1u
#define URGAL_VFS_NATIVE_HANDLE_NONE 0u
#define URGAL_VFS_NATIVE_HANDLE_POSIX_FD 1u
#define URGAL_VFS_NATIVE_HANDLE_WIN32 2u
/* Stable result for providers without a native detached descriptor. */
#define URGAL_VFS_OWNED_READ_UNSUPPORTED (-95)

typedef struct UrgalVfsOwnedReadV1 {
    uint32_t struct_size;
    uint32_t handle_kind;
    uint64_t size_bytes;
    uintptr_t native_handle;
} UrgalVfsOwnedReadV1;

typedef struct UrgalVfsOwnedReadApiV1 {
    UrgalVfsV1 base;
    uint32_t owned_read_version;
    uint32_t owned_read_reserved;
    /* Owner-thread open. Only paths within the authorized resource/overlay
       tree are eligible. The @save namespace remains owner VFS only. */
    int32_t (*open_owned_read)(void* ctx, const char* path_utf8, UrgalVfsOwnedReadV1* out_file);
} UrgalVfsOwnedReadApiV1;

/*
 * Optional session writer lease for cores that require an exclusive local
 * save store. The complete V1 and owned-read prefixes remain unchanged.
 * The owner acquires before restoring or writing saves, releases the exact
 * nonzero token after its runtime drops, and never holds it across sessions.
 * No game/resource path is supplied; only the pre-authorized @save root is
 * eligible. Older hosts and providers may return unsupported. A busy owner
 * cannot be displaced. Other applications not participating in this lease
 * are not covered.
 */
#define URGAL_VFS_SAVE_WRITER_VERSION_1 1u
#define URGAL_VFS_SAVE_WRITER_BUSY (-16)
#define URGAL_VFS_SAVE_WRITER_UNSUPPORTED (-95)
typedef struct UrgalVfsSaveWriterApiV1 {
    UrgalVfsOwnedReadApiV1 owned_read;
    uint32_t save_writer_version;
    uint32_t save_writer_reserved;
    int32_t (*acquire_save_writer)(void* ctx, uint64_t* out_token);
    int32_t (*release_save_writer)(void* ctx, uint64_t token);
} UrgalVfsSaveWriterApiV1;

static inline int32_t urgal_vfs_validate_v1(const UrgalVfsV1* api) {
    if (!api) return 0;
    if (api->abi_version != URGAL_VFS_ABI_VERSION_1) return 0;
    if (api->struct_size < sizeof(UrgalVfsV1)) return 0;
    if (!api->stat || !api->read_dir || !api->open_read ||
        !api->file_read || !api->file_seek || !api->file_close) {
        return 0;
    }
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* URGAL_VFS_API_H */
