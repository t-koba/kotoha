#ifndef RUNNER_IMAGE_TEXT_LANGUAGE_H_
#define RUNNER_IMAGE_TEXT_LANGUAGE_H_

#include <optional>
#include <string>
#include <vector>

namespace kotoha {

// Matches a requested source language to a runtime-reported OCR language only
// when the tag matches exactly or its base code maps to one unique language.
std::optional<std::string> MatchImageTextLanguage(
    const std::string& source_language,
    const std::vector<std::string>& installed_languages);

}  // namespace kotoha

#endif  // RUNNER_IMAGE_TEXT_LANGUAGE_H_
