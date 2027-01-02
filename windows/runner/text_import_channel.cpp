#include "text_import_channel.h"

#include <flutter/flutter_engine.h>

#include "image_text_recognition.h"

#include <cstdint>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

struct TextImportChannel::State {
  explicit State(flutter::FlutterEngine* engine_in) : engine(engine_in) {}

  std::mutex mutex;
  flutter::FlutterEngine* engine;
};

namespace {

const flutter::EncodableValue* Lookup(const flutter::EncodableMap& map,
                                      const char* key) {
  const auto found = map.find(flutter::EncodableValue(key));
  return found == map.end() ? nullptr : &found->second;
}

const char* FailureCode(int status) {
  switch (status) {
    case KOTOHA_IMAGE_TEXT_TOO_LARGE:
      return "too_large";
    case KOTOHA_IMAGE_TEXT_LANGUAGE_UNAVAILABLE:
      return "image_language_unavailable";
    case KOTOHA_IMAGE_TEXT_NO_TEXT_RECOGNIZED:
      return "no_text_recognized";
    default:
      return "image_recognition_failed";
  }
}

const char* FailureMessage(int status) {
  switch (status) {
    case KOTOHA_IMAGE_TEXT_TOO_LARGE:
      return "Image exceeds the import size limit.";
    case KOTOHA_IMAGE_TEXT_LANGUAGE_UNAVAILABLE:
      return "Source language is unavailable for image recognition.";
    case KOTOHA_IMAGE_TEXT_NO_TEXT_RECOGNIZED:
      return "No text was recognized in the image.";
    default:
      return "Image text recognition failed.";
  }
}

void Fail(flutter::MethodResult<flutter::EncodableValue>* result, int status) {
  result->Error(FailureCode(status), FailureMessage(status));
}

}  // namespace

TextImportChannel::TextImportChannel(flutter::FlutterEngine* engine)
    : state_(std::make_shared<State>(engine)),
      channel_(engine->messenger(), "org.kotoha/text_import",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { Handle(call, std::move(result)); });
}

TextImportChannel::~TextImportChannel() {
  channel_.SetMethodCallHandler(nullptr);
  std::lock_guard<std::mutex> lock(state_->mutex);
  state_->engine = nullptr;
}

void TextImportChannel::Handle(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() != "recognizeImageBytes") {
    result->NotImplemented();
    return;
  }
  const flutter::EncodableValue* arguments = call.arguments();
  if (arguments == nullptr ||
      !std::holds_alternative<flutter::EncodableMap>(*arguments)) {
    Fail(result.get(), KOTOHA_IMAGE_TEXT_FAILED);
    return;
  }
  const auto& map = std::get<flutter::EncodableMap>(*arguments);
  const flutter::EncodableValue* bytes_value = Lookup(map, "bytes");
  const flutter::EncodableValue* max_value = Lookup(map, "maxBytes");
  const flutter::EncodableValue* language_value = Lookup(map, "sourceLanguage");
  if (bytes_value == nullptr ||
      !std::holds_alternative<std::vector<uint8_t>>(*bytes_value) ||
      max_value == nullptr || language_value == nullptr ||
      !std::holds_alternative<std::string>(*language_value)) {
    Fail(result.get(), KOTOHA_IMAGE_TEXT_FAILED);
    return;
  }
  const auto max_bytes_value = max_value->TryGetLongValue();
  if (!max_bytes_value || *max_bytes_value < 1 ||
      *max_bytes_value > static_cast<int64_t>(KOTOHA_IMAGE_TEXT_MAX_BYTES)) {
    Fail(result.get(), KOTOHA_IMAGE_TEXT_FAILED);
    return;
  }
  const std::string& language = std::get<std::string>(*language_value);
  if (language.size() > 64) {
    Fail(result.get(), KOTOHA_IMAGE_TEXT_FAILED);
    return;
  }
  std::shared_ptr<std::vector<uint8_t>> selected_bytes;
  std::shared_ptr<State> state;
  size_t bytes_limit = 0;
  std::string language_copy;
  auto shared_result =
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(
          std::move(result));
  try {
    selected_bytes = std::make_shared<std::vector<uint8_t>>(
        std::get<std::vector<uint8_t>>(*bytes_value));
    state = state_;
    bytes_limit = static_cast<size_t>(*max_bytes_value);
    language_copy = language;
  } catch (...) {
    Fail(shared_result.get(), KOTOHA_IMAGE_TEXT_FAILED);
    return;
  }

  auto task = [state, shared_result, selected_bytes = std::move(selected_bytes),
               bytes_limit, language = std::move(language_copy)]() {
    char* output = nullptr;
    size_t output_length = 0;
    int status = KOTOHA_IMAGE_TEXT_FAILED;
    std::string text;
    try {
      status = KotohaRecognizeImageText(
          selected_bytes->data(), selected_bytes->size(), bytes_limit,
          language.data(), language.size(), KOTOHA_IMAGE_TEXT_MAX_PIXELS,
          &output, &output_length);
      if (status == KOTOHA_IMAGE_TEXT_OK && output != nullptr) {
        text.assign(output, output_length);
      } else if (status == KOTOHA_IMAGE_TEXT_OK) {
        status = KOTOHA_IMAGE_TEXT_FAILED;
      }
    } catch (...) {
      status = KOTOHA_IMAGE_TEXT_FAILED;
      text.clear();
    }
    if (output != nullptr) KotohaFreeImageText(output);
    try {
      std::lock_guard<std::mutex> lock(state->mutex);
      if (state->engine == nullptr) return;
      state->engine->PostPlatformThreadTask(
          [shared_result, status, text = std::move(text)]() mutable {
            if (status == KOTOHA_IMAGE_TEXT_OK) {
              shared_result->Success(flutter::EncodableValue(text));
            } else {
              shared_result->Error(FailureCode(status), FailureMessage(status));
            }
          });
    } catch (...) {
      // Engine teardown or task allocation must not escape the worker thread.
    }
  };

  std::thread worker;
  try {
    worker = std::thread(std::move(task));
  } catch (...) {
    Fail(shared_result.get(), KOTOHA_IMAGE_TEXT_FAILED);
    return;
  }
  try {
    worker.detach();
  } catch (...) {
    if (worker.joinable()) worker.join();
  }
}
