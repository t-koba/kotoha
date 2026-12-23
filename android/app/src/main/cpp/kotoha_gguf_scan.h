#ifndef KOTOHA_GGUF_SCAN_H
#define KOTOHA_GGUF_SCAN_H

// Bounded scan of a GGUF header for embedded NUL bytes.
//
// llama.cpp stores metadata keys/values and tensor names as std::string, so a
// NUL inside one of those fields truncates what the runtime sees while the
// surrounding structure keeps parsing. This scan reads only the header (never
// tensor data), reports a NUL in any metadata string or tensor name, and
// treats anything it does not fully understand as inconclusive so the normal
// GGUF validation still decides those cases. The descriptor's file offset is
// neither used nor changed.

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <unistd.h>

namespace kotoha {

enum class GgufScanOutcome {
    clean,
    nul_found,
    inconclusive,
};

namespace detail {

class Reader {
public:
    Reader(int descriptor, uint64_t limit)
        : descriptor_(descriptor), limit_(limit) {}

    uint64_t offset() const { return offset_; }
    uint64_t limit() const { return limit_; }

    bool read(void *out, size_t count) {
        if (count > limit_ - offset_) return false;
        auto *bytes = static_cast<uint8_t *>(out);
        size_t done = 0;
        while (done < count) {
            const ssize_t got = pread(descriptor_, bytes + done, count - done,
                                     static_cast<off_t>(offset_ + done));
            if (got <= 0) return false;
            done += static_cast<size_t>(got);
        }
        offset_ += count;
        return true;
    }

    bool skip(uint64_t count) {
        if (count > limit_ - offset_) return false;
        offset_ += count;
        return true;
    }

    template <typename Number>
    bool read_number(Number &value) {
        uint8_t bytes[sizeof(Number)];
        if (!read(bytes, sizeof(bytes))) return false;
        uint64_t assembled = 0;
        for (size_t index = 0; index < sizeof(Number); ++index) {
            assembled |= static_cast<uint64_t>(bytes[index]) << (8 * index);
        }
        value = static_cast<Number>(assembled);
        return true;
    }

    // Consumes a length-prefixed string and reports any NUL inside it.
    bool read_string(bool &has_nul) {
        uint64_t length = 0;
        if (!read_number(length) || length > limit_ - offset_) return false;
        char buffer[4096];
        while (length != 0) {
            const size_t step = static_cast<size_t>(
                std::min<uint64_t>(length, sizeof(buffer)));
            if (!read(buffer, step)) return false;
            if (memchr(buffer, 0, step) != nullptr) {
                has_nul = true;
                return true;  // Callers reject at once; do not read the rest.
            }
            length -= step;
        }
        return true;
    }

    bool read_value(uint32_t type, bool &has_nul) {
        switch (type) {
            case 0:  // UINT8
            case 1:  // INT8
            case 7:  // BOOL
                return skip(1);
            case 2:  // UINT16
            case 3:  // INT16
                return skip(2);
            case 4:  // UINT32
            case 5:  // INT32
            case 6:  // FLOAT32
                return skip(4);
            case 10:  // UINT64
            case 11:  // INT64
            case 12:  // FLOAT64
                return skip(8);
            case 8:  // STRING
                return read_string(has_nul);
            case 9: {  // ARRAY
                uint32_t element = 0;
                uint64_t count = 0;
                if (!read_number(element) || element == 9 ||
                    !read_number(count)) {
                    return false;
                }
                if (element == 8) {
                    for (uint64_t index = 0; index < count; ++index) {
                        if (!read_string(has_nul)) return false;
                    }
                    return true;
                }
                uint64_t element_bytes = 0;
                switch (element) {
                    case 0:
                    case 1:
                    case 7:
                        element_bytes = 1;
                        break;
                    case 2:
                    case 3:
                        element_bytes = 2;
                        break;
                    case 4:
                    case 5:
                    case 6:
                        element_bytes = 4;
                        break;
                    case 10:
                    case 11:
                    case 12:
                        element_bytes = 8;
                        break;
                    default:
                        return false;
                }
                if (count > (limit_ - offset_) / element_bytes) return false;
                return skip(count * element_bytes);
            }
            default:
                return false;
        }
    }

private:
    int descriptor_;
    uint64_t limit_;
    uint64_t offset_ = 0;
};

}  // namespace detail

// Scans the complete GGUF header (metadata and tensor info) on `descriptor`,
// bounded only by `file_size`. An arbitrary smaller bound would let padding
// hide a later NUL from the scan, so there is none.
inline GgufScanOutcome scan_gguf_header(int descriptor, uint64_t file_size) {
    if (descriptor < 0 || file_size < 8) return GgufScanOutcome::inconclusive;
    detail::Reader reader(descriptor, file_size);
    char magic[4];
    if (!reader.read(magic, sizeof(magic)) || memcmp(magic, "GGUF", 4) != 0) {
        return GgufScanOutcome::inconclusive;
    }
    uint32_t version = 0;
    if (!reader.read_number(version) || version < 2 || version > 3) {
        return GgufScanOutcome::inconclusive;
    }
    uint64_t tensor_count = 0;
    uint64_t metadata_count = 0;
    if (!reader.read_number(tensor_count) ||
        !reader.read_number(metadata_count)) {
        return GgufScanOutcome::inconclusive;
    }
    bool has_nul = false;
    for (uint64_t index = 0; index < metadata_count; ++index) {
        if (!reader.read_string(has_nul)) return GgufScanOutcome::inconclusive;
        if (has_nul) return GgufScanOutcome::nul_found;
        uint32_t type = 0;
        if (!reader.read_number(type) || !reader.read_value(type, has_nul)) {
            return GgufScanOutcome::inconclusive;
        }
        if (has_nul) return GgufScanOutcome::nul_found;
    }
    for (uint64_t index = 0; index < tensor_count; ++index) {
        if (!reader.read_string(has_nul)) return GgufScanOutcome::inconclusive;
        if (has_nul) return GgufScanOutcome::nul_found;
        uint32_t dimensions = 0;
        if (!reader.read_number(dimensions) ||
            dimensions > (reader.limit() - reader.offset()) / 8) {
            return GgufScanOutcome::inconclusive;
        }
        for (uint32_t dimension = 0; dimension < dimensions; ++dimension) {
            uint64_t size = 0;
            if (!reader.read_number(size)) {
                return GgufScanOutcome::inconclusive;
            }
        }
        uint32_t type = 0;
        uint64_t tensor_offset = 0;
        if (!reader.read_number(type) ||
            !reader.read_number(tensor_offset)) {
            return GgufScanOutcome::inconclusive;
        }
    }
    return GgufScanOutcome::clean;
}

}  // namespace kotoha

#endif  // KOTOHA_GGUF_SCAN_H
