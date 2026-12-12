#ifndef URGAL_CODEC_API_H
#define URGAL_CODEC_API_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Urgal C ABI (Layer 1 — Native Codec Bus)
 * All engine codecs register into this unified, zero-dependency C/C++20 ABI.
 */
uint16_t urgal_hy_crc16(const uint8_t* data, size_t len, uint16_t init);
size_t urgal_hy_cocotte_decode(const uint8_t* src, size_t src_len, uint8_t* dst, size_t expected_size);
size_t urgal_hy_mariel_decode(const uint8_t* src, size_t src_len, uint8_t* dst, size_t expected_size);
void urgal_hy_not_coding(const uint8_t* src, size_t len, uint8_t* dst);

#ifdef __cplusplus
}
#endif

#endif // URGAL_CODEC_API_H
