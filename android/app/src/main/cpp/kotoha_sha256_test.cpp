// Host test for kotoha_sha256.h: known-answer vectors through the
// public Sha256 class, split-update handling, and (when the CPU
// reports SHA extensions) the hardware transform against the scalar
// reference on random blocks. Exits nonzero on the first failure.
#include "kotoha_sha256.h"

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace {

int failures = 0;

void check_digest(const char *label, const std::string &actual,
                  const char *expected) {
    if (actual != expected) {
        std::printf("FAIL %s: got %s want %s\n", label, actual.c_str(),
                    expected);
        ++failures;
    }
}

std::string digest_of(const uint8_t *data, size_t length, size_t chunk) {
    Sha256 hash;
    size_t offset = 0;
    while (offset < length) {
        const size_t take = std::min(chunk, length - offset);
        hash.update(data + offset, take);
        offset += take;
    }
    return hash.hex_digest();
}

}  // namespace

int main() {
    const std::string empty;
    check_digest("empty",
                 digest_of(reinterpret_cast<const uint8_t *>(empty.data()),
                           0, 1),
                 "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b785"
                 "2b855");
    const std::string abc = "abc";
    check_digest("abc",
                 digest_of(reinterpret_cast<const uint8_t *>(abc.data()),
                           abc.size(), 1),
                 "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20"
                 "015ad");
    const std::string fifty_six =
        "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
    check_digest("56-byte",
                 digest_of(
                     reinterpret_cast<const uint8_t *>(fifty_six.data()),
                     fifty_six.size(), 7),
                 "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db"
                 "06c1");
    const std::vector<uint8_t> million_a(1000000, 'a');
    check_digest("million-a", digest_of(million_a.data(), million_a.size(), 8192),
                 "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112"
                 "cd0");

    if (kotoha_sha256_detail::hw_available()) {
        uint32_t seed = 0x12345678;
        auto next_byte = [&seed] {
            seed = seed * 1664525u + 1013904223u;
            return static_cast<uint8_t>(seed >> 24);
        };
        for (int trial = 0; trial < 200; ++trial) {
            uint8_t block[64];
            uint32_t scalar_state[8];
            uint32_t hw_state[8];
            for (int i = 0; i < 64; ++i) block[i] = next_byte();
            for (int i = 0; i < 8; ++i) {
                scalar_state[i] = next_byte() | (next_byte() << 8) |
                                  (next_byte() << 16) |
                                  (static_cast<uint32_t>(next_byte()) << 24);
                hw_state[i] = scalar_state[i];
            }
            kotoha_sha256_detail::transform_scalar(block, scalar_state);
            kotoha_sha256_detail::transform_hw(block, hw_state);
            if (std::memcmp(scalar_state, hw_state, sizeof(scalar_state)) !=
                0) {
                std::printf("FAIL hw-vs-scalar trial %d\n", trial);
                ++failures;
                break;
            }
        }
        std::printf("hardware transform present and compared\n");
    } else {
        std::printf("hardware transform not available on this CPU\n");
    }

    if (failures != 0) {
        std::printf("%d check(s) failed\n", failures);
        return 1;
    }
    std::printf("all SHA-256 checks passed\n");
    return 0;
}
