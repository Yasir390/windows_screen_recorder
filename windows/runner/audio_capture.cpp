#include "audio_capture.h"

#include <audioclient.h>
#include <mmdeviceapi.h>

#include <cstdio>
#include <cstring>
#include <vector>

namespace {

// 100-ns units: 200 ms shared-mode buffer.
constexpr REFERENCE_TIME kBufferDuration = 2000000;

template <typename T>
void SafeRelease(T** ptr) {
  if (*ptr) {
    (*ptr)->Release();
    *ptr = nullptr;
  }
}

std::string HrToString(const char* what, HRESULT hr) {
  char buf[128];
  snprintf(buf, sizeof(buf), "%s failed (0x%08lX)", what,
           static_cast<unsigned long>(hr));
  return buf;
}

// Minimal WAV writer that keeps the device's native format (usually 32-bit
// float, WAVE_FORMAT_EXTENSIBLE) and patches the sizes when closed.
class WavWriter {
 public:
  bool Open(const std::wstring& path, const WAVEFORMATEX* fmt) {
    if (_wfopen_s(&file_, path.c_str(), L"wb") != 0 || !file_) {
      file_ = nullptr;
      return false;
    }
    block_align_ = fmt->nBlockAlign;
    const uint32_t fmt_size =
        static_cast<uint32_t>(sizeof(WAVEFORMATEX)) + fmt->cbSize;
    const uint32_t zero = 0;
    fwrite("RIFF", 1, 4, file_);
    fwrite(&zero, 4, 1, file_);  // patched on close
    fwrite("WAVE", 1, 4, file_);
    fwrite("fmt ", 1, 4, file_);
    fwrite(&fmt_size, 4, 1, file_);
    fwrite(fmt, 1, fmt_size, file_);
    fwrite("data", 1, 4, file_);
    data_size_pos_ = ftell(file_);
    fwrite(&zero, 4, 1, file_);  // patched on close
    return true;
  }

  void Write(const BYTE* data, UINT32 frames) {
    if (!file_ || frames == 0) return;
    const size_t bytes = static_cast<size_t>(frames) * block_align_;
    fwrite(data, 1, bytes, file_);
    data_bytes_ += bytes;
  }

  void WriteSilence(UINT32 frames) {
    if (!file_ || frames == 0) return;
    const size_t bytes = static_cast<size_t>(frames) * block_align_;
    if (silence_.size() < bytes) silence_.assign(bytes, 0);
    fwrite(silence_.data(), 1, bytes, file_);
    data_bytes_ += bytes;
  }

  void Close() {
    if (!file_) return;
    const uint32_t data_size = data_bytes_ > 0xFFFFFFF0ull
                                   ? 0xFFFFFFF0u
                                   : static_cast<uint32_t>(data_bytes_);
    const uint32_t riff_size =
        static_cast<uint32_t>(data_size_pos_) + 4 + data_size - 8;
    fseek(file_, 4, SEEK_SET);
    fwrite(&riff_size, 4, 1, file_);
    fseek(file_, data_size_pos_, SEEK_SET);
    fwrite(&data_size, 4, 1, file_);
    fclose(file_);
    file_ = nullptr;
  }

  ~WavWriter() { Close(); }

 private:
  FILE* file_ = nullptr;
  long data_size_pos_ = 0;
  uint64_t data_bytes_ = 0;
  WORD block_align_ = 0;
  std::vector<BYTE> silence_;
};

}  // namespace

AudioCapture::~AudioCapture() { Stop(); }

bool AudioCapture::Start(const std::wstring& wav_path, bool loopback,
                         std::string* error) {
  Stop();
  stop_requested_ = false;
  {
    std::lock_guard<std::mutex> lock(init_mutex_);
    init_done_ = false;
    init_ok_ = false;
    init_error_.clear();
  }
  thread_ = std::thread(&AudioCapture::Run, this, wav_path, loopback);

  std::unique_lock<std::mutex> lock(init_mutex_);
  init_cv_.wait(lock, [this] { return init_done_; });
  if (!init_ok_) {
    if (error) *error = init_error_;
    lock.unlock();
    if (thread_.joinable()) thread_.join();
    return false;
  }
  return true;
}

void AudioCapture::Stop() {
  stop_requested_ = true;
  if (thread_.joinable()) thread_.join();
  running_ = false;
}

void AudioCapture::ReportInit(bool ok, const std::string& error) {
  {
    std::lock_guard<std::mutex> lock(init_mutex_);
    init_done_ = true;
    init_ok_ = ok;
    init_error_ = error;
  }
  init_cv_.notify_all();
}

void AudioCapture::Run(std::wstring wav_path, bool loopback) {
  HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const bool com_ok = SUCCEEDED(hr);

  IMMDeviceEnumerator* enumerator = nullptr;
  IMMDevice* device = nullptr;
  IAudioClient* client = nullptr;
  IAudioCaptureClient* capture = nullptr;
  // Loopback only delivers packets while something is playing, so we keep a
  // silent render stream open on the same device to get a continuous clock.
  IAudioClient* render_client = nullptr;
  IAudioRenderClient* render = nullptr;
  WAVEFORMATEX* fmt = nullptr;
  WavWriter wav;
  std::string error;
  bool ok = false;

  do {
    hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                          __uuidof(IMMDeviceEnumerator),
                          reinterpret_cast<void**>(&enumerator));
    if (FAILED(hr)) { error = HrToString("MMDeviceEnumerator", hr); break; }

    hr = enumerator->GetDefaultAudioEndpoint(loopback ? eRender : eCapture,
                                             eConsole, &device);
    if (FAILED(hr)) {
      error = loopback ? "No speaker/headphone device found"
                       : "No microphone found";
      break;
    }

    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                          reinterpret_cast<void**>(&client));
    if (FAILED(hr)) { error = HrToString("Activate", hr); break; }

    hr = client->GetMixFormat(&fmt);
    if (FAILED(hr)) { error = HrToString("GetMixFormat", hr); break; }

    hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                            loopback ? AUDCLNT_STREAMFLAGS_LOOPBACK : 0,
                            kBufferDuration, 0, fmt, nullptr);
    if (FAILED(hr)) { error = HrToString("Initialize", hr); break; }

    hr = client->GetService(__uuidof(IAudioCaptureClient),
                            reinterpret_cast<void**>(&capture));
    if (FAILED(hr)) { error = HrToString("GetService", hr); break; }

    if (loopback) {
      if (SUCCEEDED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL,
                                     nullptr,
                                     reinterpret_cast<void**>(&render_client))) &&
          SUCCEEDED(render_client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0,
                                              kBufferDuration, 0, fmt,
                                              nullptr)) &&
          SUCCEEDED(render_client->GetService(
              __uuidof(IAudioRenderClient),
              reinterpret_cast<void**>(&render)))) {
        UINT32 frames = 0;
        BYTE* data = nullptr;
        render_client->GetBufferSize(&frames);
        if (SUCCEEDED(render->GetBuffer(frames, &data))) {
          render->ReleaseBuffer(frames, AUDCLNT_BUFFERFLAGS_SILENT);
        }
        render_client->Start();
      } else {
        // Not fatal: we just fall back to plain loopback.
        SafeRelease(&render);
        SafeRelease(&render_client);
      }
    }

    if (!wav.Open(wav_path, fmt)) { error = "Cannot create audio file"; break; }

    hr = client->Start();
    if (FAILED(hr)) { error = HrToString("Start", hr); break; }
    ok = true;
  } while (false);

  running_ = ok;
  ReportInit(ok, error);

  if (ok) {
    while (!stop_requested_) {
      Sleep(10);

      // Keep the silent render stream fed.
      if (render_client && render) {
        UINT32 size = 0, padding = 0;
        if (SUCCEEDED(render_client->GetBufferSize(&size)) &&
            SUCCEEDED(render_client->GetCurrentPadding(&padding)) &&
            size > padding) {
          BYTE* data = nullptr;
          const UINT32 avail = size - padding;
          if (SUCCEEDED(render->GetBuffer(avail, &data))) {
            render->ReleaseBuffer(avail, AUDCLNT_BUFFERFLAGS_SILENT);
          }
        }
      }

      UINT32 packet = 0;
      while (SUCCEEDED(capture->GetNextPacketSize(&packet)) && packet > 0) {
        BYTE* data = nullptr;
        UINT32 frames = 0;
        DWORD flags = 0;
        if (FAILED(capture->GetBuffer(&data, &frames, &flags, nullptr,
                                      nullptr))) {
          break;
        }
        if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
          wav.WriteSilence(frames);
        } else {
          wav.Write(data, frames);
        }
        capture->ReleaseBuffer(frames);
      }
    }
    client->Stop();
    if (render_client) render_client->Stop();
  }

  wav.Close();
  if (fmt) CoTaskMemFree(fmt);
  SafeRelease(&render);
  SafeRelease(&render_client);
  SafeRelease(&capture);
  SafeRelease(&client);
  SafeRelease(&device);
  SafeRelease(&enumerator);
  running_ = false;
  if (com_ok) CoUninitialize();
}
