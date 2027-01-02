#include "image_text_recognition.h"

#include "image_text_language.h"

#include <windows.h>
#include <objbase.h>

#pragma warning(push, 0)
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>
#pragma warning(pop)

#include <algorithm>
#include <cctype>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

namespace {

enum class Failure { kTooLarge, kLanguageUnavailable, kNoTextRecognized, kFailed };

struct RecognitionError {
  Failure failure;
};

[[noreturn]] void Throw(Failure failure) { throw RecognitionError{failure}; }

bool IsBlank(const std::string& value) {
  for (const char raw : value) {
    if (!std::isspace(static_cast<unsigned char>(raw))) return false;
  }
  return true;
}

std::string Recognize(const uint8_t* bytes, size_t length, size_t max_bytes,
                      const char* source_language, size_t language_length,
                      int32_t max_pixels) {
  if (max_bytes == 0 || max_bytes > KOTOHA_IMAGE_TEXT_MAX_BYTES) {
    Throw(Failure::kFailed);
  }
  if (length > max_bytes) Throw(Failure::kTooLarge);
  if (max_pixels <= 0 || language_length > 64 || bytes == nullptr ||
      length == 0) {
    Throw(Failure::kFailed);
  }
  if (source_language == nullptr && language_length > 0) {
    Throw(Failure::kFailed);
  }
  const std::string source =
      source_language == nullptr
          ? std::string()
          : std::string(source_language, language_length);

  using winrt::Windows::Globalization::Language;
  using winrt::Windows::Graphics::Imaging::BitmapAlphaMode;
  using winrt::Windows::Graphics::Imaging::BitmapDecoder;
  using winrt::Windows::Graphics::Imaging::BitmapInterpolationMode;
  using winrt::Windows::Graphics::Imaging::BitmapPixelFormat;
  using winrt::Windows::Graphics::Imaging::BitmapTransform;
  using winrt::Windows::Graphics::Imaging::ColorManagementMode;
  using winrt::Windows::Graphics::Imaging::ExifOrientationMode;
  using winrt::Windows::Media::Ocr::OcrEngine;
  using winrt::Windows::Storage::Streams::DataWriter;
  using winrt::Windows::Storage::Streams::InMemoryRandomAccessStream;

  InMemoryRandomAccessStream stream;
  DataWriter writer(stream);
  writer.WriteBytes(
      winrt::array_view<const uint8_t>(bytes, bytes + length));
  writer.StoreAsync().get();
  writer.DetachStream();
  stream.Seek(0);

  BitmapDecoder decoder = BitmapDecoder::CreateAsync(stream).get();
  const uint32_t width = decoder.PixelWidth();
  const uint32_t height = decoder.PixelHeight();
  if (width == 0 || height == 0) Throw(Failure::kFailed);
  const uint32_t area_limit = static_cast<uint32_t>(max_pixels);
  if (width > area_limit / height) Throw(Failure::kTooLarge);

  std::vector<std::string> installed;
  for (const auto& language : OcrEngine::AvailableRecognizerLanguages()) {
    installed.push_back(winrt::to_string(language.LanguageTag()));
  }
  const std::optional<std::string> matched =
      kotoha::MatchImageTextLanguage(source, installed);
  if (!matched.has_value()) Throw(Failure::kLanguageUnavailable);
  const OcrEngine engine =
      OcrEngine::TryCreateFromLanguage(Language(winrt::to_hstring(*matched)));
  if (!engine) Throw(Failure::kLanguageUnavailable);

  const uint32_t max_dimension = OcrEngine::MaxImageDimension();
  if (max_dimension == 0) Throw(Failure::kFailed);
  uint32_t target_width = width;
  uint32_t target_height = height;
  if (width > max_dimension || height > max_dimension) {
    const double scale =
        static_cast<double>(max_dimension) /
        static_cast<double>(std::max(width, height));
    target_width = std::max<uint32_t>(
        1u, static_cast<uint32_t>(static_cast<double>(width) * scale));
    target_height = std::max<uint32_t>(
        1u, static_cast<uint32_t>(static_cast<double>(height) * scale));
    target_width = std::min(target_width, max_dimension);
    target_height = std::min(target_height, max_dimension);
  }
  BitmapTransform transform;
  transform.ScaledWidth(target_width);
  transform.ScaledHeight(target_height);
  transform.InterpolationMode(BitmapInterpolationMode::Linear);
  const auto bitmap = decoder
                          .GetSoftwareBitmapAsync(
                              BitmapPixelFormat::Bgra8,
                              BitmapAlphaMode::Premultiplied, transform,
                              ExifOrientationMode::RespectExifOrientation,
                              ColorManagementMode::DoNotColorManage)
                          .get();
  const auto result = engine.RecognizeAsync(bitmap).get();

  std::string text;
  for (const auto& line : result.Lines()) {
    const std::string value = winrt::to_string(line.Text());
    if (IsBlank(value)) continue;
    if (!text.empty()) text.push_back('\n');
    text += value;
  }
  if (text.empty()) Throw(Failure::kNoTextRecognized);
  return text;
}

int StatusFor(Failure failure) {
  switch (failure) {
    case Failure::kTooLarge:
      return KOTOHA_IMAGE_TEXT_TOO_LARGE;
    case Failure::kLanguageUnavailable:
      return KOTOHA_IMAGE_TEXT_LANGUAGE_UNAVAILABLE;
    case Failure::kNoTextRecognized:
      return KOTOHA_IMAGE_TEXT_NO_TEXT_RECOGNIZED;
    case Failure::kFailed:
      return KOTOHA_IMAGE_TEXT_FAILED;
  }
  return KOTOHA_IMAGE_TEXT_FAILED;
}

}  // namespace

extern "C" int KotohaRecognizeImageText(const uint8_t* bytes, size_t length,
                                        size_t max_bytes,
                                        const char* source_language,
                                        size_t source_language_length,
                                        int32_t max_pixels, char** output_utf8,
                                        size_t* output_length) {
  if (output_utf8 == nullptr || output_length == nullptr) {
    return KOTOHA_IMAGE_TEXT_FAILED;
  }
  *output_utf8 = nullptr;
  *output_length = 0;
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    struct ApartmentGuard {
      ~ApartmentGuard() { winrt::uninit_apartment(); }
    } apartment_guard;
    const std::string text =
        Recognize(bytes, length, max_bytes, source_language,
                  source_language_length, max_pixels);
    char* buffer = static_cast<char*>(CoTaskMemAlloc(text.size() + 1));
    if (buffer == nullptr) return KOTOHA_IMAGE_TEXT_FAILED;
    std::memcpy(buffer, text.data(), text.size());
    buffer[text.size()] = '\0';
    *output_utf8 = buffer;
    *output_length = text.size();
    return KOTOHA_IMAGE_TEXT_OK;
  } catch (const RecognitionError& error) {
    return StatusFor(error.failure);
  } catch (...) {
    return KOTOHA_IMAGE_TEXT_FAILED;
  }
}

extern "C" void KotohaFreeImageText(char* text) { CoTaskMemFree(text); }
