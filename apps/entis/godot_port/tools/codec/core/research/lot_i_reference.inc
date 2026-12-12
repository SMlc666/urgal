// SPDX-License-Identifier: GPL-3.0-or-later
// Private reference model for the SDK-witnessed integer I-LOT profile.
// Included only by the dedicated research build inside yzk::codec.
namespace research {
namespace {
using Sample = std::int16_t;
using Plane = std::array<Sample, 64>;
using Edge = std::array<Sample, 32>;

constexpr Sample wrap_word(std::int64_t x) {
    const auto bits = static_cast<std::uint16_t>(x);
    return static_cast<Sample>(bits < 32768U ? bits : static_cast<int>(bits) - 65536);
}

constexpr std::int64_t wrap_dword(std::int64_t x) {
    const auto bits = static_cast<std::uint32_t>(x);
    return bits < 0x80000000U ? bits : static_cast<std::int64_t>(bits) - (std::int64_t{1} << 32);
}

constexpr Sample sat(int v) { return yzk::clamp_s16(v); }

constexpr Sample fixed(int left, int right, int a, int b, unsigned shift) {
    const auto dot = static_cast<std::int64_t>(a) * left + static_cast<std::int64_t>(b) * right;
    return yzk::clamp_s16(yzk::floor_shift(wrap_dword(dot), shift));
}

void vertical_lap(Plane &p, Edge &previous) {
    // The extended grid has an implicit zero overlap outside its top edge.
    for (std::size_t x = 0; x < 8; ++x) {
        const int f1 = wrap_word(16 * p[8 + x]);
        const int f3 = wrap_word(16 * p[24 + x]);
        const int f5 = p[40 + x], f7 = p[56 + x];
        const int mixed5 = fixed(f5, f7, 7931, 31795, 11);
        const int mixed3 = fixed(f3, mixed5, 15103, 29081, 15);
        p[8+x] = fixed(f1, mixed3, 22237, 24069, 17);
        p[24+x] = fixed(f1, mixed3, -24068, 22237, 17);
        p[40+x] = fixed(f3, mixed5, -29080, 15103, 17);
        p[56+x] = fixed(f5, f7, -31794, 7931, 13);
        for (std::size_t k = 0; k < 4; ++k) {
            const std::size_t pos = k * 16 + x, edge = k * 8 + x;
            const int lo = wrap_word(4 * p[pos]), hi = p[pos+8];
            const int remembered = previous[edge];
            const int delta = sat(lo-hi);
            previous[edge] = sat(lo+hi);
            p[pos] = sat(remembered+delta);
            p[pos+8] = sat(remembered-delta);
        }
    }
}

void horizontal_lap(Plane &p, Edge &previous) {
    // In the measured profile, the second row of the packed pair has
    // a distinct middle mixing weight. Keep this scalar witness explicit.
    for (std::size_t y = 0; y < 8; ++y) {
        auto *row = p.data() + y * 8;
        const int f1 = row[1], f3 = row[3], f5 = row[5], f7 = row[7];
        const auto mix = [](int a, int b, int weight1, int weight2) {
            return wrap_word(yzk::floor_shift(static_cast<std::int64_t>(a)*weight1
                + static_cast<std::int64_t>(b)*weight2, 15));
        };
        const int mixed5 = mix(f5, f7, 7931, 31795);
        const int mixed3 = mix(f3, mixed5, 15103, y % 2 == 0 ? 29081 : 2908);
        row[1] = fixed(f1, mixed3, 22237, 24069, 15);
        row[3] = fixed(f1, mixed3, -24068, 22237, 15);
        row[5] = fixed(f3, mixed5, -29080, 15103, 15);
        row[7] = fixed(f5, f7, -31794, 7931, 15);
        for (std::size_t k = 0; k < 4; ++k) {
            const std::size_t pos = k * 2, edge = y * 4 + k;
            const int lo = row[pos], hi = row[pos+1], remembered = previous[edge];
            const int delta = sat(lo-hi);
            previous[edge] = sat(lo+hi);
            row[pos] = static_cast<Sample>(yzk::floor_shift(sat(remembered+delta),1));
            row[pos+1] = static_cast<Sample>(yzk::floor_shift(sat(remembered-delta),1));
        }
    }
}

void finish_lot_plane(Plane &plane) {
    Plane horizontal{};
    for (std::size_t row=0;row<8;row++)
        for (std::size_t x=0;x<8;x++) {
            std::int64_t dot=0;
            for (std::size_t n=0;n<8;n++)
                dot += static_cast<std::int64_t>(plane[row*8+n])*kLegacyIdctBasis[x][n];
            horizontal[row*8+x] = yzk::clamp_s16(yzk::floor_shift(wrap_dword(dot),16));
        }
    for (std::size_t y=0;y<8;y++)
        for (std::size_t x=0;x<8;x++) {
            std::int64_t dot=0;
            for (std::size_t n=0;n<8;n++)
                dot += static_cast<std::int64_t>(horizontal[n*8+x])*kLegacyIdctBasis[y][n];
            plane[y*8+x] = yzk::clamp_s16(yzk::floor_shift(wrap_dword(dot),17));
        }
}

constexpr std::array<unsigned,64> kLotZigZag = {{
    0,1,8,16,9,2,3,10,17,24,32,25,18,11,4,5,
    12,19,26,33,40,48,41,34,27,20,13,6,7,14,21,28,
    35,42,49,56,57,50,43,36,29,22,15,23,30,37,44,51,
    58,59,52,45,38,31,39,46,53,60,61,54,47,55,62,63
}};

// Tile indices in an independently full-rate plane; low-rate chroma each
// uses a single tile. An overlap cache is shared only across coincident
// tile rows/columns of the same color plane.
struct Tile { std::size_t plane, x, y; };

Tile lot_tile(std::size_t block, bool full) {
    if (full || block < 4)
        return {block / 4, block % 2, (block % 4) / 2};
    if (block < 6) return {block - 3, 0, 0};
    const size_t a = block - 6;
    return {3, a % 2, a / 2};
}

} // namespace

Result<LotIResult> decode_lot_i(ByteView payload, std::size_t width,
    std::size_t height, MeiChromaSampling chroma, bool keep_signed_planes, bool has_alpha) noexcept try {
    const auto blocks = mei_blocks_per_macroblock(chroma, has_alpha);
    if (!payload.data || payload.size < 4 || payload.size > 2U*1024U*1024U
        || (payload.data[1] & 3U) != 0 || width == 0 || width > 1024
        || height == 0 || height > 1024 || blocks == 0)
        return {{}, {ErrorCode::invalid_input,"Unsupported LOT I reference fixture."}};

    LotIResult out;
    out.columns = (width+15)/16+1;
    out.rows = (height+15)/16+1;
    out.subblocks = blocks;
    const bool full = chroma == MeiChromaSampling::yuv444;
    const auto samples = out.columns*out.rows*blocks*64;
    // RGB and trace are intentionally owned by the witness. The codec's
    // default path will never allocate these arrays for a user movie.
    const size_t pixel_bytes = has_alpha ? 4 : 3;
    const auto trace_and_output = samples*(1 + (keep_signed_planes ? sizeof(Sample) : 0))
        + width*height*pixel_bytes;
    const auto cache_and_metadata = (out.columns+1)*(has_alpha ? 8 : 6)*sizeof(Edge)
        + out.columns*out.rows*2 + 64U*1024U; // Entropy, fixed work planes, and headers.
    if (payload.size + trace_and_output + cache_and_metadata > 16U*1024U*1024U)
        return {{},{ErrorCode::exhausted,"LOT reference fixture exceeds its working-set budget."}};

    std::vector<std::int8_t> coefficients, operations, flags, motion;
    std::array<std::uint8_t,128> quantization{};
    std::string error;
    // LOT emits one surrounding macroblock in each direction. Some older
    // 4:4:4 encoders paired 8-pixel blocks with floor division and wrote
    // a shorter grid. Never synthesize the missing coefficients: accept
    // the complete grid by its actual packet, regardless of dimensions.
    if (!decode_mei_i_frame_coefficients(payload.data,payload.size,width+16,height+16,
        blocks,coefficients,quantization,operations,flags,motion,error,0)
        || coefficients.size()!=samples) {
        const auto half_tail = [](std::size_t size) { return size % 16 > 0 && size % 16 <= 8; };
        if (full && (half_tail(width) || half_tail(height)))
            return {{},{ErrorCode::incomplete_stream,
                "LOT 4:4:4 anchor lacks a complete lapped grid (legacy short edge)."}};
        return {{},{ErrorCode::invalid_input,error.empty() ? "LOT coefficients do not match the lapped grid." : error.c_str()}};
    }

    const auto full_rate = [full](size_t plane) { return full || plane == 0 || plane == 3; };
    const auto unsigned_intra = [](size_t plane) { return plane == 0 || plane == 3; };
    std::array<std::vector<Edge>,4> vert;
    for (size_t plane = 0; plane < (has_alpha ? 4U : 3U); ++plane)
        vert[plane].resize(out.columns*(full_rate(plane) ? 2 : 1));
    if (keep_signed_planes) out.signed_planes.reserve(samples);
    std::vector<std::uint8_t> pixels(width * height * pixel_bytes);
    for (std::size_t y=0;y<out.rows;y++) {
        std::array<std::array<Edge,2>,4> horizontal{};
        for (std::size_t x=0;x<out.columns;x++) {
            std::array<std::array<std::int8_t,64>,16> raster{};
            const auto index=y*out.columns+x;
            for (std::size_t b=0;b<blocks;b++) {
                const Tile tile=lot_tile(b,full);
                auto &width_state=horizontal[tile.plane][tile.y];
                auto &height_state=vert[tile.plane][x*(full_rate(tile.plane) ? 2 : 1)+tile.x];
                Plane spectrum{};
                const auto q=unsigned_intra(tile.plane) ? 0U : 1U;
                for (std::size_t k=0;k<64;k++) {
                    const auto coefficient=coefficients[(index*64+k)*blocks+b];
                    const auto quantizer=quantization[q*64+k];
                    const auto operation=operations[index*2+q];
                    // Only the original six-tile RGB layout uses the fast quantizer.
                    spectrum[kLotZigZag[k]] = blocks != 6
                        ? yzk::mei_legacy::dequantize_general(coefficient,quantizer,operation)
                        : yzk::mei_legacy::dequantize(coefficient,quantizer,operation);
                }
                vertical_lap(spectrum,height_state);
                horizontal_lap(spectrum,width_state);
                finish_lot_plane(spectrum);
                if (keep_signed_planes)
                    out.signed_planes.insert(out.signed_planes.end(),spectrum.begin(),spectrum.end());
                for (std::size_t k=0;k<64;k++)
                    raster[b][k] = unsigned_intra(tile.plane) ? yzk::wrap_s8(mei_clamp_byte(spectrum[k]))
                        : static_cast<std::int8_t>(std::clamp<int>(spectrum[k],-128,127));
            }
            if (x==0 || y==0) continue;
            for (std::size_t j=0;j<16 && (y-1)*16+j<height;j++)
                for (std::size_t i=0;i<16 && (x-1)*16+i<width;i++) {
                    const auto block=j/8*2+i/8, pos=(j%8)*8+i%8;
                    const int luma=static_cast<std::uint8_t>(raster[block][pos]);
                    const int u=full ? raster[4+block][pos] : yzk::mei_legacy::upsample_chroma(raster[4],i,j);
                    const int v=full ? raster[8+block][pos] : yzk::mei_legacy::upsample_chroma(raster[5],i,j);
                    const auto rgb=yzk::mei_legacy::convert_rgb(luma,u,v);
                    const auto dest=(((y-1)*16+j)*width+(x-1)*16+i)*pixel_bytes;
                    pixels[dest]=mei_clamp_byte(rgb.red);
                    pixels[dest+1]=mei_clamp_byte(rgb.green);
                    pixels[dest+2]=mei_clamp_byte(rgb.blue);
                    if (has_alpha)
                        pixels[dest+3]=static_cast<std::uint8_t>(raster[(full ? 12 : 6)+block][pos]);
                }
        }
    }
    if (has_alpha)
        out.rgba = std::move(pixels);
    else
        out.rgb = std::move(pixels);
    return {std::move(out),{}};
} catch (const std::bad_alloc &) {
    return {{},{ErrorCode::allocation_failure,"LOT reference cannot allocate working buffers."}};
} catch (...) {
    return {{},{ErrorCode::internal_error,"LOT reference failed."}};
}

} // namespace research
