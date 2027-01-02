#include "image_text_language.h"
#include "image_text_recognition.h"

#include <windows.h>

#pragma warning(push, 0)
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Media.Ocr.h>
#pragma warning(pop)

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

namespace {

int failures = 0;

void Check(bool condition, const char* name) {
  if (condition) {
    std::printf("PASS %s\n", name);
  } else {
    std::fprintf(stderr, "FAIL %s\n", name);
    ++failures;
  }
}

std::string NormalizeText(const std::string& value) {
  std::string normalized;
  for (const char raw : value) {
    const auto character = static_cast<unsigned char>(raw);
    if (std::isspace(character)) continue;
    normalized.push_back(static_cast<char>(std::tolower(character)));
  }
  return normalized;
}

std::vector<uint8_t> MakeSyntheticBmp(
    const std::vector<std::wstring>& lines) {
  constexpr int kWidth = 800;
  const int height =
      lines.empty() ? 240 : 40 + static_cast<int>(lines.size()) * 110;
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = kWidth;
  info.bmiHeader.biHeight = height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* pixels = nullptr;
  HBITMAP bitmap =
      CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  if (bitmap == nullptr || pixels == nullptr) return {};
  HDC dc = CreateCompatibleDC(nullptr);
  HGDIOBJ old_bitmap = SelectObject(dc, bitmap);
  RECT bounds{0, 0, kWidth, height};
  HBRUSH white = CreateSolidBrush(RGB(255, 255, 255));
  FillRect(dc, &bounds, white);
  DeleteObject(white);
  SetBkMode(dc, TRANSPARENT);
  SetTextColor(dc, RGB(0, 0, 0));
  HFONT font = CreateFontW(-64, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                           DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                           CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY,
                           DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
  HGDIOBJ old_font = SelectObject(dc, font);
  for (size_t index = 0; index < lines.size(); ++index) {
    TextOutW(dc, 40, 30 + static_cast<int>(index) * 110, lines[index].c_str(),
             static_cast<int>(lines[index].size()));
  }
  GdiFlush();
  SelectObject(dc, old_font);
  DeleteObject(font);
  SelectObject(dc, old_bitmap);
  DeleteDC(dc);

  const size_t pixel_bytes = static_cast<size_t>(kWidth) * height * 4;
  uint8_t* bytes = static_cast<uint8_t*>(pixels);
  for (size_t index = 0; index < static_cast<size_t>(kWidth) * height;
       ++index) {
    bytes[index * 4 + 3] = 0xFF;
  }
  BITMAPFILEHEADER file_header{};
  file_header.bfType = 0x4D42;
  file_header.bfOffBits = sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER);
  file_header.bfSize =
      static_cast<DWORD>(file_header.bfOffBits + pixel_bytes);
  BITMAPINFOHEADER header{};
  header.biSize = sizeof(BITMAPINFOHEADER);
  header.biWidth = kWidth;
  header.biHeight = height;
  header.biPlanes = 1;
  header.biBitCount = 32;
  header.biCompression = BI_RGB;
  header.biSizeImage = static_cast<DWORD>(pixel_bytes);
  std::vector<uint8_t> result(file_header.bfSize);
  std::memcpy(result.data(), &file_header, sizeof(file_header));
  std::memcpy(result.data() + sizeof(file_header), &header, sizeof(header));
  std::memcpy(result.data() + file_header.bfOffBits, bytes, pixel_bytes);
  DeleteObject(bitmap);
  return result;
}

int Recognize(const std::vector<uint8_t>& bytes, size_t max_bytes,
              const std::string& language, int32_t max_pixels,
              std::string* output) {
  char* value = nullptr;
  size_t length = 0;
  const int status = KotohaRecognizeImageText(
      bytes.data(), bytes.size(), max_bytes, language.data(), language.size(),
      max_pixels, &value, &length);
  if (value != nullptr) {
    if (output != nullptr) output->assign(value, length);
    KotohaFreeImageText(value);
  }
  return status;
}

}  // namespace

int main() {
  using kotoha::MatchImageTextLanguage;
  const auto exact = MatchImageTextLanguage("en-us", {"fr-FR", "en_US"});
  Check(exact.has_value() && *exact == "en_US",
        "language match accepts an exact tag");
  const auto unique = MatchImageTextLanguage("en", {"en-US"});
  Check(unique.has_value() && *unique == "en-US",
        "language match accepts a unique base language");
  Check(!MatchImageTextLanguage("en", {"en-US", "en-GB"}).has_value(),
        "language match rejects an ambiguous base language");
  Check(!MatchImageTextLanguage("  ", {"en-US"}).has_value(),
        "language match rejects an empty language");

  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    struct ApartmentGuard {
      ~ApartmentGuard() { winrt::uninit_apartment(); }
    } apartment_guard;

    std::vector<std::string> installed;
    for (const auto& language :
         winrt::Windows::Media::Ocr::OcrEngine::AvailableRecognizerLanguages()) {
      installed.emplace_back(winrt::to_string(language.LanguageTag()));
    }
    Check(!installed.empty(), "an OCR language pack is installed");
    std::optional<std::string> selected;
    for (const std::string& tag : installed) {
      if (tag == "en-US") {
        selected = tag;
        break;
      }
    }
    if (!selected.has_value() && !installed.empty()) {
      selected = installed.front();
    }
    if (selected.has_value()) {
      const bool english =
          selected->size() >= 2 &&
          std::tolower(static_cast<unsigned char>((*selected)[0])) == 'e' &&
          std::tolower(static_cast<unsigned char>((*selected)[1])) == 'n';
      const std::vector<std::wstring> lines =
          english ? std::vector<std::wstring>{L"Kotoha OCR 123",
                                              L"Layout sample 456"}
                  : std::vector<std::wstring>{L"123 456", L"789 012"};
      const std::vector<uint8_t> image = MakeSyntheticBmp(lines);
      Check(!image.empty(), "synthetic BMP fixture is created");

      std::string recognized;
      const int status = Recognize(image, KOTOHA_IMAGE_TEXT_MAX_BYTES,
                                   *selected, KOTOHA_IMAGE_TEXT_MAX_PIXELS,
                                   &recognized);
      Check(status == KOTOHA_IMAGE_TEXT_OK,
            "synthetic image recognition returns text");
      const std::string normalized = NormalizeText(recognized);
      const std::string first = english ? "kotohaocr123" : "123456";
      const std::string second = english ? "layoutsample456" : "789012";
      const size_t first_at = normalized.find(first);
      Check(first_at != std::string::npos &&
                normalized.find(second, first_at) != std::string::npos,
            "synthetic image recognition returns both expected lines");

      Check(Recognize(image, KOTOHA_IMAGE_TEXT_MAX_BYTES, "zz",
                      KOTOHA_IMAGE_TEXT_MAX_PIXELS,
                      nullptr) == KOTOHA_IMAGE_TEXT_LANGUAGE_UNAVAILABLE,
            "unavailable OCR language fails closed");
      Check(Recognize(image, image.size() - 1, *selected,
                      KOTOHA_IMAGE_TEXT_MAX_PIXELS,
                      nullptr) == KOTOHA_IMAGE_TEXT_TOO_LARGE,
            "oversize input bytes fail closed");
      Check(Recognize(image, KOTOHA_IMAGE_TEXT_MAX_BYTES, *selected, 100,
                      nullptr) == KOTOHA_IMAGE_TEXT_TOO_LARGE,
            "oversize decoded raster fails closed");

      const std::vector<uint8_t> malformed{1, 2, 3};
      Check(Recognize(malformed, KOTOHA_IMAGE_TEXT_MAX_BYTES, *selected,
                      KOTOHA_IMAGE_TEXT_MAX_PIXELS,
                      nullptr) == KOTOHA_IMAGE_TEXT_FAILED,
            "malformed image bytes fail closed");

      const std::vector<uint8_t> blank = MakeSyntheticBmp({});
      Check(Recognize(blank, KOTOHA_IMAGE_TEXT_MAX_BYTES, *selected,
                      KOTOHA_IMAGE_TEXT_MAX_PIXELS,
                      nullptr) == KOTOHA_IMAGE_TEXT_NO_TEXT_RECOGNIZED,
            "blank image reports no recognized text");
    }
  } catch (...) {
    Check(false, "Windows OCR runtime initialization");
  }

  if (failures != 0) {
    std::fprintf(stderr, "Windows image text recognition: %d failure(s)\n",
                 failures);
    return 1;
  }
  std::printf("Windows image text recognition tests passed\n");
  return 0;
}
