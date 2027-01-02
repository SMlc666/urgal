#ifndef URGAL_CORE_API_H
#define URGAL_CORE_API_H

#include <stddef.h>
#include <stdint.h>

#include "urgal_vfs_api.h"

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Urgal Dynamic Core C ABI (Layer 2 — On-Demand dlopen Engine Cores)
 *
 * Each engine core shared library (e.g. liburgal_siglus_core.so) exports a
 * single C symbol `urgal_core_get_api` and is loaded selectively on demand
 * with RTLD_NOW | RTLD_LOCAL (or LoadLibraryExW on Windows).
 *
 * All structs are strictly C11 / Rust #[repr(C)] compatible with explicit
 * `struct_size` fields for forward-compatible ABI validation.
 */
#define URGAL_CORE_ABI_VERSION_1 1u
#define URGAL_CORE_EXPORT_SYMBOL "urgal_core_get_api"

#if defined(_WIN32) || defined(__CYGWIN__)
#  define URGAL_CORE_API __declspec(dllexport)
#elif defined(__GNUC__) || defined(__clang__)
#  define URGAL_CORE_API __attribute__((visibility("default")))
#else
#  define URGAL_CORE_API
#endif

typedef enum UrgalCoreStatus {
    URGAL_CORE_OK               =  0,
    URGAL_CORE_ERR_INVALID_ARG  = -1,
    URGAL_CORE_ERR_UNSUPPORTED  = -2,
    URGAL_CORE_ERR_NOT_FOUND    = -3,
    URGAL_CORE_ERR_IO           = -4,
    URGAL_CORE_ERR_OUT_OF_MEM   = -5,
    URGAL_CORE_ERR_ABI_MISMATCH = -6,
    URGAL_CORE_ERR_INTERNAL     = -7
} UrgalCoreStatus;

typedef enum UrgalEngineKind {
    URGAL_ENGINE_UNKNOWN   = 0,
    URGAL_ENGINE_SIGLUS    = 1,
    URGAL_ENGINE_ENTIS_GLS = 2,
    URGAL_ENGINE_KOGADO_HY = 3,
    URGAL_ENGINE_ETHORNELL = 4,
    URGAL_ENGINE_MOCK      = 1000
} UrgalEngineKind;

typedef enum UrgalNls {
    URGAL_NLS_SHIFT_JIS    = 0, /* CP932 / Japanese */
    URGAL_NLS_GBK          = 1, /* CP936 / Simplified Chinese */
    URGAL_NLS_BIG5         = 2, /* CP950 / Traditional Chinese */
    URGAL_NLS_EUC_KR       = 3, /* CP949 / Korean */
    URGAL_NLS_UTF8         = 4,
    URGAL_NLS_WINDOWS_1252 = 5
} UrgalNls;

typedef enum UrgalRenderMode {
    URGAL_RENDER_MODE_CPU_FRAMEBUFFER = 0,
    URGAL_RENDER_MODE_RENDER_IR       = 1,
    URGAL_RENDER_MODE_HYBRID          = 2
} UrgalRenderMode;

#define URGAL_RENDER_MODE_BIT(mode) (1u << (uint32_t)(mode))
#define URGAL_RENDER_MODE_KNOWN_MASK                           \
    (URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER) | \
     URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_RENDER_IR) |       \
     URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_HYBRID))

typedef enum UrgalPixelFormat {
    URGAL_PIXEL_FORMAT_RGBA8888 = 0,
    URGAL_PIXEL_FORMAT_BGRA8888 = 1,
    URGAL_PIXEL_FORMAT_RGB888   = 2,
    URGAL_PIXEL_FORMAT_R8       = 3
} UrgalPixelFormat;

typedef enum UrgalLogLevel {
    URGAL_LOG_TRACE = 0,
    URGAL_LOG_DEBUG = 1,
    URGAL_LOG_INFO  = 2,
    URGAL_LOG_WARN  = 3,
    URGAL_LOG_ERROR = 4
} UrgalLogLevel;

typedef enum UrgalPointerEventKind {
    URGAL_POINTER_MOVE  = 0,
    URGAL_POINTER_DOWN  = 1,
    URGAL_POINTER_UP    = 2,
    URGAL_POINTER_WHEEL = 3
} UrgalPointerEventKind;

typedef enum UrgalMouseButton {
    URGAL_MOUSE_BUTTON_NONE   = 0,
    URGAL_MOUSE_BUTTON_LEFT   = 1,
    URGAL_MOUSE_BUTTON_RIGHT  = 2,
    URGAL_MOUSE_BUTTON_MIDDLE = 3
} UrgalMouseButton;

typedef enum UrgalKeyEventKind {
    URGAL_KEY_UP     = 0,
    URGAL_KEY_DOWN   = 1,
    URGAL_KEY_REPEAT = 2
} UrgalKeyEventKind;

#define URGAL_INPUT_MOD_SHIFT (1u << 0)
#define URGAL_INPUT_MOD_CTRL  (1u << 1)
#define URGAL_INPUT_MOD_ALT   (1u << 2)
#define URGAL_INPUT_MOD_META  (1u << 3)

#define URGAL_STEP_FLAG_FRAME_DIRTY    (1u << 0)
#define URGAL_STEP_FLAG_IR_DIRTY       (1u << 1)
#define URGAL_STEP_FLAG_AUDIO_ACTIVE   (1u << 2)
#define URGAL_STEP_FLAG_QUIT_REQUESTED (1u << 3)
/* The CPU framebuffer omitted at least one visible E-mote draw; it is not full visual evidence. */
#define URGAL_STEP_FLAG_CPU_FRAME_OMITS_EMOTE (1u << 4)
/* Negotiated host message pauses the native clock; no response is implied. */
#define URGAL_STEP_FLAG_HOST_INTERACTION_PENDING (1u << 6)

typedef struct UrgalCoreInstance UrgalCoreInstance;

typedef struct UrgalHostCallbacksV1 {
    uint32_t struct_size;
    uint32_t reserved;
    void*    user_data;

    /* Optional structured log sink. */
    void (*log)(void* user_data, uint32_t level, const char* msg_utf8, size_t msg_len);

    /* Optional window title update notification. */
    void (*set_window_title)(void* user_data, const char* title_utf8, size_t title_len);

    /* Optional quit notification from inside the core. */
    void (*request_quit)(void* user_data, int32_t exit_code);

    /* Optional monotonic clock in microseconds. */
    uint64_t (*monotonic_time_us)(void* user_data);
} UrgalHostCallbacksV1;

typedef struct UrgalCreateDescV1 {
    uint32_t struct_size;
    uint32_t engine_kind;       /* UrgalEngineKind */
    uint32_t nls;               /* UrgalNls */
    uint32_t render_mode;       /* UrgalRenderMode */
    uint32_t viewport_width;
    uint32_t viewport_height;
    uint32_t audio_sample_rate; /* e.g. 44100 or 48000; 0 = core default */
    uint32_t audio_channels;    /* e.g. 2 (stereo); 0 = core default */
    const char* game_root_utf8; /* Optional logical VFS root or physical path */
    const char* save_root_utf8; /* Optional writable save root */
    const UrgalVfsV1* vfs;      /* Universal Layer-1 VFS callback table */
    const UrgalHostCallbacksV1* host_callbacks; /* Optional host callbacks */
} UrgalCreateDescV1;

typedef struct UrgalStepResultV1 {
    uint32_t struct_size;
    uint32_t flags;             /* Bitmask of URGAL_STEP_FLAG_* */
    uint64_t frame_index;
    uint32_t next_poll_hint_ms; /* Suggested delay before next step (0 = immediate) */
    int32_t  exit_code;
} UrgalStepResultV1;

typedef struct UrgalFramebufferViewV1 {
    uint32_t struct_size;
    uint32_t width;
    uint32_t height;
    uint32_t stride_bytes;
    uint32_t pixel_format;      /* UrgalPixelFormat */
    uint32_t reserved;
    uint64_t generation;
    const uint8_t* pixels;
    size_t   byte_len;
} UrgalFramebufferViewV1;

typedef struct UrgalTextureViewV1 {
    uint32_t struct_size;
    uint32_t texture_id;
    uint32_t width;
    uint32_t height;
    uint32_t stride_bytes;
    uint32_t pixel_format;      /* UrgalPixelFormat */
    uint64_t generation;
    const uint8_t* pixels;
    size_t   byte_len;
} UrgalTextureViewV1;

typedef struct UrgalRenderIrViewV1 {
    uint32_t struct_size;
    uint32_t ir_version;
    uint32_t command_count;
    uint32_t texture_count;
    uint64_t generation;
    const uint8_t* command_bytes;
    size_t   command_byte_len;
    const UrgalTextureViewV1* textures;
} UrgalRenderIrViewV1;

/* Optional acquire_render_ir output extension. The caller places the full
 * output capacity in base.struct_size, zero-initializes the tail and passes
 * &base. Old cores may return the prefix size or leave the input capacity and
 * zero tail untouched. A supporting core returns the exact larger size with
 * provenance_version set to 1, even for a clear-only frame. Any partially
 * populated extension is invalid. All rows borrow the same IR lease and are ordered
 * like base.textures. Tokens identify one immutable pixel allocation within
 * this core instance, not a resource ID, raw address, or an image digest. */
#define URGAL_RENDER_IR_PROVENANCE_VERSION_1 1u
typedef struct UrgalTextureProvenanceV1 {
    uint32_t texture_id;
    uint32_t reserved;
    uint64_t immutable_token;
    uint64_t content_fnv1a;
} UrgalTextureProvenanceV1;

typedef struct UrgalRenderIrWithProvenanceV1 {
    UrgalRenderIrViewV1 base;
    uint32_t provenance_version;
    uint32_t provenance_count;
    uint64_t provenance_generation;
    const UrgalTextureProvenanceV1* provenance;
} UrgalRenderIrWithProvenanceV1;

typedef struct UrgalCoreApiV1 {
    uint32_t abi_version;            /* Must equal URGAL_CORE_ABI_VERSION_1 */
    uint32_t struct_size;            /* Must be >= sizeof(UrgalCoreApiV1) */
    uint32_t engine_kind;            /* UrgalEngineKind */
    uint32_t supported_render_modes; /* Bitmask of URGAL_RENDER_MODE_BIT(...) */
    const char* core_name_utf8;
    const char* core_version_utf8;

    /*
     * Lifecycle (required). Except audio_pull_f32, instance calls are made on
     * the creating thread only. Host callbacks run synchronously during core
     * operations and must not reenter the core. Stop/join audio callers and
     * release every successful view before destroy.
     */
    int32_t (*create)(const UrgalCreateDescV1* desc, UrgalCoreInstance** out_instance);
    void    (*destroy)(UrgalCoreInstance* instance);
    int32_t (*step)(UrgalCoreInstance* instance, uint64_t dt_us, UrgalStepResultV1* out_result);

    /*
     * CPU framebuffer output (required when CPU_FRAMEBUFFER or HYBRID is
     * supported). Only one framebuffer lease per instance may be outstanding.
     * On success, pixels remain immutable until release of that exact view
     * (including its original pointer and generation); release once. A failed
     * acquire creates no lease. Copy bytes before releasing the view.
     */
    int32_t (*acquire_framebuffer)(UrgalCoreInstance* instance, UrgalFramebufferViewV1* out_view);
    void    (*release_framebuffer)(UrgalCoreInstance* instance, const UrgalFramebufferViewV1* view);

    /*
     * Render IR output (required for RENDER_IR or HYBRID). Only one IR lease
     * per instance may be outstanding. As for framebuffer, release the exact
     * successful view once. Command/texture metadata and pixels remain
     * immutable until release. Call acquire_texture only while holding that IR
     * lease; its borrowed pixels have the same lifetime.
     */
    int32_t (*acquire_render_ir)(UrgalCoreInstance* instance, UrgalRenderIrViewV1* out_view);
    void    (*release_render_ir)(UrgalCoreInstance* instance, const UrgalRenderIrViewV1* view);
    int32_t (*acquire_texture)(UrgalCoreInstance* instance, uint32_t texture_id, UrgalTextureViewV1* out_view);

    /*
     * Pull interleaved IEEE-754 float32 PCM audio frames [-1.0, 1.0].
     * Returns number of frames written (>= 0), or negative UrgalCoreStatus on error.
     * May be NULL if the core does not produce audio. This is the only instance
     * entry point permitted off the creating thread. It must not race destroy.
     */
    int32_t (*audio_pull_f32)(
        UrgalCoreInstance* instance,
        float* out_interleaved_pcm,
        uint32_t frame_count,
        uint32_t channels
    );

    /* Input & viewport callbacks (may be NULL if unsupported by a headless core). */
    int32_t (*on_pointer)(
        UrgalCoreInstance* instance,
        uint32_t kind,          /* UrgalPointerEventKind */
        float x,
        float y,
        uint32_t button,        /* UrgalMouseButton */
        float wheel_delta_x,
        float wheel_delta_y,
        uint32_t modifiers      /* Bitmask of URGAL_INPUT_MOD_* */
    );
    int32_t (*on_key)(
        UrgalCoreInstance* instance,
        uint32_t kind,          /* UrgalKeyEventKind */
        uint32_t keycode,
        uint32_t scancode,
        uint32_t unicode_cp,
        uint32_t modifiers      /* Bitmask of URGAL_INPUT_MOD_* */
    );
    int32_t (*on_resize)(UrgalCoreInstance* instance, uint32_t width, uint32_t height);

    /*
     * Optional borrowed diagnostic string (UTF-8, NUL-terminated). Copy it
     * immediately, before another call on this thread or instance destruction.
     */
    const char* (*last_error)(UrgalCoreInstance* instance);
} UrgalCoreApiV1;

/* Independent optional capability from the SAME loaded core module. Do not
 * reinterpret any V1/observation tail. The host explicitly enables this once
 * before the first step. Without negotiation, a pending native prompt must
 * remain an explicit unsupported condition rather than a fabricated answer.
 *
 * The host must present the prompt and stop ordinary game input/ticks while
 * pending. A repeated poll has the same request/generation; a response is
 * accepted once, on the creating thread, with the exact identity. It is not
 * a game action or permission to perform an external operation.
 */
#define URGAL_HOST_INTERACTION_EXPORT_SYMBOL "urgal_core_get_host_interaction_api"
#define URGAL_HOST_INTERACTION_VERSION_1 1u
#define URGAL_HOST_INTERACTION_NONE 0u
#define URGAL_HOST_INTERACTION_ACK 1u
#define URGAL_HOST_INTERACTION_YES_NO 2u
#define URGAL_HOST_INTERACTION_OK_CANCEL 3u
#define URGAL_HOST_INTERACTION_TEXT_MAX (64u * 1024u)

typedef struct UrgalHostInteractionViewV1 {
    uint32_t struct_size;
    uint32_t kind;
    uint32_t default_first;       /* 0 or 1; focus only, never an automatic answer */
    uint32_t reserved;
    uint64_t request_id;
    uint64_t generation;
    /* UTF-8 borrowed until the next core call; copy immediately. */
    const char* text_utf8;
    size_t text_len;
    const char* caption_utf8;
    size_t caption_len;
} UrgalHostInteractionViewV1;

typedef struct UrgalHostInteractionApiV1 {
    uint32_t abi_version;
    uint32_t struct_size;
    int32_t (*enable)(UrgalCoreInstance* instance);
    int32_t (*peek)(UrgalCoreInstance* instance, UrgalHostInteractionViewV1* out_view);
    /* action=1 first/affirmative, 0 second/negative; ACK permits only 1. */
    int32_t (*respond)(UrgalCoreInstance* instance, uint64_t request_id,
                       uint64_t generation, int32_t action);
} UrgalHostInteractionApiV1;
typedef const UrgalHostInteractionApiV1* (*UrgalHostInteractionGetApiFn)(uint32_t version);


/* Optional synchronous script-visible GPU bitmap operation, distinct from
 * ordinary frame presentation and modal interaction. The callback is invoked
 * on the creating thread inside an actual native opcode. It must not re-enter
 * the core. Borrowed plan/source views and output buffer are valid only for
 * this call. A successful callback returns the full exact normalized RGBX
 * bitmap and commits any private GPU history; failure is terminal/refused.
 */
#define URGAL_HOST_BITMAP_WORK_EXPORT_SYMBOL "urgal_core_get_host_bitmap_work_api"
#define URGAL_HOST_BITMAP_WORK_VERSION_1 1u
#define URGAL_HOST_BITMAP_WORK_RETAINED 1u
#define URGAL_HOST_BITMAP_WORK_DRAW 2u
typedef struct UrgalHostBitmapWorkRequestV1 {
    uint32_t struct_size;
    uint32_t kind;
    uint64_t request_id;
    uint64_t frame_index;
    uint32_t width;
    uint32_t height;
    const UrgalRenderIrViewV1* draw_plan; /* null only for retained */
    uint8_t* output_rgba8;
    size_t output_len;
} UrgalHostBitmapWorkRequestV1;
typedef struct UrgalHostBitmapWorkCallbacksV1 {
    uint32_t struct_size;
    uint32_t reserved;
    void* user_data;
    int32_t (*execute)(void* user_data, const UrgalHostBitmapWorkRequestV1* request);
} UrgalHostBitmapWorkCallbacksV1;
typedef struct UrgalHostBitmapWorkApiV1 {
    uint32_t abi_version;
    uint32_t struct_size;
    int32_t (*enable)(UrgalCoreInstance* instance, const UrgalHostBitmapWorkCallbacksV1* callbacks);
} UrgalHostBitmapWorkApiV1;
typedef const UrgalHostBitmapWorkApiV1* (*UrgalHostBitmapWorkGetApiFn)(uint32_t version);

/* Optional input observation, independent of rendering and frame leases.
 * State 0 means no admitted action scope, not terminal. The consumed fields
 * describe only the last successful step, not a queue or persistent history.
 * Wait sequences are instance-local and never identify a game scene. */
#define URGAL_CORE_INPUT_OBSERVATION_VERSION_1 1u
#define URGAL_INPUT_SCOPE_UNOBSERVED      0u
#define URGAL_INPUT_SCOPE_HARD_DECIDE     1u
#define URGAL_INPUT_SCOPE_MESSAGE_KEY      2u /* fully revealed MESSAGE_KEY_WAIT */
#define URGAL_INPUT_OFFER_ENTER           (1u << 0)
#define URGAL_INPUT_OFFER_PRIMARY_POINTER (1u << 1)

/* Optional V1 tail: positive native runtime activity, not an input offer.
 * UNKNOWN/legacy/mixed values are never success or a terminal game state. */
#define URGAL_INPUT_ACTIVITY_UNKNOWN 0u
#define URGAL_INPUT_ACTIVITY_HALTED 1u
#define URGAL_INPUT_ACTIVITY_HOST_RETURN_MENU 2u
#define URGAL_INPUT_ACTIVITY_HOST_RESTART_SCENE 3u
#define URGAL_INPUT_ACTIVITY_HOST_END_GAME 4u
#define URGAL_INPUT_ACTIVITY_HOST_PENDING_OTHER 5u
#define URGAL_INPUT_ACTIVITY_MODAL 6u
#define URGAL_INPUT_ACTIVITY_MESSAGE_REVEAL 7u
#define URGAL_INPUT_ACTIVITY_MESSAGE_KEY 8u
#define URGAL_INPUT_ACTIVITY_KEY_WAIT 9u
#define URGAL_INPUT_ACTIVITY_MWND_ANIMATION 10u
#define URGAL_INPUT_ACTIVITY_TIME_WAIT 11u
#define URGAL_INPUT_ACTIVITY_FRAME_WAIT 12u
#define URGAL_INPUT_ACTIVITY_AUDIO_WAIT 13u
#define URGAL_INPUT_ACTIVITY_EVENT_WAIT 14u
#define URGAL_INPUT_ACTIVITY_MOVIE_WAIT 15u
#define URGAL_INPUT_ACTIVITY_QUAKE_WAIT 16u
#define URGAL_INPUT_ACTIVITY_WIPE_WAIT 17u
#define URGAL_INPUT_ACTIVITY_OTHER_CONTINUOUS 18u
#define URGAL_INPUT_ACTIVITY_OTHER_POLL 19u
#define URGAL_INPUT_ACTIVITY_GROUP_WAIT 20u
#define URGAL_INPUT_ACTIVITY_PENDING_RETURN 21u
#define URGAL_INPUT_ACTIVITY_MIXED 22u
#define URGAL_INPUT_ACTIVITY_HOST_RETURN_TRANSITION 23u
#define URGAL_INPUT_ACTIVITY_MAX URGAL_INPUT_ACTIVITY_HOST_RETURN_TRANSITION

typedef struct UrgalInputObservationV1 {
    uint32_t struct_size;
    uint32_t scope;
    uint32_t offers;
    uint32_t consumed;
    uint64_t frame_index;
    uint64_t wait_sequence;
    uint64_t consumed_wait_sequence;
    uint32_t runtime_activity;
    uint32_t runtime_reserved;
    uint64_t proc_generation; /* instance-local native process generation */
} UrgalInputObservationV1;
#define URGAL_INPUT_OBSERVATION_V1_PREFIX_SIZE offsetof(UrgalInputObservationV1, runtime_activity)

/* Existing V1 tables remain the same size. Check base.struct_size before
 * treating a table as having this optional first tail, then check the
 * callback. Query on the creating thread, after a successful step. */
typedef struct UrgalCoreInputObservationApiV1 {
    UrgalCoreApiV1 base;
    uint32_t observation_version; /* URGAL_CORE_INPUT_OBSERVATION_VERSION_1 */
    uint32_t observation_reserved;
    int32_t (*observe_input)(UrgalCoreInstance* instance, UrgalInputObservationV1* out_observation);
} UrgalCoreInputObservationApiV1;

/* Optional second tail. No text or complete menu catalog is exported.
 * Scope 0 is unknown, 1 is admitted pointer offers, 2 is the actual held
 * pointer proof. delivered is native pending result delivery; consumed is
 * the synchronous normal VM integer return from that very producer. Neither
 * is a settled successor or a frame/audio equivalence claim.
 * The two receipt sequences describe this successful step only.
 */
#define URGAL_CORE_SELBTN_OBSERVATION_VERSION_1 1u
#define URGAL_SELBTN_SCOPE_UNOBSERVED 0u
#define URGAL_SELBTN_SCOPE_OFFERS 1u
#define URGAL_SELBTN_SCOPE_HELD 2u
#define URGAL_SELBTN_MAX_CHOICES 128u

typedef struct UrgalSelbtnChoiceV1 {
    uint32_t slot;
    int32_t left, top, right, bottom; /* half-open game viewport rectangle */
} UrgalSelbtnChoiceV1;

typedef struct UrgalSelbtnObservationV1 {
    uint32_t struct_size;
    uint32_t scope;
    uint32_t choice_count;
    uint32_t held_slot;
    uint64_t frame_index;
    uint64_t wait_sequence;
    uint64_t delivered_sequence;
    uint64_t consumed_sequence;
    uint32_t delivered_slot;
    uint32_t consumed_slot;
    UrgalSelbtnChoiceV1 choices[URGAL_SELBTN_MAX_CHOICES];
} UrgalSelbtnObservationV1;

typedef struct UrgalCoreSelbtnObservationApiV1 {
    UrgalCoreInputObservationApiV1 input;
    uint32_t selbtn_version;
    uint32_t selbtn_reserved;
    int32_t (*observe_selbtn)(UrgalCoreInstance*, UrgalSelbtnObservationV1*);
} UrgalCoreSelbtnObservationApiV1;

/*
 * Single exported entrypoint required on every Urgal dynamic core library:
 *   URGAL_CORE_API const UrgalCoreApiV1* urgal_core_get_api(uint32_t requested_abi_version);
 *
 * Returning NULL signals that the requested ABI version is not supported.
 * This query must not create an instance, start runtime threads, or install
 * callbacks. The returned table, strings and callbacks borrow module storage.
 * Instance destruction does not authorize unloading: V1 has no module
 * shutdown or retirement handshake.
 */
/* Optional, independently versioned Siglus blocking stage GROUP tail.
 * Coordinates are native target candidates; hovered_number is authoritative
 * only if hovered_valid is 1. HALTED is factual VM state, not parity.
 * UNADMITTED_WAIT is a live blocking GROUP identity without action proof. */
#define URGAL_CORE_GROUP_OBSERVATION_VERSION_1 1u
#define URGAL_GROUP_SCOPE_UNOBSERVED 0u
#define URGAL_GROUP_SCOPE_OFFERS 1u
#define URGAL_GROUP_SCOPE_HELD 2u
#define URGAL_GROUP_SCOPE_HALTED 3u
#define URGAL_GROUP_SCOPE_UNADMITTED_WAIT 4u
#define URGAL_GROUP_MAX_CHOICES 128u

typedef struct UrgalGroupChoiceV1 {
    int32_t number;
    int32_t x;
    int32_t y;
} UrgalGroupChoiceV1;

typedef struct UrgalGroupObservationV1 {
    uint32_t struct_size;
    uint32_t scope;
    uint32_t choice_count;
    uint32_t hovered_valid;
    uint64_t frame_index;
    uint64_t wait_sequence;
    uint64_t delivered_sequence;
    uint64_t consumed_sequence;
    int32_t hovered_number;
    int32_t held_number;
    int32_t delivered_number;
    int32_t consumed_number;
    UrgalGroupChoiceV1 choices[URGAL_GROUP_MAX_CHOICES];
} UrgalGroupObservationV1;

typedef struct UrgalCoreGroupObservationApiV1 {
    UrgalCoreSelbtnObservationApiV1 selbtn;
    uint32_t group_version;
    uint32_t group_reserved;
    int32_t (*observe_group)(UrgalCoreInstance*, uint32_t include_choices, UrgalGroupObservationV1*);
} UrgalCoreGroupObservationApiV1;

/* Independent native blocking MWND selection. Slots are the uncompressed
 * native message-window result indices, not GROUP button numbers. */
#define URGAL_CORE_MWND_OBSERVATION_VERSION_1 1u
#define URGAL_MWND_SCOPE_UNOBSERVED 0u
#define URGAL_MWND_SCOPE_OFFERS 1u
#define URGAL_MWND_SCOPE_HELD 2u
#define URGAL_MWND_SCOPE_UNADMITTED_WAIT 3u
#define URGAL_MWND_MAX_CHOICES 128u

typedef struct UrgalMwndChoiceV1 {
    uint32_t slot;
    int32_t x;
    int32_t y;
} UrgalMwndChoiceV1;

typedef struct UrgalMwndObservationV1 {
    uint32_t struct_size;
    uint32_t scope;
    uint32_t choice_count;
    uint32_t hovered_valid;
    uint64_t frame_index;
    uint64_t wait_sequence;
    uint64_t delivered_sequence;
    uint64_t consumed_sequence;
    uint32_t hovered_slot;
    uint32_t held_slot;
    uint32_t delivered_slot;
    uint32_t consumed_slot;
    UrgalMwndChoiceV1 choices[URGAL_MWND_MAX_CHOICES];
} UrgalMwndObservationV1;

typedef struct UrgalCoreMwndObservationApiV1 {
    UrgalCoreGroupObservationApiV1 group;
    uint32_t mwnd_version;
    uint32_t mwnd_reserved;
    int32_t (*observe_mwnd)(UrgalCoreInstance*, uint32_t include_choices, UrgalMwndObservationV1*);
} UrgalCoreMwndObservationApiV1;

typedef const UrgalCoreApiV1* (*UrgalCoreGetApiFn)(uint32_t requested_abi_version);

static inline int32_t urgal_core_validate_api_v1(const UrgalCoreApiV1* api) {
    if (!api) return 0;
    if (api->abi_version != URGAL_CORE_ABI_VERSION_1) return 0;
    if (api->struct_size < sizeof(UrgalCoreApiV1)) return 0;
    if (!api->core_name_utf8 || api->core_name_utf8[0] == '\0') return 0;
    if (!api->create || !api->destroy || !api->step) return 0;

    if (api->supported_render_modes == 0u) return 0;
    if ((api->supported_render_modes & ~URGAL_RENDER_MODE_KNOWN_MASK) != 0u) return 0;

    if ((api->supported_render_modes &
         (URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER) |
          URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_HYBRID))) != 0u) {
        if (!api->acquire_framebuffer || !api->release_framebuffer) return 0;
    }
    if ((api->supported_render_modes &
         (URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_RENDER_IR) |
          URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_HYBRID))) != 0u) {
        if (!api->acquire_render_ir || !api->release_render_ir || !api->acquire_texture) return 0;
    }

    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* URGAL_CORE_API_H */
