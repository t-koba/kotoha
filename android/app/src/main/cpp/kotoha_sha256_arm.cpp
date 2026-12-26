// ARMv8 crypto-extension block transform. This translation unit is
// compiled with -march=armv8-a+crypto only; every other file keeps the
// default target, and the transform runs only after hw_available()
// (HWCAP) and the known-answer check in kotoha_sha256.h pass.
//
// SHA256H/SHA256H2 each perform four rounds and write back only their
// half of the state (ABCD resp. EFGH, both kept in memory lane order),
// so a four-round group saves ABCD, updates it with SHA256H, then
// updates EFGH with SHA256H2 from the saved value. SHA256SU0/SHA256SU1
// advance the message schedule in place.
#include "kotoha_sha256.h"

#include <arm_neon.h>
#include <sys/auxv.h>

namespace kotoha_sha256_detail {

bool hw_available() {
    return (getauxval(AT_HWCAP) & (1ULL << 6)) != 0;  // HWCAP_SHA2
}

namespace {

uint32x4_t load_be(const uint8_t *bytes) {
    return vreinterpretq_u32_u8(vrev32q_u8(vld1q_u8(bytes)));
}

void rounds(uint32x4_t wk, uint32x4_t &abcd, uint32x4_t &efgh) {
    const uint32x4_t saved = abcd;
    abcd = vsha256hq_u32(abcd, efgh, wk);
    efgh = vsha256h2q_u32(efgh, saved, wk);
}

void group(uint32x4_t msg, size_t k_offset, uint32x4_t &abcd,
           uint32x4_t &efgh) {
    const uint32x4_t wk =
        vaddq_u32(msg, vld1q_u32(kRoundConstants + k_offset));
    rounds(wk, abcd, efgh);
}

void update(uint32x4_t &cur, uint32x4_t n1, uint32x4_t n2, uint32x4_t n3) {
    cur = vsha256su1q_u32(vsha256su0q_u32(cur, n1), n2, n3);
}

}  // namespace

void transform_hw(const uint8_t *data, uint32_t state[8]) {
    uint32x4_t abcd = vld1q_u32(state);
    uint32x4_t efgh = vld1q_u32(state + 4);
    const uint32x4_t abcd_save = abcd;
    const uint32x4_t efgh_save = efgh;
    uint32x4_t m0 = load_be(data);
    uint32x4_t m1 = load_be(data + 16);
    uint32x4_t m2 = load_be(data + 32);
    uint32x4_t m3 = load_be(data + 48);

    group(m0, 0, abcd, efgh);
    update(m0, m1, m2, m3);
    group(m1, 4, abcd, efgh);
    update(m1, m2, m3, m0);
    group(m2, 8, abcd, efgh);
    update(m2, m3, m0, m1);
    group(m3, 12, abcd, efgh);
    update(m3, m0, m1, m2);

    group(m0, 16, abcd, efgh);
    update(m0, m1, m2, m3);
    group(m1, 20, abcd, efgh);
    update(m1, m2, m3, m0);
    group(m2, 24, abcd, efgh);
    update(m2, m3, m0, m1);
    group(m3, 28, abcd, efgh);
    update(m3, m0, m1, m2);

    group(m0, 32, abcd, efgh);
    update(m0, m1, m2, m3);
    group(m1, 36, abcd, efgh);
    update(m1, m2, m3, m0);
    group(m2, 40, abcd, efgh);
    update(m2, m3, m0, m1);
    group(m3, 44, abcd, efgh);
    update(m3, m0, m1, m2);

    group(m0, 48, abcd, efgh);
    group(m1, 52, abcd, efgh);
    group(m2, 56, abcd, efgh);
    group(m3, 60, abcd, efgh);

    vst1q_u32(state, vaddq_u32(abcd, abcd_save));
    vst1q_u32(state + 4, vaddq_u32(efgh, efgh_save));
}

}  // namespace kotoha_sha256_detail
