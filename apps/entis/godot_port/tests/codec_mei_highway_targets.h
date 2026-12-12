// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "../tools/codec/mei_byte_hwy.h"

#include <iostream>
#include <string_view>

#if defined(YZK_CODEC_USE_HIGHWAY) && !defined(YZK_CODEC_PORTABLE_MATH_TEST)
#include "hwy/targets.h"
#endif

namespace mei_highway_test {

template <class Test>
bool each_target(Test test) {
#if defined(YZK_CODEC_USE_HIGHWAY) && !defined(YZK_CODEC_PORTABLE_MATH_TEST)
    const auto targets = hwy::SupportedAndGeneratedTargets();
    if (targets.empty())
        return false;
    for (const auto target : targets) {
        hwy::SetSupportedTargetsForTest(target);
        const auto *name = yzk::mei_byte_simd::backend_name();
        std::cout << "MEI byte backend: " << name << '\n';
        if (std::string_view(name) != hwy::TargetName(target) || !test()) {
            hwy::SetSupportedTargetsForTest(0);
            return false;
        }
    }
    hwy::SetSupportedTargetsForTest(0);
    return true;
#else
    std::cout << "MEI byte backend: " << yzk::mei_byte_simd::backend_name() << '\n';
    return test();
#endif
}

} // namespace mei_highway_test
