// SPDX-License-Identifier: GPL-3.0-or-later
// Replays our ordinary fixed-size SDK-authored LOT I-picture witnesses.
#include "research/lot_i_reference.h"
#include <fstream>
#include <iostream>
#include <string_view>
using namespace yzk::codec;

static void write_le(std::ostream &f, std::uint32_t value, unsigned n) {
    while (n--) { f.put(static_cast<char>(value & 255U)); value >>= 8; }
}

int main(int argc, char **argv) {
    if (argc != 5) return 2;
    const std::string_view profile(argv[1]);
    if (profile != "411" && profile != "444") return 2;
    std::ifstream in(argv[2], std::ios::binary | std::ios::ate);
    const auto size = in.tellg();
    if (size < 4 || size > 2U * 1024U * 1024U) return 2;
    std::vector<std::uint8_t> bytes(static_cast<std::size_t>(size));
    if (!in.seekg(0) || !in.read(reinterpret_cast<char *>(bytes.data()), size)) return 2;
    const auto mode = profile == "411" ? MeiChromaSampling::yuv411 : MeiChromaSampling::yuv444;
    auto result=research::decode_lot_i({bytes.data(),bytes.size()},64,48,mode);
    if (!result) { std::cerr<<result.status.message()<<'\n'; return 1; }
    std::ofstream trace(argv[3],std::ios::binary), rgb(argv[4],std::ios::binary);
    const auto &s=result.value;
    for (std::size_t y=0;y<s.rows;y++) for (std::size_t x=0;x<s.columns;x++) {
        for (const auto item : {x,y,s.columns,s.rows,std::size_t{64},s.subblocks,std::size_t{26}})
            write_le(trace,static_cast<std::uint32_t>(item),4);
        const std::size_t block=(y*s.columns+x)*s.subblocks*64;
        for (std::size_t j=0;j<s.subblocks*64;j++)
            write_le(trace,static_cast<std::uint16_t>(s.signed_planes[block+j]),2);
    }
    rgb.write(reinterpret_cast<const char*>(s.rgb.data()),s.rgb.size());
    return !trace || !rgb;
}
