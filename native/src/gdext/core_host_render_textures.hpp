#ifndef URGAL_GDEXT_CORE_HOST_RENDER_TEXTURES_HPP
#define URGAL_GDEXT_CORE_HOST_RENDER_TEXTURES_HPP

#include "core_host_state.hpp"

#include <cstdio>
#include <cstring>
#include <memory>
#include <optional>
#include <span>
#include <unordered_set>

namespace urgal::gdext::core_host::render_textures {

inline constexpr uint32_t kMaxRenderIrTextures = 512u;
inline constexpr size_t kMaxRenderIrTextureTotalBytes = 128u * 1024u * 1024u;
inline constexpr size_t kDescriptorReceiptHeaderBytes = 16u;
inline constexpr size_t kDescriptorReceiptRowBytes = 32u;
inline constexpr size_t kMaxDescriptorReceiptBytes =
    kDescriptorReceiptHeaderBytes + kMaxRenderIrTextures * kDescriptorReceiptRowBytes;

// Exact opaque ordered descriptor metadata, not a digest. All row fields
// below come from the already validated, detached snapshot. The host
// verifies that snapshot belongs to the requested live acquired frame.
// Format UTR1, little-endian count and instance epoch, then for each row:
// texture ID, width, height, source stride (u32), immutable token and
// canonical content key (u64). No pointers, pixels or lease addresses.
inline size_t ordered_descriptor_receipt(
    uint64_t epoch, const std::vector<UrgalCoreHostInstance::CachedIrTexture>& textures,
    std::span<uint8_t> output) noexcept {
    if (!epoch || textures.empty() || textures.size() > kMaxRenderIrTextures) return 0;
    const size_t total = kDescriptorReceiptHeaderBytes + textures.size() * kDescriptorReceiptRowBytes;
    if (output.size() < total) return 0;
    size_t at = 0;
    auto write_le = [&](uint64_t value, unsigned bytes) {
        for (unsigned i = 0; i < bytes; ++i) {
            output[at++] = static_cast<uint8_t>(value & 0xffu);
            value >>= 8u;
        }
    };
    output[at++] = 'U'; output[at++] = 'T'; output[at++] = 'R'; output[at++] = '1';
    write_le(textures.size(), 4);
    write_le(epoch, 8);
    size_t bytes = 0;
    for (const auto& row : textures) {
        if (!row.texture_id || !row.immutable_token || !row.width || !row.height ||
            row.width > kMaxFramebufferDim || row.height > kMaxFramebufferDim ||
            row.source_stride < uint64_t(row.width) * 4u) return 0;
        const uint64_t packed = uint64_t(row.width) * row.height * 4u;
        if (packed != row.rgba8.size() || packed > kMaxRenderIrTextureTotalBytes - bytes) return 0;
        bytes += static_cast<size_t>(packed);
        write_le(row.texture_id, 4);
        write_le(row.width, 4);
        write_le(row.height, 4);
        write_le(row.source_stride, 4);
        write_le(row.immutable_token, 8);
        write_le(row.content_hash, 8);
    }
    return at;
}

// Both borrowed ABI view types use the same packed RGBA representation.
enum class StridePolicy { Explicit, ZeroMeansTight };

struct PixelRows {
    const uint8_t* pixels;
    size_t row_bytes;
    size_t stride;
    size_t packed_bytes;
    bool bgra;

    template<typename View>
    static std::optional<PixelRows> checked(const View& view, StridePolicy policy) {
        if (!view.pixels || view.width == 0u || view.height == 0u ||
            view.width > kMaxFramebufferDim || view.height > kMaxFramebufferDim ||
            (view.pixel_format != URGAL_PIXEL_FORMAT_RGBA8888 &&
             view.pixel_format != URGAL_PIXEL_FORMAT_BGRA8888))
            return std::nullopt;
        const uint64_t row = uint64_t(view.width) * 4u;
        const uint64_t stride = view.stride_bytes == 0u && policy == StridePolicy::ZeroMeansTight
            ? row : view.stride_bytes;
        // Width and height are bounded above; ABI stride is uint32_t.
        // Check the source extent before converting offsets to size_t.
        const uint64_t packed = row * view.height;
        if (stride < row || (view.height - 1u) * stride + row > view.byte_len ||
            packed > std::numeric_limits<size_t>::max())
            return std::nullopt;
        return PixelRows{view.pixels, size_t(row), size_t(stride), size_t(packed),
                         view.pixel_format == URGAL_PIXEL_FORMAT_BGRA8888};
    }

    bool matches_rgba(const std::vector<uint8_t>& existing) const {
        if (bgra || existing.size() != packed_bytes) return false;
        if (stride == row_bytes) return std::memcmp(existing.data(), pixels, packed_bytes) == 0;
        for (size_t src = 0, dst = 0; dst < packed_bytes; src += stride, dst += row_bytes)
            if (std::memcmp(existing.data() + dst, pixels + src, row_bytes) != 0) return false;
        return true;
    }

    void copy_rgba(std::vector<uint8_t>& out) const {
        out.resize(packed_bytes);
        for (size_t src = 0, dst = 0; dst < packed_bytes; src += stride, dst += row_bytes) {
            const auto* input = pixels + src;
            auto* output = out.data() + dst;
            if (!bgra) {
                std::memcpy(output, input, row_bytes);
            } else {
                for (size_t x = 0; x < row_bytes; x += 4u) {
                    output[x] = input[x + 2u];
                    output[x + 1u] = input[x + 1u];
                    output[x + 2u] = input[x];
                    output[x + 3u] = input[x + 3u];
                }
            }
        }
    }
};

inline uint64_t content_hash(uint32_t width, uint32_t height, const std::vector<uint8_t>& rgba) {
    uint64_t hash = 0xcbf29ce484222325ULL;
    const auto mix = [&hash](uint8_t b) {
        hash ^= static_cast<uint64_t>(b);
        hash *= 0x00000100000001b3ULL;
    };
    for (int i = 0; i < 4; ++i) mix(static_cast<uint8_t>((width >> (i * 8)) & 0xFFu));
    for (int i = 0; i < 4; ++i) mix(static_cast<uint8_t>((height >> (i * 8)) & 0xFFu));
    for (uint8_t b : rgba) mix(b);
    return hash;
}

inline std::string hex(uint64_t hash) {
    char buf[17];
    std::snprintf(buf, sizeof(buf), "%016llx", static_cast<unsigned long long>(hash));
    return std::string(buf, 16);
}

struct CopyStats {
    size_t legacy_compare_bytes = 0; // candidate spans, not CPU instruction counts
    size_t verified_reuse_bytes = 0;
    size_t copied_bytes = 0;
};

/// Consume one borrow while its core lease is outstanding. The cache may
/// retain bytes and validated scalar metadata, but never a native address or
/// a stale view. A rejected frame leaves the staging output empty.
inline const char* snapshot(const UrgalRenderIrWithProvenanceV1& extended,
                           std::vector<UrgalCoreHostInstance::CachedIrTexture>& previous,
                           std::vector<UrgalCoreHostInstance::CachedIrTexture>& output,
                           CopyStats* stats = nullptr) {
    if (!output.empty() || std::addressof(previous) == std::addressof(output)) {
        return "acquire_render_ir_json: texture output must be a distinct empty staging list";
    }
    bool accepted = false;
    const ScopeGuard reject_partial([&] { if (!accepted) output.clear(); });
    const auto& view = extended.base;
    if (view.texture_count > kMaxRenderIrTextures || (view.texture_count && !view.textures)) {
        return "acquire_render_ir_json: invalid texture count or table";
    }
    // V1 producers may preserve the caller-supplied struct_size while
    // filling only the prefix. The caller zero-initializes the extension;
    // a wholly untouched tail is explicitly legacy, never provenance.
    const bool has_capacity = view.struct_size == sizeof(extended);
    const bool empty_tail = extended.provenance_version == 0 &&
                            extended.provenance_count == 0 &&
                            extended.provenance_generation == 0 &&
                            extended.provenance == nullptr;
    const bool stamped = has_capacity && !empty_tail;
    if ((stamped && (view.generation == 0 ||
                     extended.provenance_version != URGAL_RENDER_IR_PROVENANCE_VERSION_1 ||
                     extended.provenance_count != view.texture_count ||
                     extended.provenance_generation != view.generation ||
                     (view.texture_count != 0u) != (extended.provenance != nullptr))) ||
        (!has_capacity && view.struct_size != sizeof(UrgalRenderIrViewV1))) {
        return "acquire_render_ir_json: invalid texture provenance header";
    }

    struct PreviousStamp { uint32_t width, height, stride; uint64_t hash; size_t index; };
    std::unordered_map<uint64_t, PreviousStamp> previous_stamps;
    // This stack-local table verifies aliases only *within* the one current
    // borrow. It is discarded before releasing the native pointers.
    std::unordered_map<uint64_t, uint32_t> current_stamps;
    std::unordered_set<uint32_t> current_ids;
    if (stamped) {
        previous_stamps.reserve(previous.size());
        current_stamps.reserve(view.texture_count);
        current_ids.reserve(view.texture_count);
        for (uint32_t i = 0; i < view.texture_count; ++i) {
            current_stamps.try_emplace(extended.provenance[i].immutable_token, i);
        }
        for (size_t i = 0; i < previous.size(); ++i) {
            const auto& texture = previous[i];
            if (texture.immutable_token != 0 && current_stamps.contains(texture.immutable_token)) {
                previous_stamps.emplace(texture.immutable_token, PreviousStamp{
                    texture.width, texture.height, texture.source_stride, texture.content_hash, i});
            }
        }
        // Retire unmatched rows early, except a same-shaped slot a new
        // allocation can reuse. A later stable token always keeps its row.
        for (size_t i = 0; i < previous.size(); ++i) {
            auto& texture = previous[i];
            if (current_stamps.contains(texture.immutable_token)) continue;
            if (i >= view.texture_count || previous_stamps.contains(extended.provenance[i].immutable_token) ||
                texture.width != view.textures[i].width || texture.height != view.textures[i].height) {
                texture = {};
            }
        }
    }

    size_t total_tex_bytes = 0;
    output.reserve(view.texture_count);
    for (uint32_t i = 0; i < view.texture_count; ++i) {
        const UrgalTextureViewV1& tv = view.textures[i];
        const auto rows = tv.struct_size >= sizeof(UrgalTextureViewV1)
            ? PixelRows::checked(tv, StridePolicy::Explicit) : std::nullopt;
        if (!rows) return "acquire_render_ir_json: invalid texture descriptor";
        const auto packed_bytes = rows->packed_bytes;
        if (packed_bytes > kMaxRenderIrTextureTotalBytes - total_tex_bytes) {
            return "acquire_render_ir_json: texture payload exceeds 128 MiB limit";
        }
        total_tex_bytes += packed_bytes;

        uint64_t token = 0;
        uint64_t known_hash = 0;
        size_t reuse_index = output.size();
        if (stamped) {
            if (reuse_index < previous.size() && current_stamps.contains(previous[reuse_index].immutable_token)) {
                reuse_index = previous.size(); // reserved for its real immutable token
            }
            const auto& stamp = extended.provenance[i];
            if (tv.texture_id == 0 || tv.generation != view.generation ||
                tv.pixel_format != URGAL_PIXEL_FORMAT_RGBA8888 ||
                stamp.texture_id != tv.texture_id || stamp.reserved != 0 ||
                stamp.immutable_token == 0 || !current_ids.insert(tv.texture_id).second) {
                return "acquire_render_ir_json: malformed texture provenance";
            }
            token = stamp.immutable_token;
            known_hash = stamp.content_fnv1a;
            if (const auto prior = previous_stamps.find(token); prior != previous_stamps.end()) {
                const auto& before = prior->second;
                if (before.width != tv.width || before.height != tv.height ||
                    before.stride != tv.stride_bytes || before.hash != known_hash) {
                    return "acquire_render_ir_json: inconsistent immutable texture token";
                }
                // The native handle order is not part of a texture's
                // identity. Reuse the retained allocation after a reorder.
                if (before.index < previous.size() &&
                    previous[before.index].rgba8.size() == packed_bytes) {
                    reuse_index = before.index;
                }
            }
            const auto owner_index = current_stamps.at(token);
            if (owner_index != i) {
                const auto& same = view.textures[owner_index];
                if (same.pixels != tv.pixels || same.width != tv.width || same.height != tv.height ||
                    same.stride_bytes != tv.stride_bytes || same.byte_len != tv.byte_len ||
                    extended.provenance[owner_index].content_fnv1a != known_hash) {
                    return "acquire_render_ir_json: conflicting allocation in current texture borrow";
                }
            }
        }
        UrgalCoreHostInstance::CachedIrTexture cached{};
        if (reuse_index < previous.size()) {
            auto& prior = previous[reuse_index];
            if (prior.width == tv.width && prior.height == tv.height && prior.rgba8.size() == packed_bytes) {
                cached = std::move(prior);
            } else if (!stamped) {
                // Never keep two full snapshots when an unmatched legacy row grows.
                previous.clear();
            }
        }
        bool unchanged = false;
        if (stamped) {
            unchanged = cached.immutable_token == token;
            if (stats && unchanged) stats->verified_reuse_bytes += packed_bytes;
        } else if (!rows->bgra && cached.rgba8.size() == packed_bytes) {
            if (stats) stats->legacy_compare_bytes += packed_bytes;
            unchanged = rows->matches_rgba(cached.rgba8);
        }
        cached.texture_id = tv.texture_id;
        cached.width = tv.width;
        cached.height = tv.height;
        cached.source_stride = tv.stride_bytes;
        cached.immutable_token = token;
        if (!unchanged) {
            rows->copy_rgba(cached.rgba8);
            if (stats) stats->copied_bytes += packed_bytes;
            cached.content_hash = content_hash(cached.width, cached.height, cached.rgba8);
            if (stamped && cached.content_hash != known_hash) {
                return "acquire_render_ir_json: texture provenance hash does not match bytes";
            }
            cached.hash_hex = hex(cached.content_hash);
            cached.key = "img_" + cached.hash_hex;
        }
        output.push_back(std::move(cached));
    }
    accepted = true;
    return nullptr;
}

} // namespace urgal::gdext::core_host::render_textures

#endif
