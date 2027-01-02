#ifndef KOTOHA_RUNTIME_INTERNAL_H
#define KOTOHA_RUNTIME_INTERNAL_H

#include <cstdint>
#include <string>

struct kotoha_engine;

namespace kotoha_internal {

// True only when the engine is idle and still owns a resident model.
bool engine_has_resident_model(::kotoha_engine *engine);

// Registers one broker-issued, opaque, job-scoped asset reference over an
// already-opened read-only descriptor. Returns an empty string on rejection.
std::string broker_register_asset(
    const std::string &owner_job_id, int file_descriptor,
    const std::string &manifest_digest, const std::string &model_id,
    const std::string &terms_digest, uint64_t weight_size,
    const std::string &weight_sha256);

// Releases an unclaimed broker reference. A claimed reference is retained
// until kotoha_job_destroy succeeds.
bool broker_release_unclaimed(
    const std::string &owner_job_id, const std::string &asset_reference);

#ifdef KOTOHA_RUNTIME_RESOURCE_PROBE
void resource_lifecycle_counts(uint64_t *counts);
#endif

}  // namespace kotoha_internal

#endif
