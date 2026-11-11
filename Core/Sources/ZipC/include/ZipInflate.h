#ifndef ZIP_INFLATE_H
#define ZIP_INFLATE_H

#include <stddef.h>
#include <stdint.h>

/// Inflate a raw DEFLATE stream (ZIP method 8). Returns 0 on success.
int abs_zip_inflate_raw(const uint8_t *src, size_t src_len,
                         uint8_t *dst, size_t dst_cap,
                         size_t *out_len);

/// Standard CRC-32 used by ZIP. `seed` is 0 for a fresh checksum.
uint32_t abs_crc32(uint32_t seed, const uint8_t *src, size_t len);

#endif
