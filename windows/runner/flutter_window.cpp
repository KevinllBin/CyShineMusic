#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

#pragma comment(lib, "comctl32.lib")
#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "shell32.lib")

namespace {

constexpr UINT_PTR kFlutterViewSubclassId = 1001;
constexpr DWORD kWindows11Build = 22000;
constexpr DWORD kSystemBackdropBuild = 22621;
constexpr DWORD kDwmwaUseImmersiveDarkModeBefore20H1 = 19;
constexpr DWORD kDwmwaUseImmersiveDarkMode = 20;
constexpr DWORD kDwmwaWindowCornerPreference = 33;
constexpr DWORD kDwmwaSystemBackdropType = 38;
constexpr DWORD kDwmwaMicaEffect = 1029;
constexpr int32_t kDwmwcpDoNotRound = 1;
constexpr int32_t kDwmwcpRound = 2;
constexpr int32_t kDwmsbtNone = 1;
constexpr int32_t kDwmsbtMainWindow = 2;
constexpr int32_t kAccentDisabled = 0;
constexpr int32_t kAccentEnableBlurBehind = 3;
constexpr int32_t kWcaAccentPolicy = 19;
constexpr double kBackdropChromeOpacity = 0.5;

struct AccentPolicy {
  int32_t accent_state;
  int32_t accent_flags;
  uint32_t gradient_color;
  int32_t animation_id;
};

struct WindowCompositionAttribData {
  int32_t attribute;
  void* data;
  size_t size;
};

using SetWindowCompositionAttributeFn =
    BOOL(WINAPI*)(HWND, WindowCompositionAttribData*);
using RtlGetVersionFn = LONG(WINAPI*)(OSVERSIONINFOW*);

DWORD GetWindowsBuildNumber() {
  static const DWORD build = []() -> DWORD {
    HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
    if (!ntdll) return 0;
    auto rtl_get_version = reinterpret_cast<RtlGetVersionFn>(
        GetProcAddress(ntdll, "RtlGetVersion"));
    if (!rtl_get_version) return 0;
    OSVERSIONINFOW info = {};
    info.dwOSVersionInfoSize = sizeof(info);
    if (rtl_get_version(&info) != 0) return 0;
    return info.dwBuildNumber;
  }();
  return build;
}

bool IsWindows11() {
  return GetWindowsBuildNumber() >= kWindows11Build;
}

SetWindowCompositionAttributeFn GetSetWindowCompositionAttribute() {
  static const SetWindowCompositionAttributeFn fn = []() {
    HMODULE user32 = GetModuleHandleW(L"user32.dll");
    if (!user32) return static_cast<SetWindowCompositionAttributeFn>(nullptr);
    return reinterpret_cast<SetWindowCompositionAttributeFn>(
        GetProcAddress(user32, "SetWindowCompositionAttribute"));
  }();
  return fn;
}

bool IsSystemTransparencyEnabled() {
  BOOL composition_enabled = FALSE;
  if (FAILED(DwmIsCompositionEnabled(&composition_enabled)) ||
      !composition_enabled) {
    return false;
  }
  DWORD enabled = 1;
  DWORD size = sizeof(enabled);
  const LSTATUS status = RegGetValueW(
      HKEY_CURRENT_USER,
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
      L"EnableTransparency", RRF_RT_REG_DWORD, nullptr, &enabled, &size);
  if (status == ERROR_SUCCESS) {
    return enabled != 0;
  }
  return true;
}

uint32_t ArgbToAbgr(uint32_t argb) {
  const uint32_t a = (argb >> 24) & 0xFF;
  const uint32_t r = (argb >> 16) & 0xFF;
  const uint32_t g = (argb >> 8) & 0xFF;
  const uint32_t b = argb & 0xFF;
  return (a << 24) | (b << 16) | (g << 8) | r;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int required = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
      static_cast<int>(utf8.size()), nullptr, 0);
  if (required <= 0) return {};
  std::wstring wide(static_cast<size_t>(required), L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                      static_cast<int>(utf8.size()), wide.data(), required);
  return wide;
}

bool MoveFileToRecycleBin(HWND hwnd, const std::string& utf8_path,
                          int* error_code_out, std::string* error_key_out) {
  std::wstring wide_path = Utf8ToWide(utf8_path);
  if (wide_path.empty()) {
    *error_code_out = ERROR_INVALID_NAME;
    *error_key_out = "INVALID_PATH";
    return false;
  }
  std::replace(wide_path.begin(), wide_path.end(), L'/', L'\\');

  const DWORD full_len = GetFullPathNameW(wide_path.c_str(), 0, nullptr, nullptr);
  std::wstring full_path = wide_path;
  if (full_len > 0) {
    std::wstring buffer(static_cast<size_t>(full_len), L'\0');
    const DWORD written =
        GetFullPathNameW(wide_path.c_str(), full_len, buffer.data(), nullptr);
    if (written > 0 && written < full_len) {
      buffer.resize(static_cast<size_t>(written));
      full_path = std::move(buffer);
    }
  }

  const DWORD attrs = GetFileAttributesW(full_path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    const DWORD last_err = GetLastError();
    if (last_err == ERROR_FILE_NOT_FOUND || last_err == ERROR_PATH_NOT_FOUND) {
      return true;
    }
  }

  // SHFileOperationW requires a double-null-terminated string.
  std::vector<wchar_t> from_buf(full_path.begin(), full_path.end());
  from_buf.push_back(L'\0');
  from_buf.push_back(L'\0');

  SHFILEOPSTRUCTW op = {};
  op.hwnd = hwnd;
  op.wFunc = FO_DELETE;
  op.pFrom = from_buf.data();
  op.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT;

  const int res = SHFileOperationW(&op);
  if (res == 0 && !op.fAnyOperationsAborted) {
    if (GetFileAttributesW(full_path.c_str()) == INVALID_FILE_ATTRIBUTES) {
      return true;
    }
    *error_code_out = ERROR_ACCESS_DENIED;
    *error_key_out = "TRASH_INCOMPLETE";
    return false;
  }

  *error_code_out = res;
  if (op.fAnyOperationsAborted) {
    *error_key_out = "TRASH_ABORTED";
  } else if (res == ERROR_SHARING_VIOLATION || res == ERROR_LOCK_VIOLATION) {
    *error_key_out = "SHARING_VIOLATION";
  } else if (res == ERROR_ACCESS_DENIED) {
    *error_key_out = "ACCESS_DENIED";
  } else {
    *error_key_out = "TRASH_FAILED";
  }
  return false;
}

LRESULT CALLBACK FlutterViewSubclassProc(HWND hwnd, UINT message, WPARAM wparam,
                                         LPARAM lparam, UINT_PTR subclass_id,
                                         DWORD_PTR ref_data) {
  if (message == WM_NCHITTEST) {
    HWND parent = reinterpret_cast<HWND>(ref_data);
    if (parent && !IsZoomed(parent)) {
      RECT rect;
      if (GetWindowRect(parent, &rect)) {
        const int x = GET_X_LPARAM(lparam);
        const int y = GET_Y_LPARAM(lparam);
        const int border = 6;
        if (x < rect.left + border || x > rect.right - border ||
            y < rect.top + border || y > rect.bottom - border) {
          return HTTRANSPARENT;
        }
      }
    }
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterDesktopWindowChannel();
  HWND child_hwnd = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(child_hwnd);
  SetWindowSubclass(child_hwnd, FlutterViewSubclassProc, kFlutterViewSubclassId,
                    reinterpret_cast<DWORD_PTR>(GetHandle()));

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::RegisterDesktopWindowChannel() {
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "cy_shine_music/desktop_window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND hwnd = GetHandle();
        if (!hwnd) {
          result->Success();
          return;
        }
        const auto& method = call.method_name();
        if (method == "enableFrameless") {
          if (!frameless_) {
            frameless_ = true;
            ApplyWindowStyle(hwnd);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "setBackdrop") {
          bool enabled = false;
          bool dark = false;
          uint32_t tint_argb = 0;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (auto it = args->find(flutter::EncodableValue("enabled"));
                it != args->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) {
                enabled = *v;
              }
            }
            if (auto it = args->find(flutter::EncodableValue("dark"));
                it != args->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) {
                dark = *v;
              }
            }
            if (auto it = args->find(flutter::EncodableValue("tint"));
                it != args->end()) {
              if (const auto* v = std::get_if<int32_t>(&it->second)) {
                tint_argb = static_cast<uint32_t>(*v);
              } else if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
                tint_argb = static_cast<uint32_t>(*v64);
              }
            }
          }
          const bool supported =
              IsSystemTransparencyEnabled() &&
              (IsWindows11() || GetSetWindowCompositionAttribute() != nullptr);
          backdrop_enabled_ = enabled && supported;
          dark_mode_set_ = true;
          dark_mode_ = dark;
          backdrop_tint_argb_ = tint_argb;
          ApplyWindowStyle(hwnd);
          if (backdrop_enabled_) {
            result->Success(flutter::EncodableValue(kBackdropChromeOpacity));
          } else {
            result->Success();
          }
        } else if (method == "startDragging") {
          ReleaseCapture();
          SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success();
        } else if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
        } else if (method == "maximizeOrRestore") {
          const bool was_maximized = IsZoomed(hwnd) != 0;
          ShowWindow(hwnd, was_maximized ? SW_RESTORE : SW_MAXIMIZE);
          result->Success(flutter::EncodableValue(!was_maximized));
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != 0));
        } else if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "moveToTrash") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          std::string path;
          if (args) {
            auto it = args->find(flutter::EncodableValue("path"));
            if (it != args->end()) {
              if (const auto* value = std::get_if<std::string>(&it->second)) {
                path = *value;
              }
            }
          }
          if (path.empty()) {
            result->Error("INVALID_PATH", "Empty file path");
            return;
          }
          int error_code = 0;
          std::string error_key;
          if (MoveFileToRecycleBin(hwnd, path, &error_code, &error_key)) {
            result->Success(flutter::EncodableValue(true));
          } else {
            result->Error(error_key,
                          "SHFileOperationW failed with code " +
                              std::to_string(error_code),
                          flutter::EncodableValue(error_code));
          }
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::ApplyWindowStyle(HWND hwnd) {
  if (!hwnd) return;
  const DWORD build = GetWindowsBuildNumber();
  const bool win11 = build >= kWindows11Build;
  const bool use_mica = backdrop_enabled_ && win11;
  const bool use_win10_blur = backdrop_enabled_ && !win11;

  // An extended frame is filled opaque on Windows 10, which would cover the
  // composition accent blur; Windows 11 Mica needs full-window margins (-1).
  MARGINS margins = {0, 0, 0, 0};
  if (use_mica) {
    margins = {-1, -1, -1, -1};
  } else if (frameless_ && !use_win10_blur) {
    margins = {0, 0, 1, 0};
  }
  DwmExtendFrameIntoClientArea(hwnd, &margins);

  if (win11) {
    const int32_t corner_pref =
        IsZoomed(hwnd) ? kDwmwcpDoNotRound : kDwmwcpRound;
    DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &corner_pref,
                          sizeof(corner_pref));
    if (build >= kSystemBackdropBuild) {
      const int32_t backdrop = use_mica ? kDwmsbtMainWindow : kDwmsbtNone;
      DwmSetWindowAttribute(hwnd, kDwmwaSystemBackdropType, &backdrop,
                            sizeof(backdrop));
    } else {
      const BOOL mica = use_mica ? TRUE : FALSE;
      DwmSetWindowAttribute(hwnd, kDwmwaMicaEffect, &mica, sizeof(mica));
    }
  }

  if (dark_mode_set_ && build >= 17763) {
    const DWORD dark_attr = build >= 18985 ? kDwmwaUseImmersiveDarkMode
                                           : kDwmwaUseImmersiveDarkModeBefore20H1;
    const BOOL dark = dark_mode_ ? TRUE : FALSE;
    DwmSetWindowAttribute(hwnd, dark_attr, &dark, sizeof(dark));
  }

  // DWM draws native caption buttons into an extended frame under a hidden
  // title bar; clearing WS_SYSMENU hides them while Mica is active.
  const bool hide_sysmenu = frameless_ && use_mica;
  LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
  const LONG_PTR next_style = hide_sysmenu
                                  ? (style & ~static_cast<LONG_PTR>(WS_SYSMENU))
                                  : (style | static_cast<LONG_PTR>(WS_SYSMENU));
  if (next_style != style) {
    SetWindowLongPtrW(hwnd, GWL_STYLE, next_style);
  }

  if (auto set_composition = GetSetWindowCompositionAttribute()) {
    AccentPolicy policy = {};
    policy.accent_state =
        use_win10_blur ? kAccentEnableBlurBehind : kAccentDisabled;
    policy.accent_flags = 2;
    policy.gradient_color =
        use_win10_blur ? ArgbToAbgr(backdrop_tint_argb_) : 0;
    policy.animation_id = 0;
    WindowCompositionAttribData data = {};
    data.attribute = kWcaAccentPolicy;
    data.data = &policy;
    data.size = sizeof(policy);
    set_composition(hwnd, &data);
  }

  SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOMOVE | SWP_NOSIZE |
                   SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

void FlutterWindow::OnDestroy() {
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Handle frameless non-client area calculation before Flutter processes it
  // so Windows 11 native rounded corners, drop shadow, and resize borders stay
  // intact while hiding the standard title bar.
  if (frameless_ && message == WM_NCCALCSIZE && wparam == TRUE) {
    if (IsZoomed(hwnd)) {
      auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
      MONITORINFO mi = {sizeof(MONITORINFO)};
      if (GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                         &mi)) {
        params->rgrc[0] = mi.rcWork;
      }
    }
    return 0;
  }

  if (frameless_ && message == WM_NCHITTEST && !IsZoomed(hwnd)) {
    RECT rect;
    if (GetWindowRect(hwnd, &rect)) {
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      const int border = 6;
      const bool left = x >= rect.left && x < rect.left + border;
      const bool right = x <= rect.right && x > rect.right - border;
      const bool top = y >= rect.top && y < rect.top + border;
      const bool bottom = y <= rect.bottom && y > rect.bottom - border;

      if (top && left) return HTTOPLEFT;
      if (top && right) return HTTOPRIGHT;
      if (bottom && left) return HTBOTTOMLEFT;
      if (bottom && right) return HTBOTTOMRIGHT;
      if (left) return HTLEFT;
      if (right) return HTRIGHT;
      if (top) return HTTOP;
      if (bottom) return HTBOTTOM;
    }
  }

  if (message == WM_GETMINMAXINFO) {
    auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
    const UINT dpi = GetDpiForWindow(hwnd);
    const double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
    info->ptMinTrackSize.x = static_cast<LONG>(860 * scale);
    info->ptMinTrackSize.y = static_cast<LONG>(560 * scale);
    return 0;
  }

  if (message == WM_SIZE && frameless_ && IsWindows11() &&
      (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED)) {
    const int32_t corner_pref =
        wparam == SIZE_MAXIMIZED ? kDwmwcpDoNotRound : kDwmwcpRound;
    DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &corner_pref,
                          sizeof(corner_pref));
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
