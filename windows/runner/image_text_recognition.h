#ifndef RUNNER_IMAGE_TEXT_RECOGNITION_H_
#define RUNNER_IMAGE_TEXT_RECOGNITION_H_

#include <stddef.h>
#include <stdint.h>

#define KOTOHA_IMAGE_TEXT_MAX_BYTES (8u * 1024u * 1024u)
#ifndef KOTOHA_IMAGE_TEXT_MAX_PIXELS
#define KOTOHA_IMAGE_TEXT_MAX_PIXELS 16000000
#endif

enum KotohaImageTextStatus {
  KOTOHA_IMAGE_TEXT_OK = 0,
  KOTOHA_IMAGE_TEXT_TOO_LARGE = 1,
  KOTOHA_IMAGE_TEXT_LANGUAGE_UNAVAILABLE = 2,
  KOTOHA_IMAGE_TEXT_NO_TEXT_RECOGNIZED = 3,
  KOTOHA_IMAGE_TEXT_FAILED = 4,
};

#ifdef __cplusplus
extern "C" {
#endif

// Recognizes one still image held in memory with Windows.Media.Ocr using only
// OCR language packs already installed on the OS. On success |output_utf8|
// receives a CoTaskMemAlloc-allocated UTF-8 buffer that the caller frees with
// KotohaFreeImageText.
int KotohaRecognizeImageText(const uint8_t* bytes, size_t length,
                             size_t max_bytes,
                             const char* source_language,
                             size_t source_language_length,
                             int32_t max_pixels, char** output_utf8,
                             size_t* output_length);
void KotohaFreeImageText(char* text);

#ifdef __cplusplus
}
#endif

#endif  // RUNNER_IMAGE_TEXT_RECOGNITION_H_
