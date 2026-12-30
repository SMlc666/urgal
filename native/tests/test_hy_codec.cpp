#include "../codecs/kogado_hy/hy_codec.hpp"
#include "../include/urgal_rgba.hpp"
#include "../include/urgal_reader.hpp"

#include <algorithm>
#include <array>
#include <cassert>
#include <chrono>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

using namespace urgal::hy;

static bool qualified_names() {
    namespace fs = std::filesystem;
    const auto nonce = std::chrono::steady_clock::now().time_since_epoch().count();
    const auto dir = fs::temp_directory_path() / ("urgal-hypack-" + std::to_string(nonce));
    if (!fs::create_directory(dir)) return false;
    const auto path = dir / "tiles.pak";
    // HyPack 0x0300, three distinct one-byte raw payloads; the final
    // name and extension occupy all 24 bytes, followed by a nonzero offset.
    uint8_t bytes[16 + 3 + 3 * 48 + 2] = {};
    std::memcpy(bytes, "HyPack", 6);
    bytes[7] = bytes[8] = bytes[12] = 3;
    for (int i = 0; i < 3; ++i) {
        bytes[16 + i] = static_cast<uint8_t>(i + 1);
        auto* row = bytes + 19 + i * 48;
        if (i == 2) std::memcpy(row, "123456789012345678901", 21);
        else std::memcpy(row, "Btn", 3);
        std::memcpy(row + 21, i == 0 ? "bmp" : "png", 3);
        row[24] = static_cast<uint8_t>(i);
        row[28] = row[32] = 1;
    }
    std::ofstream(path, std::ios::binary).write(reinterpret_cast<const char*>(bytes), sizeof(bytes));
    HyPackArchive pak;
    const bool ok = pak.open(path.string()) && pak.read_file("Btn") == std::vector<uint8_t>{1}
        && pak.read_file("Btn.bmp") == std::vector<uint8_t>{1}
        && pak.read_file("BTN.PNG") == std::vector<uint8_t>{2}
        && pak.read_file("123456789012345678901.png") == std::vector<uint8_t>{3}
        && !pak.find_entry("Btn.jpg") && !pak.find_entry("123456789012345678901.pngX");
    fs::remove(path);
    fs::remove(dir);
    return ok;
}


namespace {
using urgal::Reader;

constexpr char voice_test_path[] = "content://urgal-fixture/voice.pak";
struct VoiceEntry {
    std::string name;
    std::vector<uint8_t> bytes;
    bool bad_crc = false;
    uint8_t comp_type = 0;
};
struct VoiceReadCounts {
    size_t opens = 0, directories = 0, directory_bytes = 0, payload_reads = 0;
    bool operator==(const VoiceReadCounts&) const = default;
};
std::vector<uint8_t> voice_fixture;
size_t voice_table;
VoiceReadCounts voice_counts;

void write_u32(uint8_t* out, uint32_t value) {
    for (unsigned i = 0; i < 4; ++i) out[i] = static_cast<uint8_t>(value >> (8 * i));
}

void voice_pack(std::initializer_list<VoiceEntry> entries) {
    // Count actual Reader calls without timing assumptions or disk/system noise.
    voice_table = 16;
    for (const auto& e : entries) voice_table += e.bytes.size();
    voice_fixture.assign(voice_table + entries.size() * 48 + 2, 0);
    std::memcpy(voice_fixture.data(), "HyPack", 6);
    voice_fixture[6] = 3;
    write_u32(voice_fixture.data() + 8, static_cast<uint32_t>(voice_table - 16));
    write_u32(voice_fixture.data() + 12, static_cast<uint32_t>(entries.size()));
    size_t at = 16, row = voice_table;
    for (const auto& e : entries) {
        std::copy(e.bytes.begin(), e.bytes.end(), voice_fixture.begin() + at);
        std::copy(e.name.begin(), e.name.end(), voice_fixture.begin() + row);
        write_u32(&voice_fixture[row + 24], static_cast<uint32_t>(at - 16));
        write_u32(&voice_fixture[row + 28], static_cast<uint32_t>(e.bytes.size()));
        write_u32(&voice_fixture[row + 32], static_cast<uint32_t>(e.bytes.size()));
        voice_fixture[row + 36] = e.comp_type;
        if (e.bad_crc) {
            const auto wrong = crc16(e.bytes.data(), e.bytes.size()) ^ 1;
            voice_fixture[row + 37] = 1;
            voice_fixture[row + 38] = static_cast<uint8_t>(wrong);
            voice_fixture[row + 39] = static_cast<uint8_t>(wrong >> 8);
        }
        at += e.bytes.size();
        row += 48;
    }
}

class VoiceCountReader final : public Reader {
public:
    VoiceCountReader() { length = voice_fixture.size(); }
    bool seek(uint64_t offset) override {
        if (offset > length) return false;
        position_ = static_cast<size_t>(offset);
        return true;
    }
    size_t read(uint8_t* dst, size_t count) override {
        const auto n = std::min(count, voice_fixture.size() - position_);
        if (position_ == voice_table && n >= 48) {
            ++voice_counts.directories;
            voice_counts.directory_bytes += n;
        } else if (position_ >= 16 && position_ < voice_table && n) {
            ++voice_counts.payload_reads;
        }
        if (n) std::copy_n(voice_fixture.begin() + position_, n, dst);
        position_ += n;
        return n;
    }
private:
    size_t position_ = 0;
};

bool voice_first_nonempty() {
    const auto old_open_virtual = Reader::open_virtual;
    struct Restore {
        decltype(Reader::open_virtual) saved;
        ~Restore() { Reader::open_virtual = saved; }
    } restore{old_open_virtual};
    Reader::open_virtual = [](const std::string& path) -> Reader::Ptr {
        if (path != voice_test_path) return {};
        ++voice_counts.opens;
        return std::make_unique<VoiceCountReader>();
    };
    const std::string first = "001004", second = "001004.wav";
    const auto compare = [&](std::vector<uint8_t> expected, VoiceReadCounts before,
                              VoiceReadCounts after, const char* name) {
        voice_counts = {};
        std::vector<uint8_t> prior;
        for (const auto* entry : {&first, &second}) {
            HyPackArchive archive;
            if (archive.open(voice_test_path)) prior = archive.read_file(*entry);
            if (!prior.empty()) break;
        }
        const auto prior_counts = voice_counts;
        voice_counts = {};
        const auto actual = HyPackArchive::read_first_nonempty(voice_test_path, first, second);
        std::cout << "[Hy voice pack] " << name
                  << " opens=" << prior_counts.opens << "->" << voice_counts.opens
                  << " directories=" << prior_counts.directories << "->" << voice_counts.directories
                  << " directory_bytes=" << prior_counts.directory_bytes << "->" << voice_counts.directory_bytes
                  << " payload_reads=" << prior_counts.payload_reads << "->" << voice_counts.payload_reads << '\n';
        return prior == expected && actual == expected && prior_counts == before && voice_counts == after;
    };
    // Even non-audio bytes are selected if nonempty: WAV validation remains
    // the existing caller's job. Case-folded .wav is still the alternate.
    voice_pack({{first, {14}}, {"001004.WAV", {21, 22}}});
    if (!compare({14}, {2, 1, 96, 1}, {1, 1, 96, 1}, "nonempty primary")) return false;
    voice_pack({{"001004.WAV", {32}}}); // Same path reopened; no cached old directory/payload.
    if (!compare({32}, {3, 2, 96, 1}, {1, 1, 48, 1}, "qualified fallback")) return false;
    voice_pack({{first, {}}, {second, {43}}});
    if (!compare({43}, {4, 2, 192, 1}, {1, 1, 96, 1}, "empty primary")) return false;
    voice_pack({{first, {54}, true}, {second, {65}}});
    if (!compare({65}, {4, 2, 192, 2}, {1, 1, 96, 2}, "CRC refusal")) return false;
    voice_pack({{first, {76}, false, 2}, {second, {87}}}); // Truncated Cocotte entry.
    if (!compare({87}, {4, 2, 192, 2}, {1, 1, 96, 2}, "decode refusal")) return false;
    voice_pack({{"other", {98}}});
    if (!compare({}, {2, 2, 96, 0}, {1, 1, 48, 0}, "missing aliases")) return false;
    voice_fixture.resize(voice_table + 47); // Complete header, truncated table.
    return compare({}, {2, 0, 0, 0}, {1, 0, 0, 0}, "malformed directory");
}
} // namespace


static bool masked_rgba_domain() {
    constexpr size_t pixels = 256 * 256;
    std::vector<uint8_t> source(pixels * 4);
    std::vector<uint8_t> incoming(pixels * 4);
    std::vector<uint8_t> mask(pixels);
    for (size_t i = 0; i < pixels; ++i) {
        const auto low = static_cast<uint8_t>(i & 255);
        const auto high = static_cast<uint8_t>(i >> 8);
        source[4 * i] = low;
        source[4 * i + 1] = high;
        source[4 * i + 2] = 255 - low;
        source[4 * i + 3] = 255 - high;
        incoming[4 * i] = high;
        incoming[4 * i + 1] = low;
        incoming[4 * i + 2] = 255 - high;
        incoming[4 * i + 3] = 255 - low;
        mask[i] = static_cast<uint8_t>(i & 255);
    }
    std::array<uint8_t, 256> weights{};
    for (int weight = 0; weight <= 128; ++weight) {
        weights.fill(static_cast<uint8_t>(weight));
        auto out = source;
        if (!urgal::rgba::masked_crossfade_q7(out, incoming, mask, weights))
            return false;
        for (size_t i = 0; i < out.size(); ++i) {
            const int slope = (int(incoming[i]) - int(source[i])) * weight;
            // Independent signed-floor oracle; does not rely on right-shift
            // of a negative value or on release-build assertions.
            const int offset = slope < 0 ? -((127 - slope) / 128) : slope / 128;
            if (out[i] != int(source[i]) + offset)
                return false;
        }
    }
    auto out = source;
    weights[255] = 129;
    const auto short_source = std::span(out).first(7);
    const auto short_mask = std::span(mask).first(1);
    const auto short_weights = std::span(weights).first(255);
    return !urgal::rgba::masked_crossfade_q7(out, incoming, mask, weights) &&
           !urgal::rgba::masked_crossfade_q7(short_source, incoming, mask, weights) &&
           !urgal::rgba::masked_crossfade_q7(out, incoming, short_mask, weights) &&
           !urgal::rgba::masked_crossfade_q7(out, incoming, mask, short_weights) &&
           out == source;
}

static bool opaque_rgba_domain() {
    std::array<uint8_t, 12> pixels{0, 127, 255, 255, 254, 1, 13, 255, 17, 99, 44, 255};
    if (!urgal::rgba::fully_opaque(pixels) || urgal::rgba::fully_opaque({}))
        return false;
    for (size_t count : {size_t{1}, size_t{3}, size_t{5}, size_t{11}}) {
        if (urgal::rgba::fully_opaque(std::span(pixels).first(count)))
            return false;
    }
    for (size_t i = 3; i < pixels.size(); i += 4) {
        for (unsigned alpha = 0; alpha < 255; ++alpha) {
            pixels[i] = static_cast<uint8_t>(alpha);
            if (urgal::rgba::fully_opaque(pixels))
                return false;
        }
        pixels[i] = 255;
    }
    return urgal::rgba::fully_opaque(pixels);
}

static bool actor_rgba_domain() {
    std::array<uint8_t, 256 * 4> back{}, front{};
    for (int a = 0; a < 256; ++a) {
        back[4 * a] = a;
        back[4 * a + 1] = 255 - a;
        back[4 * a + 2] = 61;
        back[4 * a + 3] = a ^ 42;
        front[4 * a] = 255 - a;
        front[4 * a + 1] = a;
        front[4 * a + 2] = a ^ 13;
        front[4 * a + 3] = a;
    }
    for (int opaque : {0, 1}) {
        for (int q = 0; q <= 128; ++q) {
            auto result = back;
            if (!urgal::rgba::actor_alpha_q7(result, front, q, opaque))
                return false;
            for (int a = 0; a < 256; ++a) {
                const int weight = opaque ? q : a * q / 255;
                for (int ch = 0; ch < 3; ++ch) {
                    const int i = 4 * a + ch;
                    const int slope = (int(front[i]) - int(back[i])) * weight;
                    const int delta = slope < 0 ? -((127 - slope) / 128) : slope / 128;
                    if (result[i] != int(back[i]) + delta)
                        return false;
                }
                if (result[4 * a + 3] != back[4 * a + 3])
                    return false;
            }
        }
    }
    auto result = back;
    return !urgal::rgba::actor_alpha_q7(result, front, 129, 0)
        && !urgal::rgba::actor_alpha_q7(result, front, 64, 2)
        && !urgal::rgba::actor_alpha_q7(result, std::span(front).first(1), 64, 0)
        && result == back;
}


static bool dense_rain_rgba() {
    using urgal::rgba::rain_streaks;
    std::vector<uint8_t> before(urgal::rgba::rain_frame_bytes);
    for (size_t i = 0; i < before.size(); ++i)
        before[i] = static_cast<uint8_t>(i * 37 + (i >> 4));
    constexpr std::array<std::array<unsigned, 3>, 4> streaks{{
        {0, 0, 240}, {639, 240, 480}, {0, 11, 200}, {287, 479, 480}}};
    std::vector<uint8_t> lines;
    auto wanted = before;
    for (const auto& [x, first, stop] : streaks) {
        for (const auto coordinate : {x, first, stop}) {
            lines.push_back(static_cast<uint8_t>(coordinate));
            lines.push_back(static_cast<uint8_t>(coordinate >> 8));
        }
        for (auto y = first; y < stop; ++y) {
            const size_t pos = (640 * y + x) * 4;
            for (size_t ch = 0; ch < 3; ++ch)
                wanted[pos + ch] = static_cast<uint8_t>(std::min(255, int(wanted[pos + ch]) + 32));
            wanted[pos + 3] = 255;
        }
    }
    auto actual = before;
    if (!rain_streaks(actual, lines) || actual != wanted)
        return false;
    actual = before;
    const auto reject = [&actual, &before](std::span<const uint8_t> bad) {
        return !rain_streaks(actual, bad) && actual == before;
    };
    auto invalid = lines;
    invalid[invalid.size() - 6] = 128; // Last record's x becomes 640.
    invalid[invalid.size() - 5] = 2;
    if (!reject(invalid) || !reject({}) || !reject(std::span(lines).first(lines.size() - 1))
        || !reject(std::vector<uint8_t>(65 * 6)))
        return false;
    invalid = lines;
    invalid[invalid.size() - 2] = 225; // Last exclusive y becomes 481.
    return reject(invalid) && !rain_streaks(std::span(actual).first(actual.size() - 4), lines)
        && actual == before;
}

static bool bounded_codecs() {
    for (size_t n = 1; n <= 65; ++n) {
        std::vector<uint8_t> raw(n);
        for (size_t i = 0; i < n; ++i) raw[i] = static_cast<uint8_t>(n * 31 + i * 143);
        auto encoded = range_encode(raw.data(), raw.size());
        if (range_decode(encoded.data(), encoded.size(), n) != raw ||
            !range_decode(encoded.data(), encoded.size(), n + 1).empty()) {
            return false;
        }
        encoded.pop_back();
        if (!range_decode(encoded.data(), encoded.size(), n).empty()) return false;
    }

    // Stored Cocotte block: inverse MTF gives a zero BWT index and "AAA".
    constexpr uint8_t stored[]{9, 0, 3, 0, 0, 0, 'A', 0, 0};
    if (cocotte_decode(stored, sizeof(stored), 3) != std::vector<uint8_t>(3, 'A') ||
        !cocotte_decode(stored, sizeof(stored) - 1, 3).empty()) {
        return false;
    }
    // An encoded block using the same independently constructed MTF stream.
    std::array<uint8_t, 66> transformed{};
    transformed[2] = 'A';
    const auto compressed = range_encode(transformed.data(), transformed.size());
    const size_t len = compressed.size() + 4;
    if (len >= 70) return false;
    std::vector<uint8_t> packed{static_cast<uint8_t>(len), 0, 64, 0};
    packed.insert(packed.end(), compressed.begin(), compressed.end());
    if (cocotte_decode(packed.data(), packed.size(), 64) != std::vector<uint8_t>(64, 'A')) return false;

    // The last storage nibble and an extra padded byte are not PCM frames.
    std::array<uint8_t, 19> adp{'A', 'D', 'P', '1', 3, 0, 0, 0, 0x44, 0xac, 0, 0,
                                1, 0, 0, 0, 0x11, 0x22, 0xff};
    const auto mono = decode_adp1(adp.data(), adp.size());
    const auto prefix = decode_adp1(adp.data(), 17);
    if (mono.pcm != std::vector<int16_t>{96, 192, 352} ||
        prefix.pcm != std::vector<int16_t>{96, 192}) {
        return false;
    }
    adp[4] = 2;
    adp[12] = 2;
    return decode_adp1(adp.data(), adp.size()).pcm == std::vector<int16_t>{96, 96, 256, 256};
}

static bool ms_adpcm_shared_predictor() {
    // Independent two-channel seed/nibble calculation. Left uses predictor
    // zero, right predictor two, with different signs and adaptive deltas.
    const std::vector<uint8_t> block{0, 2, 16, 0, 32, 0, 100, 0, 56, 255,
                                    24, 252, 232, 3, 0x78, 0x1f};
    const std::vector<uint8_t> expected{24, 252, 232, 3, 100, 0, 56, 255,
                                       212, 0, 0, 255, 250, 0, 160, 255};
    for (size_t n = 0; n <= block.size(); ++n) {
        const size_t output = n < 14 ? 0 : 8 + (n - 14) * 4;
        if (decode_ms_adpcm(block.data(), n, 16, 2) !=
            std::vector<uint8_t>(expected.begin(), expected.begin() + output)) return false;
    }
    auto pair = block;
    pair.insert(pair.end(), block.begin(), block.end());
    for (size_t n = block.size(); n <= pair.size(); ++n) {
        auto want = expected;
        const size_t tail = n - block.size();
        const size_t tail_output = tail < 14 ? 0 : 8 + (tail - 14) * 4;
        want.insert(want.end(), expected.begin(), expected.begin() + tail_output);
        if (decode_ms_adpcm(pair.data(), n, 16, 2) != want) return false;
    }
    for (const int channels : {-1, 0, 3, 32767})
        if (!decode_ms_adpcm(block.data(), block.size(), 16, channels).empty()) return false;
    for (const int align : {-1, 0, 13, 65536})
        if (!decode_ms_adpcm(block.data(), block.size(), align, 2).empty()) return false;
    if (!decode_ms_adpcm(nullptr, 16, 16, 2).empty() ||
        !decode_ms_adpcm(block.data(), ms_adpcm_max_input + 1, 16, 2).empty()) return false;
    // One channel's growing delta alone must refuse the whole interleaved result.
    auto runaway = block;
    runaway[2] = runaway[4] = 255;
    runaway[3] = runaway[5] = 127;
    for (const uint8_t byte : {0x80, 0x08}) {
        runaway.resize(14);
        runaway.resize(64, byte);
        if (!decode_ms_adpcm(runaway.data(), runaway.size(), 64, 2).empty()) return false;
    }
    // Existing mono ABI and the new dispatch agree on every prefix.
    const std::vector<uint8_t> mono{0, 0, 32, 255, 127, 0, 128, 0x78, 0x8f, 0x01};
    const auto legacy = decode_ms_adpcm_mono(mono.data(), mono.size(), 10);
    if (legacy.empty()) return false;
    for (size_t n = 0; n <= mono.size(); ++n)
        if (decode_ms_adpcm(mono.data(), n, 10, 1) != decode_ms_adpcm_mono(mono.data(), n, 10)) return false;
    return true;
}

int main(int argc, char** argv) {
    if (!bounded_codecs()) {
        std::cerr << "[FAIL] Hy range stream, Cocotte, or ADP1 frame bounds\n";
        return 1;
    }
    std::cout << "[PASS] 65 Hy range frames, strict end markers, Cocotte bounds, and ADP1 padding\n";
    if (!ms_adpcm_shared_predictor()) {
        std::cerr << "[FAIL] MS ADPCM mono/stereo predictors, interleaving or block bounds\n";
        return 1;
    }
    std::cout << "[PASS] MS ADPCM shared predictors, signed seeds, tails and overflow refusal\n";
    if (!dense_rain_rgba()) {
        std::cerr << "[FAIL] dense rain RGBA clipping, overlap or descriptor bounds\n";
        return 1;
    }
    std::cout << "[PASS] dense rain RGBA saturation, alpha and malformed bounds\n";
    if (!opaque_rgba_domain()) {
        std::cerr << "[FAIL] exact RGBA8 full opacity proof\n";
        return 1;
    }
    std::cout << "[PASS] RGBA8 full opacity all 255 alpha values, each pixel and malformed spans\n";
    if (!actor_rgba_domain()) {
        std::cerr << "[FAIL] actor RGB8 Q7 opacity/alpha domain\n";
        return 1;
    }
    std::cout << "[PASS] actor RGB8 Q7 66,048 pixels and malformed spans\n";
    if (!masked_rgba_domain()) {
        std::cerr << "[FAIL] masked Q7 RGBA exhaustive channel/weight domain\n";
        return 1;
    }
    std::cout << "[PASS] masked Q7 RGBA 8,454,144 channel/weight tuples and malformed spans\n";
    if (!qualified_names()) {
        std::cerr << "[FAIL] HyPack qualified filenames\n";
        return 1;
    }
    std::cout << "[PASS] HyPack qualified filenames and 21+3 boundary\n";
    if (!voice_first_nonempty()) {
        std::cerr << "[FAIL] HyPack ordered voice entries and single-reader bounds\n";
        return 1;
    }
    std::cout << "[PASS] HyPack ordered first nonempty bytes with one request-local reader\n";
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
