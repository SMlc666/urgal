#include "core_host_render_textures.hpp"

#include <array>
#include <cassert>
#include <cstddef>
#include <iostream>

namespace texture = urgal::gdext::core_host::render_textures;
using Cache = std::vector<urgal::gdext::UrgalCoreHostInstance::CachedIrTexture>;
#if UINTPTR_MAX == UINT64_MAX
static_assert(sizeof(UrgalRenderIrViewV1) == 48 && offsetof(UrgalRenderIrViewV1,textures) == 40);
static_assert(sizeof(UrgalRenderIrWithProvenanceV1) == 72 && offsetof(UrgalRenderIrWithProvenanceV1,provenance) == 64);
static_assert(sizeof(UrgalTextureProvenanceV1) == 24 && offsetof(UrgalTextureProvenanceV1,immutable_token) == 8);
#endif

int main() {
    const uint32_t width = 1281;
    const uint32_t height = 721;
    const size_t byte_count = static_cast<size_t>(width)*height*4u;
    const std::vector<uint8_t> first(byte_count, 19u);
    const std::vector<uint8_t> same_bytes(byte_count, 19u);
    const std::vector<uint8_t> different(byte_count, 128u);
    const auto known_hash = texture::content_hash(width,height,first);
    std::array<UrgalTextureViewV1,2> views{{
        {sizeof(UrgalTextureViewV1), 14u, width, height, width*4u, URGAL_PIXEL_FORMAT_RGBA8888, 1u, first.data(), byte_count},
        {sizeof(UrgalTextureViewV1), 16u, width, height, width*4u, URGAL_PIXEL_FORMAT_RGBA8888, 1u, first.data(), byte_count}
    }};
    std::array<UrgalTextureProvenanceV1,2> rows{{
        {14u,0u,1u,known_hash},
        {16u,0u,1u,known_hash}
    }};
    UrgalRenderIrWithProvenanceV1 frame{
        {sizeof(UrgalRenderIrWithProvenanceV1),2,2,1,1,nullptr,0,views.data()},
        URGAL_RENDER_IR_PROVENANCE_VERSION_1,1,1,rows.data(),
    };
    Cache before, after;
    texture::CopyStats stats;
    assert(texture::snapshot(frame,before,after,&stats)==nullptr && after.size()==1);
    assert(stats.copied_bytes==byte_count && stats.legacy_compare_bytes==0 && stats.verified_reuse_bytes==0);
    assert(after[0].rgba8==first && after[0].key=="img_"+texture::hex(known_hash));
    before=std::exchange(after,{});
    ++frame.base.generation;
    ++frame.provenance_generation;
    ++views[0].generation;
    stats={};
    assert(texture::snapshot(frame,before,after,&stats)==nullptr && after.size()==1);
    assert(stats.copied_bytes==0 && stats.legacy_compare_bytes==0 && stats.verified_reuse_bytes==byte_count);
    assert(after[0].rgba8==first);
    before=std::exchange(after,{});
    auto legacy=frame;
    legacy.base.struct_size=sizeof(UrgalRenderIrViewV1);
    stats={};
    assert(texture::snapshot(legacy,before,after,&stats)==nullptr && after.size()==1);
    assert(stats.copied_bytes==0 && stats.legacy_compare_bytes==byte_count && stats.verified_reuse_bytes==0);
    assert(after[0].rgba8==first && after[0].immutable_token==0);
    before=std::exchange(after,{});

    // The existing V1 mock and third-party cores may treat struct_size
    // only as input capacity. Their untouched zero tail remains legacy.
    UrgalRenderIrWithProvenanceV1 prefix_only{};
    prefix_only.base=frame.base;
    assert(prefix_only.base.struct_size==sizeof(prefix_only));
    stats={};
    assert(texture::snapshot(prefix_only,before,after,&stats)==nullptr && after.size()==1);
    assert(after[0].rgba8==first && after[0].immutable_token==0 &&
           stats.legacy_compare_bytes==byte_count && stats.verified_reuse_bytes==0);
    before=std::exchange(after,{});
    prefix_only.provenance_generation=frame.base.generation;
    assert(texture::snapshot(prefix_only,before,after)!=nullptr && after.empty());
    prefix_only.provenance_generation=0;
    prefix_only.provenance_version=2;
    assert(texture::snapshot(prefix_only,before,after)!=nullptr && after.empty());
    prefix_only.provenance_version=1; // claimed but missing table/count
    assert(texture::snapshot(prefix_only,before,after)!=nullptr && after.empty());

    // A new allocation and legitimate hash replaces the old payload.
    rows[0].immutable_token=2;
    rows[0].content_fnv1a=texture::content_hash(width,height,different);
    views[0].pixels=different.data();
    stats={};
    assert(texture::snapshot(frame,before,after,&stats)==nullptr && stats.copied_bytes==byte_count);
    assert(after[0].rgba8==different);
    before=std::exchange(after,{});
    // Reusing an old token with changed metadata rejects before use even
    // when the claimant knows the actual content key.
    rows[0].content_fnv1a=known_hash;
    assert(texture::snapshot(frame,before,after)!=nullptr && after.empty());
    rows[0].immutable_token=3;
    assert(texture::snapshot(frame,before,after)!=nullptr && after.empty());

    rows[0].immutable_token=1;
    views[0].pixels=first.data();
    views[1].generation=views[0].generation;
    frame.base.texture_count=2;
    frame.provenance_count=2;
    views[1].pixels=same_bytes.data();
    // Equal bytes at another address in *this* borrow do not prove the same
    // immutable allocation. A rejected second row must leave no first row.
    assert(texture::snapshot(frame,before,after)!=nullptr && after.empty());
    views[1].pixels=first.data();
    assert(texture::snapshot(frame,before,after)==nullptr && after.size()==2);
    before=std::exchange(after,{});
    --frame.provenance_generation;
    assert(texture::snapshot(frame,before,after)!=nullptr && after.empty());
    ++frame.provenance_generation;
    rows[1].texture_id=rows[0].texture_id;
    assert(texture::snapshot(frame,before,after)!=nullptr && after.empty());
    rows[1].texture_id=views[1].texture_id;
    rows[1].immutable_token=0;
    assert(texture::snapshot(frame,before,after)!=nullptr && after.empty());

    // Stable distinct allocations can move positions without another scan
    // or copy. The expected pixels remain bound to the current row IDs.
    before.clear();
    views[1].pixels=different.data();
    rows[1].immutable_token=2;
    rows[1].content_fnv1a=texture::content_hash(width,height,different);
    assert(texture::snapshot(frame,before,after)==nullptr && after.size()==2);
    before=std::exchange(after,{});
    std::swap(views[0],views[1]);
    std::swap(rows[0],rows[1]);
    stats={};
    assert(texture::snapshot(frame,before,after,&stats)==nullptr && after.size()==2);
    assert(after[0].texture_id==16 && after[0].rgba8==different &&
           after[1].texture_id==14 && after[1].rgba8==first);
    assert(stats.copied_bytes==0 && stats.legacy_compare_bytes==0 &&
           stats.verified_reuse_bytes==2*byte_count);

    // Replace one row while moving the survivor to a later index.
    // The new row may not steal the still-needed immutable allocation.
    before=std::exchange(after,{});
    const auto replacement_hash=texture::content_hash(width,height,same_bytes);
    views[0].pixels=same_bytes.data();
    rows[0].immutable_token=3;
    rows[0].content_fnv1a=replacement_hash;
    views[1].pixels=different.data();
    rows[1].immutable_token=2;
    rows[1].content_fnv1a=texture::content_hash(width,height,different);
    stats={};
    assert(texture::snapshot(frame,before,after,&stats)==nullptr && after.size()==2);
    assert(after[0].texture_id==16 && after[0].rgba8==same_bytes &&
           after[1].texture_id==14 && after[1].rgba8==different);
    assert(stats.copied_bytes==byte_count && stats.legacy_compare_bytes==0 &&
           stats.verified_reuse_bytes==byte_count);

    std::cout << "NATIVE_TEXTURE_PROVENANCE=PASS LEGACY_SCAN_BYTES=" << byte_count
              << " EXACT_REUSE_SCAN_BYTES=0 MALFORMED_AND_ALIAS_REFUSED\n";
}
