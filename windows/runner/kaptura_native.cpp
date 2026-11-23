#include "kaptura_native.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <string>
#include <vector>

#include "utils.h"

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int len = MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                      static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      out.data(), len);
  return out;
}

const EncodableValue* Arg(const EncodableMap& map, const char* key) {
  auto it = map.find(EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

std::string StringArg(const EncodableMap& map, const char* key) {
  const EncodableValue* v = Arg(map, key);
  if (v && std::holds_alternative<std::string>(*v)) {
    return std::get<std::string>(*v);
  }
  return std::string();
}

bool BoolArg(const EncodableMap& map, const char* key) {
  const EncodableValue* v = Arg(map, key);
  return v && std::holds_alternative<bool>(*v) && std::get<bool>(*v);
}

int64_t IntArg(const EncodableMap& map, const char* key) {
  const EncodableValue* v = Arg(map, key);
  if (!v) return 0;
  if (std::holds_alternative<int32_t>(*v)) return std::get<int32_t>(*v);
  if (std::holds_alternative<int64_t>(*v)) return std::get<int64_t>(*v);
  return 0;
}

struct EnumContext {
  HWND self;
  RECT screen;
  EncodableList* out;
};

BOOL CALLBACK EnumWindowsProc(HWND hwnd, LPARAM lparam) {
  auto* ctx = reinterpret_cast<EnumContext*>(lparam);
  if (hwnd == ctx->self || !IsWindowVisible(hwnd) || IsIconic(hwnd)) {
    return TRUE;
  }
  if (GetWindow(hwnd, GW_OWNER) != nullptr) return TRUE;
  const LONG_PTR ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
  if (ex & WS_EX_TOOLWINDOW) return TRUE;

  DWORD cloaked = 0;
  if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked,
                                      sizeof(cloaked))) &&
      cloaked != 0) {
    return TRUE;
  }

  const int title_len = GetWindowTextLengthW(hwnd);
  if (title_len <= 0) return TRUE;
  std::wstring title(static_cast<size_t>(title_len) + 1, L'\0');
  GetWindowTextW(hwnd, title.data(), title_len + 1);
  title.resize(static_cast<size_t>(title_len));
  if (title == L"Program Manager") return TRUE;

  RECT rect{};
  if (FAILED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &rect,
                                   sizeof(rect)))) {
    GetWindowRect(hwnd, &rect);
  }
  RECT clipped{};
  if (!IntersectRect(&clipped, &rect, &ctx->screen)) return TRUE;
  if (clipped.right - clipped.left < 80 || clipped.bottom - clipped.top < 60) {
    return TRUE;
  }

  EncodableMap item;
  item[EncodableValue("id")] =
      EncodableValue(static_cast<int64_t>(reinterpret_cast<intptr_t>(hwnd)));
  item[EncodableValue("title")] = EncodableValue(Utf8FromUtf16(title.c_str()));
  item[EncodableValue("x")] = EncodableValue(static_cast<int32_t>(clipped.left));
  item[EncodableValue("y")] = EncodableValue(static_cast<int32_t>(clipped.top));
  item[EncodableValue("width")] =
      EncodableValue(static_cast<int32_t>(clipped.right - clipped.left));
  item[EncodableValue("height")] =
      EncodableValue(static_cast<int32_t>(clipped.bottom - clipped.top));
  ctx->out->push_back(EncodableValue(item));
  return TRUE;
}

RECT PrimaryScreenRect() {
  RECT r{0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
  return r;
}

}  // namespace

KapturaNative::KapturaNative(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "kaptura/native",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleMethodCall(call, std::move(result));
  });
}

KapturaNative::~KapturaNative() {
  UnregisterHotKey(window_, kHotkeyToggleRecord);
  UnregisterHotKey(window_, kHotkeyTogglePause);
  system_audio_.Stop();
  mic_audio_.Stop();
}

void KapturaNative::OnHotkey(int id) {
  channel_->InvokeMethod("onHotkey",
                         std::make_unique<EncodableValue>(id));
}

void KapturaNative::HandleMethodCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  static const EncodableMap kEmpty;
  const EncodableMap& args =
      (call.arguments() && std::holds_alternative<EncodableMap>(*call.arguments()))
          ? std::get<EncodableMap>(*call.arguments())
          : kEmpty;

  if (method == "getScreen") {
    RECT r = PrimaryScreenRect();
    EncodableMap map;
    map[EncodableValue("width")] = EncodableValue(static_cast<int32_t>(r.right));
    map[EncodableValue("height")] =
        EncodableValue(static_cast<int32_t>(r.bottom));
    result->Success(EncodableValue(map));
  } else if (method == "listWindows") {
    EncodableList list;
    EnumContext ctx{window_, PrimaryScreenRect(), &list};
    EnumWindows(EnumWindowsProc, reinterpret_cast<LPARAM>(&ctx));
    result->Success(EncodableValue(list));
  } else if (method == "focusWindow") {
    HWND hwnd = reinterpret_cast<HWND>(static_cast<intptr_t>(IntArg(args, "id")));
    if (IsWindow(hwnd)) {
      if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
      SetForegroundWindow(hwnd);
    }
    result->Success();
  } else if (method == "setExcludeFromCapture") {
    const BOOL ok = SetWindowDisplayAffinity(
        window_, BoolArg(args, "exclude") ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
    result->Success(EncodableValue(ok != FALSE));
  } else if (method == "registerHotkeys") {
    UnregisterHotKey(window_, kHotkeyToggleRecord);
    UnregisterHotKey(window_, kHotkeyTogglePause);
    const UINT mods = MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT;
    const bool rec = RegisterHotKey(window_, kHotkeyToggleRecord, mods, 'R') != FALSE;
    const bool pause = RegisterHotKey(window_, kHotkeyTogglePause, mods, 'P') != FALSE;
    EncodableMap map;
    map[EncodableValue("record")] = EncodableValue(rec);
    map[EncodableValue("pause")] = EncodableValue(pause);
    result->Success(EncodableValue(map));
  } else if (method == "startAudio") {
    EncodableMap map;
    std::string sys_err, mic_err;
    bool sys_ok = false, mic_ok = false;
    if (BoolArg(args, "system")) {
      sys_ok = system_audio_.Start(Utf16FromUtf8(StringArg(args, "systemPath")),
                                   true, &sys_err);
    }
    if (BoolArg(args, "mic")) {
      mic_ok = mic_audio_.Start(Utf16FromUtf8(StringArg(args, "micPath")),
                                false, &mic_err);
    }
    map[EncodableValue("system")] = EncodableValue(sys_ok);
    map[EncodableValue("mic")] = EncodableValue(mic_ok);
    map[EncodableValue("systemError")] = EncodableValue(sys_err);
    map[EncodableValue("micError")] = EncodableValue(mic_err);
    result->Success(EncodableValue(map));
  } else if (method == "moveToRecycleBin") {
    std::wstring from = Utf16FromUtf8(StringArg(args, "path"));
    from.push_back(L'\0');  // SHFileOperation needs a double-null terminator.
    SHFILEOPSTRUCTW op{};
    op.hwnd = window_;
    op.wFunc = FO_DELETE;
    op.pFrom = from.c_str();
    op.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT;
    const int rc = SHFileOperationW(&op);
    result->Success(EncodableValue(rc == 0 && !op.fAnyOperationsAborted));
  } else if (method == "stopAudio") {
    system_audio_.Stop();
    mic_audio_.Stop();
    result->Success();
  } else {
    result->NotImplemented();
  }
}
