// SPDX-License-Identifier: GPL-3.0-or-later
// Test-only replacement of the geometry selector in the SDK *encoder*.
// The independent SDK decoder remains unchanged.
#define WIN32_LEAN_AND_MEAN
#define _DISABLE_ESL_NEW
#include <windows.h>
#include <xerisa.h>

void ERISAEncoder::CalcImageSizeInBlocks(DWORD transform) {
    m_eihInfo.fdwTransformation = transform;
    const auto width = static_cast<unsigned>(m_eihInfo.nImageWidth);
    const auto height = m_eihInfo.nImageHeight < 0
        ? 0u - static_cast<unsigned>(m_eihInfo.nImageHeight)
        : static_cast<unsigned>(m_eihInfo.nImageHeight);
    const auto tile = m_nBlockSize * 2;
    m_nWidthBlocks = (width + tile - 1) / tile;
    m_nHeightBlocks = (height + tile - 1) / tile;
    if (transform == CVTYPE_LOT_ERI) {
        ++m_nWidthBlocks;
        ++m_nHeightBlocks;
        if (m_eihInfo.dwSamplingFlags == ERISF_YUV_4_4_4)
            m_nBlocksetCount = m_nChannelCount * 4;
    }
}
