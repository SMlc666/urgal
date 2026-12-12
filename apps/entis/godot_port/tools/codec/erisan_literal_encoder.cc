// SPDX-License-Identifier: GPL-3.0-or-later
// Context selection mirrors rr's GPL-3.0-or-later arc_unpacker
// ErisaNDecoder (pinned by codec_build_sources.sh). The interval writer
// below is an inverse of the decoder; it does not encode LZ phrases.
#include "erisan_literal_encoder.h"
#include "dec/entis/common/prob_model.h"

#include <array>
#include <stdexcept>

namespace yzk {
namespace {
using namespace au::dec::entis::common;
constexpr std::array<int, 4> shifts{1, 3, 4, 5};
constexpr std::array<int, 4> thresholds{1, 8, 16, 32};
constexpr size_t max_models = 0x800;

struct Step {
    uint16_t lower;
    uint8_t shift;
    uint16_t bits = 0;
};

class Writer {
    ProbModel base;
    ProbModel phrase_index;
    // The allocated models have stable addresses throughout the encoding.
    std::vector<ProbModel> models;
    std::array<uint8_t, 4> history{};
    std::vector<Step> steps;
    uint32_t range = 0xffff;

    void emit(ProbModel &model, int index) {
        if (index < 0 || static_cast<uint32_t>(index) >= model.symbol_sorts)
            throw std::logic_error("ERISA-N model is missing a symbol");
        uint32_t cumulative = 0;
        for (int i = 0; i < index; ++i)
            cumulative += model.sym_table[i].occurrences;
        const uint32_t total = model.total_count;
        const auto lower = static_cast<uint16_t>((range * cumulative + total - 1) / total);
        range = range * model.sym_table[index].occurrences / total;
        if (!range)
            throw std::logic_error("ERISA-N encoding interval collapsed");
        uint8_t shift = 0;
        while (range < 0x8000) {
            range <<= 1;
            ++shift;
        }
        steps.push_back({lower, shift, 0});
        model.increase_symbol(static_cast<size_t>(index));
    }

    ProbModel &context(size_t &degree) {
        ProbModel *model = &base;
        for (degree = 0; degree < shifts.size(); ++degree) {
            const auto index = model->sub_model[history[degree] >> shifts[degree]].symbol;
            if (index < 0)
                break;
            model = &models.at(index);
        }
        return *model;
    }

    void learn(ProbModel &previous, size_t degree, uint8_t symbol) {
        if (models.size() == max_models || degree == shifts.size())
            return;
        auto &seen = previous.sub_model[symbol >> shifts[degree]].occurrences;
        if (++seen < thresholds[degree])
            return;
        size_t new_degree;
        ProbModel &outer = context(new_degree);
        if (new_degree > degree)
            return;
        auto &edge = outer.sub_model[history[new_degree] >> shifts[new_degree]].symbol;
        edge = static_cast<int16_t>(models.size());
        auto &child = models.emplace_back();
        uint32_t entries = 0;
        child.total_count = 1;
        for (uint32_t i = 0; i < previous.symbol_sorts; ++i) {
            const auto old = previous.sym_table[i];
            const auto reduced = static_cast<uint16_t>(old.occurrences >> 4);
            if (reduced && old.symbol != prob_escape_code) {
                child.sym_table[entries++] = {reduced, old.symbol};
                child.total_count += reduced;
            }
        }
        child.sym_table[entries++] = {1, prob_escape_code};
        child.symbol_sorts = entries;
    }

    void literal(uint8_t symbol) {
        size_t degree;
        auto &model = context(degree);
        const int index = model.find_symbol(symbol);
        if (index < 0) {
            emit(model, model.find_symbol(prob_escape_code));
            emit(base, base.find_symbol(symbol));
            model.add_symbol(symbol);
        } else {
            emit(model, index);
        }
        for (size_t i = history.size() - 1; i > 0; --i)
            history[i] = history[i - 1];
        history[0] = symbol;
        learn(model, degree, symbol);
    }

public:
    std::vector<uint8_t> run(const uint8_t *data, size_t size) {
        models.reserve(max_models);
        steps.reserve(size * 2 + 3);
        for (size_t i = 0; i < size; ++i)
            literal(data[i]);
        size_t degree;
        auto &model = context(degree);
        emit(model, model.find_symbol(prob_escape_code));
        if (&model != &base)
            emit(base, base.find_symbol(prob_escape_code));
        emit(phrase_index, phrase_index.find_symbol(prob_escape_code));

        // With final residual zero, invert each renormalization backwards:
        // its low shift bits are the bits consumed from the input stream.
        // The remaining high bits give the prior residual above the lower
        // bound. No carry propagation or arbitrary precision is needed.
        uint32_t code = 0;
        for (auto it = steps.rbegin(); it != steps.rend(); ++it) {
            it->bits = static_cast<uint16_t>(code & ((1u << it->shift) - 1));
            code = it->lower + (code >> it->shift);
        }
        if (code >= 0xffff)
            throw std::logic_error("ERISA-N initial residual is invalid");
        std::vector<uint8_t> result{0, 0, static_cast<uint8_t>(code >> 8), static_cast<uint8_t>(code)};
        unsigned tail = 0;
        for (const auto &step : steps) {
            for (unsigned n = step.shift; n > 0; --n) {
                if (tail == 0)
                    result.push_back(0);
                result.back() |= ((step.bits >> (n - 1)) & 1u) << (7 - tail);
                tail = (tail + 1) & 7u;
            }
        }
        // Padding for word-buffered readers; native contexts have no NOA XOR footer.
        result.resize((result.size() + 3u) & ~size_t(3u), 0);
        result.insert(result.end(), 4, 0);
        return result;
    }
};
}

std::vector<uint8_t> encode_erisan_literals(const uint8_t *data, size_t size) {
    if (!data || size == 0 || size > kMaxNativeContextRawBytes)
        throw std::invalid_argument("native context payload is outside the writer limit");
    return Writer().run(data, size);
}
}
