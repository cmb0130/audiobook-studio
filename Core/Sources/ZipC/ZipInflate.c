#include "ZipInflate.h"

#include <string.h>
#include <zlib.h>

int abs_zip_inflate_raw(const uint8_t *src, size_t src_len,
                         uint8_t *dst, size_t dst_cap,
                         size_t *out_len) {
    z_stream stream;
    int status;

    if (out_len == NULL || (src_len > 0 && src == NULL) || (dst_cap > 0 && dst == NULL)) {
        return Z_STREAM_ERROR;
    }

    memset(&stream, 0, sizeof(stream));
    status = inflateInit2(&stream, -MAX_WBITS);
    if (status != Z_OK) {
        return status;
    }

    *out_len = 0;
    stream.next_in = (Bytef *)src;
    stream.next_out = dst;

    for (;;) {
        if (stream.avail_in == 0) {
            if (stream.total_in > src_len) {
                inflateEnd(&stream);
                return Z_DATA_ERROR;
            }
            size_t remaining = src_len - stream.total_in;
            stream.avail_in = (uInt)(remaining > (1u << 20) ? (1u << 20) : remaining);
        }
        if (stream.avail_out == 0) {
            if (stream.total_out > dst_cap) {
                inflateEnd(&stream);
                return Z_BUF_ERROR;
            }
            size_t remaining = dst_cap - stream.total_out;
            if (remaining == 0) {
                inflateEnd(&stream);
                return Z_BUF_ERROR;
            }
            stream.avail_out = (uInt)(remaining > (1u << 20) ? (1u << 20) : remaining);
        }

        uLong inBefore = stream.total_in;
        uLong outBefore = stream.total_out;
        status = inflate(&stream, Z_NO_FLUSH);
        if (status == Z_STREAM_END) {
            break;
        }
        if (status != Z_OK) {
            inflateEnd(&stream);
            return status;
        }
        if (stream.total_in == inBefore && stream.total_out == outBefore) {
            inflateEnd(&stream);
            return Z_BUF_ERROR;
        }
    }

    *out_len = stream.total_out;
    inflateEnd(&stream);
    return Z_OK;
}

uint32_t abs_crc32(uint32_t seed, const uint8_t *src, size_t len) {
    uLong crc = seed;
    if (src == NULL && len > 0) {
        return seed;
    }
    while (len > 0) {
        uInt chunk = len > (1u << 20) ? (1u << 20) : (uInt)len;
        crc = crc32(crc, src, chunk);
        src += chunk;
        len -= chunk;
    }
    return (uint32_t)crc;
}
