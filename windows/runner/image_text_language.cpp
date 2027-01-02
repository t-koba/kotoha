#include "image_text_language.h"

#include <algorithm>
#include <cctype>

namespace kotoha {
namespace {

std::string NormalizeTag(const std::string& value) {
  size_t begin = 0;
  while (begin < value.size() &&
         std::isspace(static_cast<unsigned char>(value[begin]))) {
    ++begin;
  }
  size_t end = value.size();
  while (end > begin &&
         std::isspace(static_cast<unsigned char>(value[end - 1]))) {
    --end;
  }
  std::string normalized = value.substr(begin, end - begin);
  for (char& character : normalized) {
    if (character == '_') {
      character = '-';
    } else {
      character = static_cast<char>(
          std::tolower(static_cast<unsigned char>(character)));
    }
  }
  return normalized;
}

std::string BaseTag(const std::string& normalized) {
  return normalized.substr(0, normalized.find('-'));
}

}  // namespace

std::optional<std::string> MatchImageTextLanguage(
    const std::string& source_language,
    const std::vector<std::string>& installed_languages) {
  const std::string requested = NormalizeTag(source_language);
  if (requested.empty()) return std::nullopt;
  std::vector<std::string> sorted = installed_languages;
  std::sort(sorted.begin(), sorted.end());
  for (const std::string& candidate : sorted) {
    if (NormalizeTag(candidate) == requested) return candidate;
  }
  const std::string requested_base = BaseTag(requested);
  if (requested_base.empty()) return std::nullopt;
  std::optional<std::string> unique;
  for (const std::string& candidate : sorted) {
    if (BaseTag(NormalizeTag(candidate)) != requested_base) continue;
    if (unique.has_value()) return std::nullopt;
    unique = candidate;
  }
  return unique;
}

}  // namespace kotoha
