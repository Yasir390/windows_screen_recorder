#ifndef RUNNER_AUDIO_CAPTURE_H_
#define RUNNER_AUDIO_CAPTURE_H_

#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <mutex>
#include <string>
#include <thread>

// Captures one WASAPI endpoint into a WAV file on a background thread.
//
// loopback = true  -> records what the speakers play (system audio)
// loopback = false -> records the default microphone
class AudioCapture {
 public:
  AudioCapture() = default;
  ~AudioCapture();

  AudioCapture(const AudioCapture&) = delete;
  AudioCapture& operator=(const AudioCapture&) = delete;

  // Starts capturing. Blocks until the device is initialised and returns
  // whether that succeeded. |error| is filled on failure.
  bool Start(const std::wstring& wav_path, bool loopback, std::string* error);

  // Stops capturing and finalises the WAV file. Safe to call when idle.
  void Stop();

  bool running() const { return running_.load(); }

 private:
  void Run(std::wstring wav_path, bool loopback);
  void ReportInit(bool ok, const std::string& error);

  std::thread thread_;
  std::atomic<bool> stop_requested_{false};
  std::atomic<bool> running_{false};

  std::mutex init_mutex_;
  std::condition_variable init_cv_;
  bool init_done_ = false;
  bool init_ok_ = false;
  std::string init_error_;
};

#endif  // RUNNER_AUDIO_CAPTURE_H_
