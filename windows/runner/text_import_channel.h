#ifndef RUNNER_TEXT_IMPORT_CHANNEL_H_
#define RUNNER_TEXT_IMPORT_CHANNEL_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

namespace flutter {
class FlutterEngine;
}

// Handles Kotoha's text-import channel in the Windows runner. Image
// recognition keeps selected bytes in memory and uses only OS-installed OCR
// language packs.
class TextImportChannel {
 public:
  explicit TextImportChannel(flutter::FlutterEngine* engine);
  ~TextImportChannel();

  TextImportChannel(const TextImportChannel&) = delete;
  TextImportChannel& operator=(const TextImportChannel&) = delete;

 private:
  struct State;

  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result);

  std::shared_ptr<State> state_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_TEXT_IMPORT_CHANNEL_H_
