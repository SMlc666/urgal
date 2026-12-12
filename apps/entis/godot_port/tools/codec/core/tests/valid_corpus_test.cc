// SPDX-License-Identifier: GPL-3.0-or-later
#include "entis_fixture.h"
#include "erisan.h"
#include "mei_audio.h"
#include "still_audio.h"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <iostream>

namespace {

using namespace yzk::codec;
using namespace yzk::codec::test_fixture;

struct DeterministicRandom {
    std::uint32_t state = 0xab674d92U;

    std::uint32_t next() noexcept {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        return state;
    }
};

bool collect_pcm(void *state, ByteView pcm) {
    auto &bytes = *static_cast<Bytes *>(state);
    bytes.assign(pcm.data, pcm.data + pcm.size);
    return true;
}

bool check_case(DeterministicRandom &rng, unsigned index) {
    // Only valid streams: the regular context writer produces every input
    // and the media fixture generator creates valid independent PCM chunks.
    const std::size_t size = 1 + (rng.next() & 2047U);
    const unsigned pattern = index % 4;
    Bytes original(size);
    for (std::size_t i = 0; i < size; ++i) {
        switch (pattern) {
            case 0: original[i] = 0; break;
            case 1: original[i] = static_cast<std::uint8_t>(i); break;
            case 2: original[i] = static_cast<std::uint8_t>((i / 32) & 3U); break;
            default: original[i] = static_cast<std::uint8_t>(rng.next()); break;
        }
    }
    const auto stream = encode_native_context(view(original));
    if (!stream) return false;
    Bytes decoded(size);
    if (!decode_erisan_into(view(stream.value), {decoded.data(), decoded.size()}, ErisanMode::native_context)
        || decoded != original)
        return false;

    const std::uint32_t chunks = 1 + rng.next() % 64;
    const std::uint32_t pcm8_channels = index % 3;
    const auto mio = pcm8_channels ? make_mio_pcm8(pcm8_channels, chunks) : make_mio(chunks);
    const auto mei = make_mei(chunks, pcm8_channels);
    Bytes expected, mio_pcm, mei_pcm;
    if (pcm8_channels) {
        expected.reserve(4 * chunks * pcm8_channels);
        for (std::uint32_t chunk = 0; chunk < chunks; ++chunk) {
            for (std::uint32_t sample = 1; sample <= 4; ++sample) {
                for (std::uint32_t channel = 0; channel < pcm8_channels; ++channel) {
                    expected.push_back(static_cast<std::uint8_t>(sample * 96));
                }
            }
        }
    } else {
        expected.resize(8 * chunks, 0);
    }
    const auto audio = decode_mio(view(mio), {collect_pcm, &mio_pcm});
    return audio && audio.value.channels == (pcm8_channels ? pcm8_channels : 1)
        && audio.value.sample_rate == 8000
        && audio.value.bits_per_sample == (pcm8_channels ? 8 : 16)
        && mio_pcm == expected && decode_mei_audio(view(mei), {collect_pcm, &mei_pcm})
        && mei_pcm == expected;
}

} // namespace

int main() {
    DeterministicRandom rng;
    for (unsigned i = 0; i < 128; ++i) {
        if (!check_case(rng, i)) {
            std::cerr << "Valid codec corpus equality failed at case " << i << '\n';
            return EXIT_FAILURE;
        }
    }
    std::cout << "PASS 128 deterministic valid-format ERISA-N, MIO and MEI cases\n";
}
