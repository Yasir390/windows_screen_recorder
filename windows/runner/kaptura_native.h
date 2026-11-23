#ifndef RUNNER_KAPTURA_NATIVE_H_
#define RUNNER_KAPTURA_NATIVE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

#include "audio_capture.h"

// Native helpers exposed to Dart on the "kaptura/native" channel:
// screen/window geometry, capture exclusion, global hotkeys and WASAPI audio.
class KapturaNative {
 public:
  static constexpr int kHotkeyToggleRecord = 1;
  static constexpr int kHotkeyTogglePause = 2;

  KapturaNative(flutter::BinaryMessenger* messenger, HWND window);
  ~KapturaNative();

  // Called from the window procedure for WM_HOTKEY.
  void OnHotkey(int id);

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  AudioCapture system_audio_;
  AudioCapture mic_audio_;
};

#endif  // RUNNER_KAPTURA_NATIVE_H_
