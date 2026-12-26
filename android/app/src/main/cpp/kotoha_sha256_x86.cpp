// x86 SHA-extension block transform. This translation unit is compiled
// with -msha -msse4.1 -mssse3 only; every other file keeps the default
// target, and the transform runs only after hw_available() (CPUID) and
// the known-answer check in kotoha_sha256.h pass.
#include "kotoha_sha256.h"

#include <cpuid.h>
#include <immintrin.h>

namespace kotoha_sha256_detail {

bool hw_available() {
    unsigned int eax = 0, ebx = 0, ecx = 0, edx = 0;
    if (__get_cpuid(1, &eax, &ebx, &ecx, &edx) == 0) return false;
    const bool sse41 = (ecx & (1u << 19)) != 0;
    const bool ssse3 = (ecx & (1u << 9)) != 0;
    if (!sse41 || !ssse3) return false;
    unsigned int leaf0_eax = 0, leaf0_ebx = 0, leaf0_ecx = 0, leaf0_edx = 0;
    __cpuid(0, leaf0_eax, leaf0_ebx, leaf0_ecx, leaf0_edx);
    if (leaf0_eax < 7) return false;
    __cpuid_count(7, 0, eax, ebx, ecx, edx);
    return (ebx & (1u << 29)) != 0;  // SHA extensions
}

void transform_hw(const uint8_t *data, uint32_t state[8]) {
    const __m128i mask =
        _mm_set_epi64x(0x0c0d0e0f08090a0bLL, 0x0405060700010203LL);
    const __m128i abcd = _mm_loadu_si128(reinterpret_cast<const __m128i *>(state));
    const __m128i efgh =
        _mm_loadu_si128(reinterpret_cast<const __m128i *>(state + 4));
    uint32_t save[8];
    std::memcpy(save, state, sizeof(save));
    // SHA256RNDS2 operands are packed as [H,G,D,C] and [F,E,B,A]; the
    // two registers alternate roles on every call and every group of
    // four rounds leaves them swapped back, so after 64 rounds the
    // first register holds the round-62 [F,E,B,A] and the second the
    // round-64 [F,E,B,A].
    const __m128i efgh_rev = _mm_shuffle_epi32(efgh, 0x1B);  // [H,G,F,E]
    const __m128i abcd_rev = _mm_shuffle_epi32(abcd, 0x1B);  // [D,C,B,A]
    const __m128i abcd_dc = _mm_shuffle_epi32(abcd, 0xB0);   // [A,A,D,C]
    __m128i r1 = _mm_blend_epi16(efgh_rev, abcd_dc, 0xF0);   // [H,G,D,C]
    __m128i r2 = _mm_blend_epi16(_mm_shuffle_epi32(efgh_rev, 0x4E),
                                 abcd_rev, 0xF0);            // [F,E,B,A]
    __m128i msg0 = _mm_shuffle_epi8(
        _mm_loadu_si128(reinterpret_cast<const __m128i *>(data + 0)), mask);
    __m128i msg1 = _mm_shuffle_epi8(
        _mm_loadu_si128(reinterpret_cast<const __m128i *>(data + 16)), mask);
    __m128i msg2 = _mm_shuffle_epi8(
        _mm_loadu_si128(reinterpret_cast<const __m128i *>(data + 32)), mask);
    __m128i msg3 = _mm_shuffle_epi8(
        _mm_loadu_si128(reinterpret_cast<const __m128i *>(data + 48)), mask);
    __m128i tmp;
    __m128i *dst = &r1;
    __m128i *src = &r2;
#define GROUP(MSG, KOFF)                                                     \
    do {                                                                     \
        tmp = _mm_add_epi32(                                                 \
            MSG, _mm_loadu_si128(reinterpret_cast<const __m128i *>(          \
                                     kRoundConstants + (KOFF))));            \
        *dst = _mm_sha256rnds2_epu32(*dst, *src, tmp);                       \
        __m128i swap = *dst;                                                 \
        *dst = *src;                                                         \
        *src = swap;                                                         \
        *dst = _mm_sha256rnds2_epu32(*dst, *src,                             \
                                     _mm_shuffle_epi32(tmp, 0x0E));          \
        swap = *dst;                                                         \
        *dst = *src;                                                         \
        *src = swap;                                                         \
    } while (0)
    GROUP(msg0, 0);
    GROUP(msg1, 4);
    GROUP(msg2, 8);
    GROUP(msg3, 12);
#define NEXT(MSG0, MSG1, MSG2, MSG3, KOFF)                                   \
    do {                                                                     \
        MSG0 = _mm_add_epi32(_mm_sha256msg1_epu32(MSG0, MSG1),               \
                             _mm_alignr_epi8(MSG3, MSG2, 4));                \
        MSG0 = _mm_sha256msg2_epu32(MSG0, MSG3);                             \
        GROUP(MSG0, KOFF);                                                   \
    } while (0)
    NEXT(msg0, msg1, msg2, msg3, 16);
    NEXT(msg1, msg2, msg3, msg0, 20);
    NEXT(msg2, msg3, msg0, msg1, 24);
    NEXT(msg3, msg0, msg1, msg2, 28);
    NEXT(msg0, msg1, msg2, msg3, 32);
    NEXT(msg1, msg2, msg3, msg0, 36);
    NEXT(msg2, msg3, msg0, msg1, 40);
    NEXT(msg3, msg0, msg1, msg2, 44);
    NEXT(msg0, msg1, msg2, msg3, 48);
    NEXT(msg1, msg2, msg3, msg0, 52);
    NEXT(msg2, msg3, msg0, msg1, 56);
    NEXT(msg3, msg0, msg1, msg2, 60);
    uint32_t lanes1[4], lanes2[4];
    _mm_storeu_si128(reinterpret_cast<__m128i *>(lanes1), r1);
    _mm_storeu_si128(reinterpret_cast<__m128i *>(lanes2), r2);
    uint32_t final_state[8];
    final_state[0] = save[0] + lanes2[3];
    final_state[1] = save[1] + lanes2[2];
    final_state[4] = save[4] + lanes2[1];
    final_state[5] = save[5] + lanes2[0];
    final_state[2] = save[2] + lanes1[3];
    final_state[3] = save[3] + lanes1[2];
    final_state[6] = save[6] + lanes1[1];
    final_state[7] = save[7] + lanes1[0];
    std::memcpy(state, final_state, sizeof(final_state));
}

}  // namespace kotoha_sha256_detail
