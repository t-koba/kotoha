// SHA-256 (FIPS 180-4) used for weight byte verification.
//
// The block transform is selected once per process: a hardware
// transform (x86 SHA extensions or ARMv8 crypto extensions) is used
// only when the CPU reports the feature and the transform reproduces
// the scalar result on a known-answer block; otherwise the scalar
// transform runs. Verification semantics are identical either way.
#pragma once

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <string>

namespace kotoha_sha256_detail {

inline constexpr uint32_t kRoundConstants[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b,
    0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01,
    0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7,
    0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152,
    0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
    0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819,
    0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08,
    0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f,
    0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};

inline uint32_t rotate_right(uint32_t value, uint32_t count) {
    return (value >> count) | (value << (32 - count));
}

inline void transform_scalar(const uint8_t block[64], uint32_t state[8]) {
    uint32_t words[64];
    for (size_t i = 0; i < 16; ++i) {
        words[i] = (static_cast<uint32_t>(block[i * 4]) << 24) |
                   (static_cast<uint32_t>(block[i * 4 + 1]) << 16) |
                   (static_cast<uint32_t>(block[i * 4 + 2]) << 8) |
                   static_cast<uint32_t>(block[i * 4 + 3]);
    }
    for (size_t i = 16; i < 64; ++i) {
        const uint32_t s0 = rotate_right(words[i - 15], 7) ^
                            rotate_right(words[i - 15], 18) ^
                            (words[i - 15] >> 3);
        const uint32_t s1 = rotate_right(words[i - 2], 17) ^
                            rotate_right(words[i - 2], 19) ^
                            (words[i - 2] >> 10);
        words[i] = words[i - 16] + s0 + words[i - 7] + s1;
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
    for (size_t i = 0; i < 64; ++i) {
        const uint32_t s1 = rotate_right(e, 6) ^ rotate_right(e, 11) ^
                            rotate_right(e, 25);
        const uint32_t ch = (e & f) ^ (~e & g);
        const uint32_t temp1 = h + s1 + ch + kRoundConstants[i] + words[i];
        const uint32_t s0 = rotate_right(a, 2) ^ rotate_right(a, 13) ^
                            rotate_right(a, 22);
        const uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        const uint32_t temp2 = s0 + maj;
        h = g;
        g = f;
        f = e;
        e = d + temp1;
        d = c;
        c = b;
        b = a;
        a = temp1 + temp2;
    }
    state[0] += a;
    state[1] += b;
    state[2] += c;
    state[3] += d;
    state[4] += e;
    state[5] += f;
    state[6] += g;
    state[7] += h;
}

bool hw_available();
void transform_hw(const uint8_t block[64], uint32_t state[8]);

using TransformFn = void (*)(const uint8_t *, uint32_t *);

inline TransformFn selected_transform() {
    static const TransformFn selected = [] {
        if (!hw_available()) return &transform_scalar;
        uint8_t block[64] = {};
        block[0] = 'a';
        block[1] = 'b';
        block[2] = 'c';
        block[3] = 0x80;
        block[63] = 24;
        const uint32_t initial[8] = {
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        };
        uint32_t scalar_state[8];
        uint32_t hw_state[8];
        std::memcpy(scalar_state, initial, sizeof(initial));
        std::memcpy(hw_state, initial, sizeof(initial));
        transform_scalar(block, scalar_state);
        transform_hw(block, hw_state);
        return std::memcmp(scalar_state, hw_state, sizeof(initial)) == 0
                   ? &transform_hw
                   : &transform_scalar;
    }();
    return selected;
}

}  // namespace kotoha_sha256_detail

class Sha256 {
  public:
    Sha256() = default;

    void update(const void *data, size_t length) {
        const auto *bytes = static_cast<const uint8_t *>(data);
        total_bits_ += static_cast<uint64_t>(length) * 8;
        while (length > 0) {
            const size_t take = std::min(length, sizeof(buffer_) - buffered_);
            std::memcpy(buffer_ + buffered_, bytes, take);
            buffered_ += take;
            bytes += take;
            length -= take;
            if (buffered_ == sizeof(buffer_)) {
                transform(buffer_);
                buffered_ = 0;
            }
        }
    }

    std::string hex_digest() {
        const uint64_t bits = total_bits_;
        const uint8_t padding = 0x80;
        update(&padding, 1);
        const uint8_t zero = 0;
        while (buffered_ != 56) update(&zero, 1);
        uint8_t length_bytes[8];
        for (size_t i = 0; i < 8; ++i) {
            length_bytes[i] = static_cast<uint8_t>(bits >> (56 - i * 8));
        }
        update(length_bytes, sizeof(length_bytes));
        static constexpr char kHex[] = "0123456789abcdef";
        std::string output;
        output.reserve(64);
        for (const uint32_t word : state_) {
            for (int shift = 28; shift >= 0; shift -= 4) {
                output.push_back(kHex[(word >> shift) & 0x0F]);
            }
        }
        return output;
    }

  private:
    void transform(const uint8_t block[64]) {
        kotoha_sha256_detail::selected_transform()(block, state_);
    }

    uint32_t state_[8] = {
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    };
    uint8_t buffer_[64] = {};
    size_t buffered_ = 0;
    uint64_t total_bits_ = 0;
};
