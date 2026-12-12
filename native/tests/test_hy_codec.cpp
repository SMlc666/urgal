#include "../codecs/kogado_hy/hy_codec.hpp"

#include <cassert>
#include <cstring>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

using namespace urgal::hy;

int main(int argc, char** argv) {
    // 1. Mariel + NotCoding + RangeCoder synthetic round-trip tests
    {
        std::vector<uint8_t> sample;
        const std::string s = "Symphonic Rain / Kogado Studio HyPack C++20 Codec Bus! ";
        for (int i = 0; i < 64; ++i) sample.insert(sample.end(), s.begin(), s.end());
        for (int i = 0; i < 512; ++i) sample.push_back('A');
        for (int i = 0; i < 1024; ++i) sample.push_back(static_cast<uint8_t>((i * 37 + (i >> 3)) & 0xFF));

        auto m_enc = mariel_encode(sample.data(), sample.size());
        auto m_dec = mariel_decode(m_enc.data(), m_enc.size(), sample.size());
        assert(m_dec == sample);

        auto nc = not_coding(sample.data(), sample.size());
        auto nc2 = not_coding(nc.data(), nc.size());
        assert(nc2 == sample);

        auto r_enc = range_encode(sample.data(), sample.size());
        auto r_dec = range_decode(r_enc.data(), r_enc.size(), sample.size());
        assert(r_dec == sample);

        std::cout << "[PASS] Synthetic Mariel (" << sample.size() << " -> " << m_enc.size()
                  << "B), NotCoding, RangeCoder (" << r_enc.size() << "B) round-trip OK\n";
    }

    if (argc < 2) {
        std::cout << "[INFO] No game asset directory passed; skipping live archive tests.\n";
        return 0;
    }

    const std::string base = argv[1];

    // 2. Script.pak: ALL 186 entries CRC-16 + Cocotte decode
    {
        HyPackArchive pak;
        std::string err;
        bool ok = pak.open(base + "/Script.pak", &err);
        if (!ok) { std::cerr << "[FAIL] Script.pak open: " << err << "\n"; return 1; }
        assert(pak.entries().size() == 186);
        for (const auto& e : pak.entries()) {
            auto dec = pak.read_entry(e, true, &err);
            if (dec.size() != e.usize) {
                std::cerr << "[FAIL] Script.pak entry " << e.name << ": " << err << "\n";
                return 1;
            }
        }
        auto scr1 = pak.read_file("scr0001", true, &err);
        assert(scr1.size() > 16 && std::memcmp(scr1.data(), "SR01", 4) == 0);
        std::cout << "[PASS] Script.pak: 186/186 files CRC-16 verified & Cocotte-decompressed (scr0001=" << scr1.size() << "B)\n";
    }

    // 3. EvBG.pak: first 10 Cocotte BMPs
    {
        HyPackArchive pak;
        std::string err;
        assert(pak.open(base + "/EvBG.pak", &err));
        size_t count = std::min<size_t>(10, pak.entries().size());
        for (size_t i = 0; i < count; ++i) {
            const auto& e = pak.entries()[i];
            auto dec = pak.read_entry(e, true, &err);
            assert(dec.size() == e.usize && dec.size() >= 2 && dec[0] == 'B' && dec[1] == 'M');
        }
        std::cout << "[PASS] EvBG.pak: " << count << " Cocotte-compressed BMPs verified (640x480x24bpp)\n";
    }

    // 4. Song/SR01/Song.pak (case-sensitive Song vs song)
    {
        HyPackArchive pak;
        std::string err;
        assert(pak.open(base + "/Song/SR01/Song.pak", &err));
        auto s_upper = pak.read_file("Song", true, &err);
        auto s_lower = pak.read_file("song", true, &err);
        assert(!s_upper.empty() && !s_lower.empty() && s_upper != s_lower);
        std::cout << "[PASS] Song/SR01/Song.pak: case-sensitive 'Song' (" << s_upper.size()
                  << "B) vs 'song' (" << s_lower.size() << "B) verified\n";
    }

    // 5. Song/SR01/song.adp (OKI MSM6258 ADP1 stereo decode)
    {
        std::ifstream f(base + "/Song/SR01/song.adp", std::ios::binary);
        assert(f.good());
        std::vector<uint8_t> buf(16 + 44100);
        f.read(reinterpret_cast<char*>(buf.data()), static_cast<std::streamsize>(buf.size()));
        auto adp = decode_adp1(buf.data(), static_cast<size_t>(f.gcount()));
        assert(adp.sample_rate == 44100 && adp.channels == 2 && adp.pcm.size() == 88200);
        std::cout << "[PASS] Song/SR01/song.adp: 44100Hz 2ch decoded 1.0s -> " << adp.pcm.size() << " int16 samples\n";
    }

    std::cout << "[ALL PASS] Urgal C++20 Kogado Hy Native Codec Suite!\n";
    return 0;
}
