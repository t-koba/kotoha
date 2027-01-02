#ifndef KOTOHA_API_H
#define KOTOHA_API_H
/* Engine contract declarations. Implementations are supplied by the runtime.
 * Control messages use UTF-8 and registered capabilities.
 * Input data is borrowed during a call; asynchronous work owns an internal copy.
 * Cancellation is cooperative. Destruction follows terminal-state acknowledgement.
 */
#include <stddef.h>
#include <stdint.h>
#if defined(_WIN32)
# if defined(KOTOHA_BUILD)
#  define KOTOHA_API __declspec(dllexport)
# else
#  define KOTOHA_API __declspec(dllimport)
# endif
#else
# define KOTOHA_API __attribute__((visibility("default")))
#endif
#ifdef __cplusplus
extern "C" {
#endif

typedef struct kotoha_runtime kotoha_runtime;
typedef struct kotoha_engine kotoha_engine;
typedef struct kotoha_job kotoha_job;
typedef int32_t kotoha_status;
enum {
 KOTOHA_OK = 0,
 KOTOHA_TIMEOUT = 1,
 KOTOHA_BUFFER_TOO_SMALL = 2,
 KOTOHA_INVALID_ARGUMENT = -1,
 KOTOHA_UNSUPPORTED_CONTRACT = -2,
 KOTOHA_UNSUPPORTED_CAPABILITY = -3,
 KOTOHA_INVALID_ASSET = -4,
 KOTOHA_RESOURCE_EXHAUSTED = -5,
 KOTOHA_BUSY = -6,
 KOTOHA_CANCELLED = -7,
 KOTOHA_INTERNAL_ERROR = -8,
 KOTOHA_INVALID_STATE = -9
};

/* max_compute_threads must be positive. control_message_budget_bytes and
 * event_queue_budget_bytes are positive byte bounds. memory_budget_bytes is a
 * hard bound on native model/context memory; control messages and event queues
 * have separate bounds. Zero explicitly requests no cap, and any nonzero value
 * is a hard bound. When the selected backend cannot enforce the requested hard
 * bound, kotoha_runtime_create returns KOTOHA_UNSUPPORTED_CONTRACT and leaves
 * *out_runtime null without allocating a runtime or accepting engine/job/model
 * work. model_retention_budget_bytes is a separate soft policy threshold over
 * the loaded model's reported backend-buffer bytes: a model may stay resident
 * after a successful job only when that measurement is available and at most
 * the threshold. Unknown measurement releases the model. It does not bound
 * model loading, active inference allocations or total process memory; zero
 * means release after every job.
 */
typedef struct {
 uint32_t struct_size;
 uint32_t max_compute_threads;
 uint64_t memory_budget_bytes;
 uint64_t control_message_budget_bytes;
 uint64_t event_queue_budget_bytes;
 uint64_t model_retention_budget_bytes;
 uint64_t reserved[4]; /* Initialized to zero. */
} kotoha_runtime_config;

typedef struct {
 uint32_t struct_size;
 uint32_t reserved;
 const uint8_t *json_utf8;
 uint64_t json_length;
} kotoha_control_request;

/* Audio workers submit finite, interleaved float samples.
 * Frame count, sample count multiplication, buffer length and timestamps are checked.
 * The runtime copies accepted frames before return.
 */
typedef struct {
 uint32_t struct_size;
 uint32_t sample_rate;
 uint32_t channels;
 uint32_t reserved;
 const float *samples;
 uint64_t frame_count;
 uint64_t sample_count;
 uint64_t timestamp_microseconds;
} kotoha_audio_chunk;

KOTOHA_API kotoha_status kotoha_runtime_create(
 const kotoha_runtime_config *config, kotoha_runtime **out_runtime);
KOTOHA_API kotoha_status kotoha_capabilities(
 kotoha_runtime *runtime, uint8_t *output, uint64_t capacity,
 uint64_t *required_length);
/* The engine descriptor names an adapter and required capabilities only; it
 * contains no OS path or model bytes. A submit request may name opaque,
 * process-private asset references issued by the platform broker after package
 * and live use-grant validation. References bind exact manifest, terms and
 * model identities to one job; the runtime verifies declared size/hash on the
 * same open read-only handle passed to its backend. The backend never receives
 * an arbitrary path and model bytes never cross the caller boundary.
 *
 * The broker keeps each reference and its app-private package lease until the
 * job is terminal, its event queue is drained, and kotoha_job_destroy succeeds.
 * BUSY or failed destruction preserves the reference and lease; only
 * successful destruction releases them.
 *
 * A submit control request carries one or more ordered segments and, for each
 * segment, the caller's explicit input_snapshot: a 64-character lowercase
 * SHA-256-shaped identifier taken from storage segment_snapshots.snapshot_id,
 * along with that segment's source metadata and prompt. Missing or malformed
 * values are rejected, and the runtime echoes each accepted input_snapshot
 * unchanged in that segment's segment.committed event. One job owns one broker
 * asset reference, verifies the declared weight bytes once, and loads the model
 * once before processing its segments sequentially. Each committed segment has
 * a unique result_ref listed in the terminal result_refs. When a segment
 * exceeds its output budget or generates invalid UTF-8, the runtime discards
 * that output and continues with the remaining segments. The terminal failure
 * lists committed result_refs so callers can retry just the missing segments.
 * Its batch reason is native_output_failed if any generated text was invalid,
 * otherwise output_truncated. Other runtime errors abort the batch. The JSON
 * request must include a generation_budget object with positive 32-bit integer
 * max_prompt_tokens, minimum_output_tokens and
 * output_tokens_per_prompt_token values. Prompts above max_prompt_tokens are
 * rejected. When max_output_tokens is omitted or zero, the runtime computes
 * the larger of minimum_output_tokens and the tokenized prompt length times
 * output_tokens_per_prompt_token, then clamps it to the segment's remaining
 * model context. A positive 32-bit max_output_tokens overrides that automatic
 * output budget and is also clamped to the remaining context. The generation
 * policy remains required to make the prompt bound explicit. The caller owns
 * these per-job policy values; the runtime owns tokenization and context-safe
 * enforcement. The Android Flutter adapter defaults to 2048, 128 and 8 from
 * its `KOTOHA_TRANSLATION_*` dart-defines and carries any per-job override in
 * each request; the host quality runner currently measures those defaults.
 * The runtime's UTF-8 output-byte bound is also a truncation boundary; either
 * limit produces output_truncated so the caller can retry the uncommitted
 * segment.
 */
KOTOHA_API kotoha_status kotoha_engine_create(
 kotoha_runtime *runtime, const kotoha_control_request *descriptor,
 kotoha_engine **out_engine);
KOTOHA_API kotoha_status kotoha_submit(
 kotoha_engine *engine, const kotoha_control_request *request,
 kotoha_job **out_job);
KOTOHA_API kotoha_status kotoha_submit_audio(
 kotoha_job *job, const kotoha_audio_chunk *chunk);
KOTOHA_API kotoha_status kotoha_finish_input(kotoha_job *job);
/* One consumer owns polling. required_length is the UTF-8 byte count.
 * A small output buffer preserves the queued event and reports the required size.
 * Partial events may coalesce. Committed results and the terminal event are durable
 * within the negotiated queue/backpressure contract. Segment commits are unique per
 * segment/input snapshot; corrections require the latest matching commit, and exact
 * event replay at the same sequence is idempotent.
 */
KOTOHA_API kotoha_status kotoha_poll_event(
 kotoha_job *job, uint32_t timeout_ms, uint8_t *output,
 uint64_t capacity, uint64_t *required_length);
/* cancel is thread-safe and idempotent while the handle remains alive. */
KOTOHA_API kotoha_status kotoha_cancel(kotoha_job *job);
/* Destruction requires terminal, drained work and exclusive handle ownership.
 * BUSY preserves the handle. Successful destruction consumes it.
 */
KOTOHA_API kotoha_status kotoha_job_destroy(kotoha_job *job);
KOTOHA_API kotoha_status kotoha_engine_destroy(kotoha_engine *engine);
KOTOHA_API kotoha_status kotoha_runtime_destroy(kotoha_runtime *runtime);
#ifdef __cplusplus
}
#endif
#endif
