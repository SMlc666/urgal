// Offline decoder for a single native SR10 numbered slot. No file writes.
// Only allow numeric snapshot fields out; exclude strings, scripts and history.
#include "hy_codec.hpp"
#include <algorithm>
#include <array>
#include <cstdint>
#include <iostream>
#include <vector>

using Bytes = std::vector<uint8_t>;
static constexpr size_t size_a = 0xe888;

static int32_t i32(const uint8_t *p) {
    return int32_t(uint32_t(p[0]) | uint32_t(p[1]) << 8 |
                   uint32_t(p[2]) << 16 | uint32_t(p[3]) << 24);
}

static void show(const uint8_t *a) {
    auto depth = i32(a + 0xda0);
    std::cout << "{\"kind\":" << unsigned(a[0]) << ",\"script_id\":" << i32(a + 0xda4)
              << ",\"script_checksum\":" << uint32_t(i32(a + 0xda8))
              << ",\"pc\":" << i32(a + 0xdac) << ",\"pending\":" << unsigned(a[0xdb1])
              << ",\"halted\":" << unsigned(a[0xdb0]) << ",\"depth\":" << depth
              << ",\"song_operand\":" << i32(a + 0xe880) << ",\"gauge\":" << i32(a + 0xe884)
              << ",\"top\":";
    if (depth > 0 && depth <= 256) std::cout << i32(a + 0x99c + 4 * (depth - 1));
    else std::cout << "null";
    std::cout << "}";
}

int main() {
    // Native writer reserves four times the decoded byte count.
    Bytes in(4 + 8 * size_a + 1);
    std::cin.read(reinterpret_cast<char*>(in.data()), std::streamsize(in.size()));
    const auto n = size_t(std::cin.gcount());
    if (!std::cin.eof() || n >= in.size() || n < 9 || !std::equal(in.begin(), in.begin() + 4, "SR10"))
        return 2;
    if (((size_t(in[n-3]) << 16) | (size_t(in[n-2]) << 8) | size_t(in[n-1])) != n - 4)
        return 3;
    auto raw = urgal::hy::range_decode(in.data() + 4, n - 4, 2 * size_a + 1);
    if (raw.size() != 2 * size_a) return 4;
    auto canonical = urgal::hy::range_encode(raw.data(), raw.size());
    if (canonical.size() != n - 4 || !std::equal(canonical.begin(), canonical.end(), in.begin() + 4))
        return 5;
    std::cout << "{\"a\":";
    show(raw.data());
    std::cout << ",\"b\":";
    show(raw.data() + size_a);
    std::cout << "}\n";
}
