#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <dwrite.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <windowsx.h>

#include <algorithm>
#include <cstdint>
#include <cwchar>
#include <optional>
#include <string>
#include <unordered_set>
#include <vector>

#include "desktop_lyrics_window.h"
#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"
#include "windows_shell_integration.h"
#include "windows_smtc.h"

#pragma comment(lib, "comctl32.lib")
#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "dwrite.lib")
#pragma comment(lib, "ole32.lib")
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
constexpr wchar_t kWindowStateRegKey[] = L"Software\\CyshineMusic\\WindowState";
constexpr DWORD kWindowStateVersion = 1;
constexpr int32_t kMinWindowLogicalWidth = 860;
constexpr int32_t kMinWindowLogicalHeight = 560;
constexpr UINT kWmTrayIcon = WM_APP + 101;
constexpr UINT kTrayIconId = 1;
constexpr UINT_PTR kTrayRetryTimerId = 2001;
constexpr UINT kTrayRetryIntervalMs = 2000;
constexpr UINT kTrayCommandBase = 30001;
constexpr DWORD kFirstDarkMenuBuild = 18362;
constexpr int32_t kPreferredAppModeAllowDark = 1;
constexpr wchar_t kActivateWindowMsgName[] = L"CyshineMusic.ActivateWindow";
constexpr wchar_t kAppDisplayName[] = L"CyShineMusic";
constexpr wchar_t kMainWindowPropName[] = L"CyShineMusic.MainWindow";
constexpr UINT kThumbButtonPrevId = 4001;
constexpr UINT kThumbButtonPlayPauseId = 4002;
constexpr UINT kThumbButtonNextId = 4003;
constexpr int kHotKeyBase = 0x4000;
constexpr UINT kWmSmtcButton = WM_APP + 102;
constexpr UINT kWmSmtcSeek = WM_APP + 103;

enum class MediaGlyph { kPrevious, kPlay, kPause, kNext };

using GetSystemMetricsForDpiFn = int(WINAPI*)(int index, UINT dpi);

bool IsTaskbarLightTheme() {
  DWORD light = 0;
  DWORD size = sizeof(light);
  const LSTATUS status = RegGetValueW(
      HKEY_CURRENT_USER,
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
      L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  return status == ERROR_SUCCESS && light != 0;
}

std::wstring ReadLocalizedFontName(IDWriteLocalizedStrings* names,
                                   UINT32 index) {
  UINT32 length = 0;
  if (FAILED(names->GetStringLength(index, &length)) || length == 0) {
    return L"";
  }
  std::wstring buffer(length + 1, L'\0');
  if (FAILED(names->GetString(index, buffer.data(), length + 1))) {
    return L"";
  }
  buffer.resize(length);
  return buffer;
}

flutter::EncodableList EnumerateInstalledSystemFonts() {
  flutter::EncodableList result;
  IDWriteFactory* factory = nullptr;
  if (FAILED(DWriteCreateFactory(
          DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
          reinterpret_cast<IUnknown**>(&factory))) ||
      factory == nullptr) {
    return result;
  }

  IDWriteFontCollection* collection = nullptr;
  if (FAILED(factory->GetSystemFontCollection(&collection, TRUE)) ||
      collection == nullptr) {
    factory->Release();
    return result;
  }

  wchar_t user_locale[LOCALE_NAME_MAX_LENGTH] = {};
  const bool has_user_locale =
      GetUserDefaultLocaleName(user_locale, LOCALE_NAME_MAX_LENGTH) > 0;

  std::unordered_set<std::string> seen_families;
  const UINT32 family_count = collection->GetFontFamilyCount();
  for (UINT32 i = 0; i < family_count; ++i) {
    IDWriteFontFamily* family = nullptr;
    if (FAILED(collection->GetFontFamily(i, &family)) || family == nullptr) {
      continue;
    }

    IDWriteLocalizedStrings* names = nullptr;
    if (SUCCEEDED(family->GetFamilyNames(&names)) && names != nullptr &&
        names->GetCount() > 0) {
      UINT32 en_index = 0;
      BOOL en_exists = FALSE;
      if (FAILED(names->FindLocaleName(L"en-us", &en_index, &en_exists)) ||
          !en_exists) {
        en_index = 0;
      }

      UINT32 display_index = en_index;
      if (has_user_locale) {
        UINT32 local_index = 0;
        BOOL local_exists = FALSE;
        if (SUCCEEDED(names->FindLocaleName(user_locale, &local_index,
                                            &local_exists)) &&
            local_exists) {
          display_index = local_index;
        }
      }

      const std::wstring family_wide = ReadLocalizedFontName(names, en_index);
      const std::wstring display_wide =
          ReadLocalizedFontName(names, display_index);
      const std::string family_utf8 = Utf8FromUtf16(family_wide.c_str());
      const std::string display_utf8 =
          display_wide.empty() ? family_utf8
                               : Utf8FromUtf16(display_wide.c_str());

      if (!family_utf8.empty() && seen_families.insert(family_utf8).second) {
        flutter::EncodableMap entry;
        entry[flutter::EncodableValue("family")] =
            flutter::EncodableValue(family_utf8);
        entry[flutter::EncodableValue("displayName")] =
            flutter::EncodableValue(display_utf8);
        result.push_back(flutter::EncodableValue(std::move(entry)));
      }
    }

    if (names != nullptr) {
      names->Release();
    }
    family->Release();
  }

  collection->Release();
  factory->Release();
  return result;
}

int GetThumbIconSizeForDpi(HWND hwnd, UINT dpi_override) {
  UINT dpi = dpi_override;
  if (dpi == 0 && hwnd != nullptr) {
    dpi = GetDpiForWindow(hwnd);
  }
  static const GetSystemMetricsForDpiFn fn = []() {
    HMODULE user32 = GetModuleHandleW(L"user32.dll");
    if (!user32) return static_cast<GetSystemMetricsForDpiFn>(nullptr);
    return reinterpret_cast<GetSystemMetricsForDpiFn>(
        GetProcAddress(user32, "GetSystemMetricsForDpi"));
  }();
  int metric = 0;
  if (fn != nullptr && dpi > 0) {
    metric = fn(SM_CXSMICON, dpi);
  }
  if (metric <= 0) {
    metric = GetSystemMetrics(SM_CXSMICON);
  }
  return (std::clamp)(metric, 16, 64);
}

bool InsideRect(float u, float v, float x0, float y0, float x1, float y1) {
  return u >= x0 && u <= x1 && v >= y0 && v <= y1;
}

bool InsideTriangle(float u, float v, float x0, float y0, float x1, float y1,
                    float x2, float y2) {
  auto edge = [](float ax, float ay, float bx, float by, float px, float py) {
    return (px - ax) * (by - ay) - (py - ay) * (bx - ax);
  };
  const float d0 = edge(x0, y0, x1, y1, u, v);
  const float d1 = edge(x1, y1, x2, y2, u, v);
  const float d2 = edge(x2, y2, x0, y0, u, v);
  const bool has_neg = (d0 < 0.0f) || (d1 < 0.0f) || (d2 < 0.0f);
  const bool has_pos = (d0 > 0.0f) || (d1 > 0.0f) || (d2 > 0.0f);
  return !(has_neg && has_pos);
}

bool SampleMediaGlyph(MediaGlyph glyph, float u, float v) {
  switch (glyph) {
    case MediaGlyph::kPrevious:
      return InsideRect(u, v, 0.16f, 0.20f, 0.27f, 0.80f) ||
             InsideTriangle(u, v, 0.31f, 0.50f, 0.84f, 0.20f, 0.84f, 0.80f);
    case MediaGlyph::kPlay:
      return InsideTriangle(u, v, 0.24f, 0.16f, 0.84f, 0.50f, 0.24f, 0.84f);
    case MediaGlyph::kPause:
      return InsideRect(u, v, 0.23f, 0.18f, 0.41f, 0.82f) ||
             InsideRect(u, v, 0.59f, 0.18f, 0.77f, 0.82f);
    case MediaGlyph::kNext:
      return InsideTriangle(u, v, 0.16f, 0.20f, 0.69f, 0.50f, 0.16f, 0.80f) ||
             InsideRect(u, v, 0.73f, 0.20f, 0.84f, 0.80f);
  }
  return false;
}

HICON CreateMediaGlyphIcon(MediaGlyph glyph, int size, bool light_foreground) {
  if (size <= 0) return nullptr;
  BITMAPV5HEADER bi = {};
  bi.bV5Size = sizeof(bi);
  bi.bV5Width = size;
  bi.bV5Height = -size;
  bi.bV5Planes = 1;
  bi.bV5BitCount = 32;
  bi.bV5Compression = BI_BITFIELDS;
  bi.bV5RedMask = 0x00FF0000;
  bi.bV5GreenMask = 0x0000FF00;
  bi.bV5BlueMask = 0x000000FF;
  bi.bV5AlphaMask = 0xFF000000;

  void* bits = nullptr;
  HDC screen_dc = GetDC(nullptr);
  HBITMAP color_bmp = CreateDIBSection(
      screen_dc, reinterpret_cast<const BITMAPINFO*>(&bi), DIB_RGB_COLORS,
      &bits, nullptr, 0);
  if (screen_dc != nullptr) {
    ReleaseDC(nullptr, screen_dc);
  }
  if (!color_bmp || !bits) {
    if (color_bmp) DeleteObject(color_bmp);
    return nullptr;
  }

  const uint32_t base_r = light_foreground ? 255u : 31u;
  const uint32_t base_g = light_foreground ? 255u : 31u;
  const uint32_t base_b = light_foreground ? 255u : 31u;
  const float inv_size = 1.0f / static_cast<float>(size);
  auto* pixels = static_cast<uint32_t*>(bits);

  for (int py = 0; py < size; ++py) {
    for (int px = 0; px < size; ++px) {
      int hits = 0;
      for (int sy = 0; sy < 4; ++sy) {
        const float v = (static_cast<float>(py) + (sy + 0.5f) * 0.25f) * inv_size;
        for (int sx = 0; sx < 4; ++sx) {
          const float u =
              (static_cast<float>(px) + (sx + 0.5f) * 0.25f) * inv_size;
          if (SampleMediaGlyph(glyph, u, v)) {
            ++hits;
          }
        }
      }
      const uint32_t alpha = static_cast<uint32_t>((hits * 255 + 8) / 16);
      const uint32_t r = (base_r * alpha + 127u) / 255u;
      const uint32_t g = (base_g * alpha + 127u) / 255u;
      const uint32_t b = (base_b * alpha + 127u) / 255u;
      pixels[static_cast<size_t>(py) * static_cast<size_t>(size) +
             static_cast<size_t>(px)] =
          (alpha << 24) | (r << 16) | (g << 8) | b;
    }
  }

  HBITMAP mask_bmp = CreateBitmap(size, size, 1, 1, nullptr);
  if (!mask_bmp) {
    DeleteObject(color_bmp);
    return nullptr;
  }

  ICONINFO ii = {};
  ii.fIcon = TRUE;
  ii.hbmColor = color_bmp;
  ii.hbmMask = mask_bmp;
  HICON icon = CreateIconIndirect(&ii);
  DeleteObject(mask_bmp);
  DeleteObject(color_bmp);
  return icon;
}

bool TryReadInt64(const flutter::EncodableMap& args, const char* key,
                  int64_t* out) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return false;
  if (const auto* v32 = std::get_if<int32_t>(&it->second)) {
    *out = static_cast<int64_t>(*v32);
    return true;
  }
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
    *out = *v64;
    return true;
  }
  return false;
}

using SetPreferredAppModeFn = int32_t(WINAPI*)(int32_t);
using FlushMenuThemesFn = void(WINAPI*)();

bool ReadRegInt32(HKEY key, const wchar_t* name, int32_t* out) {
  DWORD type = 0;
  DWORD value = 0;
  DWORD size = sizeof(value);
  const LSTATUS status =
      RegQueryValueExW(key, name, nullptr, &type,
                       reinterpret_cast<LPBYTE>(&value), &size);
  if (status != ERROR_SUCCESS || type != REG_DWORD || size != sizeof(value)) {
    return false;
  }
  *out = static_cast<int32_t>(value);
  return true;
}

void WriteRegInt32(HKEY key, const wchar_t* name, int32_t value) {
  const DWORD raw = static_cast<DWORD>(value);
  RegSetValueExW(key, name, 0, REG_DWORD,
                 reinterpret_cast<const BYTE*>(&raw), sizeof(raw));
}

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

std::wstring Utf8ToWideDisplay(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int required = MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (required <= 0) return {};
  std::wstring wide(static_cast<size_t>(required), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      wide.data(), required);
  return wide;
}

template <typename T>
T LyricField(const flutter::EncodableMap& args, const char* name) {
  const auto it = args.find(flutter::EncodableValue(name));
  if (it != args.end()) {
    if (const auto* value = std::get_if<T>(&it->second)) return *value;
  }
  return {};
}

int32_t LyricInt(const flutter::EncodableMap& args, const char* name,
                 int32_t fallback = 0) {
  const auto it = args.find(flutter::EncodableValue(name));
  if (it == args.end()) return fallback;
  if (const auto* value = std::get_if<int32_t>(&it->second)) return *value;
  if (const auto* value = std::get_if<int64_t>(&it->second)) {
    return static_cast<int32_t>(*value);
  }
  return fallback;
}

DesktopLyricsData ParseDesktopLyrics(const flutter::EncodableMap& args) {
  DesktopLyricsData data;
  data.title = Utf8ToWideDisplay(LyricField<std::string>(args, "title"));
  data.artist = Utf8ToWideDisplay(LyricField<std::string>(args, "artist"));
  data.clear_cover = LyricField<bool>(args, "clearCover");
  data.two_lines = LyricField<bool>(args, "twoLines");
  data.preview = LyricField<bool>(args, "preview");
  data.advance = LyricField<bool>(args, "advance");
  data.switched = LyricField<bool>(args, "switched");
  data.has_lyrics = LyricField<bool>(args, "hasLyrics");
  data.text = Utf8ToWideDisplay(LyricField<std::string>(args, "text"));
  data.subtitle = Utf8ToWideDisplay(LyricField<std::string>(args, "subtitle"));
  data.font = Utf8ToWideDisplay(LyricField<std::string>(args, "font"));
  data.position_ms = LyricInt(args, "positionMs", -1);
  data.line_start_ms = LyricInt(args, "lineStartMs", 0);
  data.line_end_ms = LyricInt(args, "lineEndMs", 0);
  data.line_key = LyricInt(args, "lineKey", -1);
  data.next_line_key = LyricInt(args, "nextLineKey", -1);
  data.word_ends = LyricField<std::vector<int32_t>>(args, "wordEnds");
  data.word_starts = LyricField<std::vector<int32_t>>(args, "wordStarts");
  data.word_stops = LyricField<std::vector<int32_t>>(args, "wordStops");
  data.progress = LyricField<double>(args, "progress");
  data.size = std::clamp(LyricInt(args, "size"), 18, 60);
  data.top = static_cast<uint32_t>(LyricInt(args, "top"));
  data.bottom = static_cast<uint32_t>(LyricInt(args, "bottom"));
  const std::string alignment = LyricField<std::string>(args, "alignment");
  if (alignment == "center") {
    data.alignment = DesktopLyricsAlignment::kCenter;
  } else if (alignment == "right") {
    data.alignment = DesktopLyricsAlignment::kRight;
  } else {
    data.alignment = DesktopLyricsAlignment::kLeft;
  }
  if (const auto it = args.find(flutter::EncodableValue("stroke"));
      it != args.end()) {
    if (const auto* value = std::get_if<bool>(&it->second)) {
      data.stroke = *value;
    }
  }
  data.locked = LyricField<bool>(args, "locked");
  data.playing = LyricField<bool>(args, "playing");
  data.can_play = LyricField<bool>(args, "canPlay");
  data.previous = LyricField<bool>(args, "previous");
  data.next = LyricField<bool>(args, "next");
  return data;
}

// Win32 menus treat '&' as a mnemonic prefix, so double literal ampersands.
std::wstring EscapeWin32MenuLabel(const std::wstring& label) {
  std::wstring escaped;
  escaped.reserve(label.size());
  for (wchar_t ch : label) {
    if (ch == L'&') {
      escaped.push_back(L'&');
    }
    escaped.push_back(ch);
  }
  return escaped;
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
    if (parent && !IsZoomed(parent) &&
        (GetWindowLongPtrW(parent, GWL_STYLE) & WS_THICKFRAME)) {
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

void FlutterWindow::SetInitialAudioPath(std::string path) {
  pending_audio_path_ = std::move(path);
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  HWND hwnd = GetHandle();
  if (hwnd) {
    SetPropW(hwnd, kMainWindowPropName, reinterpret_cast<HANDLE>(1));
    smtc_ = std::make_unique<WindowsSmtc>();
    smtc_->Initialize(hwnd, kWmSmtcButton, kWmSmtcSeek);
  }
  RestoreWindowBounds(hwnd);
  taskbar_created_msg_ = RegisterWindowMessageW(L"TaskbarCreated");
  taskbar_button_created_msg_ = RegisterWindowMessageW(L"TaskbarButtonCreated");
  activate_window_msg_ = RegisterWindowMessageW(kActivateWindowMsgName);
  if (hwnd) {
    // Allow Shell/Explorer (medium integrity) to deliver taskbar thumbnail
    // button clicks (WM_COMMAND / THBN_CLICKED), tray callbacks, taskbar
    // recreation notices, and single-instance activation even when this app
    // runs elevated.
    ChangeWindowMessageFilterEx(hwnd, WM_COMMAND, MSGFLT_ALLOW, nullptr);
    ChangeWindowMessageFilterEx(hwnd, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
    ChangeWindowMessageFilterEx(hwnd, kWmTrayIcon, MSGFLT_ALLOW, nullptr);
    if (taskbar_created_msg_ != 0) {
      ChangeWindowMessageFilterEx(hwnd, taskbar_created_msg_, MSGFLT_ALLOW,
                                  nullptr);
    }
    if (taskbar_button_created_msg_ != 0) {
      ChangeWindowMessageFilterEx(hwnd, taskbar_button_created_msg_,
                                  MSGFLT_ALLOW, nullptr);
    }
    if (activate_window_msg_ != 0) {
      ChangeWindowMessageFilterEx(hwnd, activate_window_msg_, MSGFLT_ALLOW,
                                  nullptr);
    }
  }
  InitializeDarkMenus();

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
  RegisterAudioIntentChannel();
  HWND child_hwnd = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(child_hwnd);
  SetWindowSubclass(child_hwnd, FlutterViewSubclassProc, kFlutterViewSubclassId,
                    reinterpret_cast<DWORD_PTR>(GetHandle()));

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    HWND hwnd = GetHandle();
    if (hwnd && restore_maximized_) {
      ShowWindow(hwnd, SW_SHOWMAXIMIZED);
    } else {
      this->Show();
    }
    shown_ = true;
    if (hwnd) {
      if (!IsZoomed(hwnd) && !IsIconic(hwnd)) {
        UpdateNormalRect(hwnd);
      }
      if (frameless_ && IsWindows11()) {
        const int32_t corner_pref =
            IsZoomed(hwnd) ? kDwmwcpDoNotRound : kDwmwcpRound;
        DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &corner_pref,
                              sizeof(corner_pref));
      }
      NotifyMaximizedChanged(IsZoomed(hwnd) != 0);
      NotifyWindowVisibilityChanged(IsWindowRenderVisible(hwnd));
      InitializeTaskbarList(hwnd);
      ApplyTaskbarPlayback(hwnd);
    }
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
          if (!fullscreen_) {
            ReleaseCapture();
            SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          }
          result->Success();
        } else if (method == "registerHotKey" || method == "unregisterHotKey") {
          // The low byte is the virtual key, the next nibble the MOD_* flags.
          const auto* code = std::get_if<int32_t>(call.arguments());
          if (!code || *code < 0x100 || *code > 0xfff || !(*code & 0xff)) {
            result->Error("invalid_hotkey", "Invalid shortcut");
            return;
          }
          const int id = kHotKeyBase + *code;
          if (method == "registerHotKey") {
            if (!hot_keys_.count(id) &&
                RegisterHotKey(hwnd, id, (*code >> 8) | MOD_NOREPEAT,
                               *code & 0xff)) {
              hot_keys_.insert(id);
            }
            result->Success(flutter::EncodableValue(hot_keys_.count(id) != 0));
          } else {
            if (hot_keys_.erase(id)) UnregisterHotKey(hwnd, id);
            result->Success();
          }
        } else if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
        } else if (method == "maximizeOrRestore") {
          if (fullscreen_) SetFullscreen(hwnd, false);
          ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != 0));
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsWindowMaximized(hwnd)));
        } else if (method == "setFullscreen") {
          if (const auto* value = std::get_if<bool>(call.arguments())) {
            SetFullscreen(hwnd, *value);
          }
          result->Success();
        } else if (method == "isWindowVisible") {
          const bool visible = !shown_ || IsWindowRenderVisible(hwnd);
          result->Success(flutter::EncodableValue(visible));
        } else if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "setMinimizeOnExit") {
          if (const auto* value = std::get_if<bool>(call.arguments())) {
            minimize_on_exit_ = *value;
          }
          result->Success();
        } else if (method == "desktopLyrics") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            desktop_lyrics_.reset();
            result->Success();
            return;
          }
          if (!desktop_lyrics_) {
            desktop_lyrics_ = std::make_unique<DesktopLyricsWindow>(
                hwnd, [this](const char* action) {
                  if (window_channel_) {
                    window_channel_->InvokeMethod(
                        "lyricsAction",
                        std::make_unique<flutter::EncodableValue>(action));
                  }
                });
          }
          if (!desktop_lyrics_->Update(ParseDesktopLyrics(*args))) {
            desktop_lyrics_.reset();
            result->Error("lyrics_failed", "Could not display desktop lyrics");
            return;
          }
          result->Success(flutter::EncodableValue(
              desktop_lyrics_->needs_progress()));
        } else if (method == "desktopLyricsCover") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (desktop_lyrics_ && args) {
            desktop_lyrics_->SetCover(
                LyricInt(*args, "width"), LyricInt(*args, "height"),
                LyricField<std::vector<uint8_t>>(*args, "rgba"));
          }
          result->Success();
        } else if (method == "desktopLyricsProgress") {
          const auto* progress = std::get_if<double>(call.arguments());
          if (desktop_lyrics_ && progress &&
              !desktop_lyrics_->SetProgress(*progress)) {
            result->Error("lyrics_failed", "Could not advance desktop lyrics");
            return;
          }
          result->Success();
        } else if (method == "updateTray") {
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (auto it = args->find(flutter::EncodableValue("tooltip"));
                it != args->end()) {
              if (const auto* tip = std::get_if<std::string>(&it->second)) {
                const std::wstring wide_tip = Utf8ToWideDisplay(*tip);
                tray_tooltip_ =
                    wide_tip.empty() ? kAppDisplayName : wide_tip;
              }
            }
            if (auto it = args->find(flutter::EncodableValue("items"));
                it != args->end()) {
              if (const auto* list =
                      std::get_if<flutter::EncodableList>(&it->second)) {
                std::vector<TrayMenuItem> parsed;
                parsed.reserve(list->size());
                for (const auto& raw_item : *list) {
                  const auto* map = std::get_if<flutter::EncodableMap>(&raw_item);
                  if (!map) continue;
                  TrayMenuItem item;
                  if (auto sep = map->find(flutter::EncodableValue("separator"));
                      sep != map->end()) {
                    if (const auto* v = std::get_if<bool>(&sep->second)) {
                      item.separator = *v;
                    }
                  }
                  if (!item.separator) {
                    if (auto id_it = map->find(flutter::EncodableValue("id"));
                        id_it != map->end()) {
                      if (const auto* v = std::get_if<std::string>(&id_it->second)) {
                        item.id = *v;
                      }
                    }
                    if (auto lbl_it =
                            map->find(flutter::EncodableValue("label"));
                        lbl_it != map->end()) {
                      if (const auto* v =
                              std::get_if<std::string>(&lbl_it->second)) {
                        item.label = Utf8ToWideDisplay(*v);
                      }
                    }
                    if (auto en_it =
                            map->find(flutter::EncodableValue("enabled"));
                        en_it != map->end()) {
                      if (const auto* v = std::get_if<bool>(&en_it->second)) {
                        item.enabled = *v;
                      }
                    }
                  }
                  parsed.push_back(std::move(item));
                }
                tray_menu_items_ = std::move(parsed);
              }
            }
          }
          UpdateTrayIcon(hwnd);
          result->Success();
        } else if (method == "setWindowTitle") {
          std::wstring next_title = kAppDisplayName;
          if (const auto* raw = std::get_if<std::string>(call.arguments())) {
            const std::wstring wide = Utf8ToWideDisplay(*raw);
            if (!wide.empty()) {
              next_title = wide;
            }
          }
          if (next_title != window_title_) {
            window_title_ = std::move(next_title);
            SetWindowTextW(hwnd, window_title_.c_str());
          }
          result->Success();
        } else if (method == "updateTaskbarPlayback") {
          const bool prev_has_track = taskbar_has_track_;
          const bool prev_playing = taskbar_playing_;
          const bool prev_can_previous = taskbar_can_previous_;
          const bool prev_can_next = taskbar_can_next_;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            if (auto it = args->find(flutter::EncodableValue("hasTrack"));
                it != args->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) {
                taskbar_has_track_ = *v;
              }
            }
            if (auto it = args->find(flutter::EncodableValue("playing"));
                it != args->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) {
                taskbar_playing_ = *v;
              }
            }
            if (auto it = args->find(flutter::EncodableValue("canPlayPrevious"));
                it != args->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) {
                taskbar_can_previous_ = *v;
              }
            }
            if (auto it = args->find(flutter::EncodableValue("canPlayNext"));
                it != args->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) {
                taskbar_can_next_ = *v;
              }
            }
            TryReadInt64(*args, "positionMs", &taskbar_position_ms_);
            TryReadInt64(*args, "durationMs", &taskbar_duration_ms_);
          }
          if (shown_ && taskbar_list_ == nullptr) {
            InitializeTaskbarList(hwnd);
          }
          const bool buttons_changed =
              prev_has_track != taskbar_has_track_ ||
              prev_playing != taskbar_playing_ ||
              prev_can_previous != taskbar_can_previous_ ||
              prev_can_next != taskbar_can_next_;
          if (!thumb_buttons_added_ || buttons_changed) {
            UpdateTaskbarButtons(hwnd);
          }
          UpdateTaskbarProgress(hwnd);
          result->Success();
        } else if (method == "show") {
          ShowAndFocusWindow(hwnd);
          result->Success();
        } else if (method == "hideToTray") {
          HideToTray(hwnd);
          result->Success();
        } else if (method == "exitApp") {
          ExitApplication(hwnd);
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
        } else if (method == "showInExplorer") {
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
          std::wstring wide_path = Utf8ToWide(path);
          if (wide_path.empty()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          std::replace(wide_path.begin(), wide_path.end(), L'/', L'\\');
          const DWORD full_path_length =
              GetFullPathNameW(wide_path.c_str(), 0, nullptr, nullptr);
          if (full_path_length > 0) {
            std::wstring buffer(static_cast<size_t>(full_path_length), L'\0');
            const DWORD written = GetFullPathNameW(
                wide_path.c_str(), full_path_length, buffer.data(), nullptr);
            if (written > 0 && written < full_path_length) {
              buffer.resize(static_cast<size_t>(written));
              wide_path = std::move(buffer);
            }
          }
          const std::wstring parameters = L"/select,\"" + wide_path + L"\"";
          const HINSTANCE explorer = ShellExecuteW(
              hwnd, L"open", L"explorer.exe", parameters.c_str(), nullptr,
              SW_SHOWNORMAL);
          result->Success(flutter::EncodableValue(
              reinterpret_cast<INT_PTR>(explorer) > 32));
        } else if (method == "getMusicDirectory") {
          PWSTR wide_path = nullptr;
          const HRESULT hr =
              SHGetKnownFolderPath(FOLDERID_Music, 0, nullptr, &wide_path);
          std::string utf8;
          if (SUCCEEDED(hr) && wide_path != nullptr) {
            utf8 = Utf8FromUtf16(wide_path);
          }
          if (wide_path != nullptr) {
            CoTaskMemFree(wide_path);
          }
          if (!utf8.empty()) {
            result->Success(flutter::EncodableValue(utf8));
          } else {
            result->Success();
          }
        } else if (method == "getSystemFonts") {
          result->Success(
              flutter::EncodableValue(EnumerateInstalledSystemFonts()));
        } else if (method == "setAudioFileAssociation") {
          bool enabled = false;
          if (const auto* value = std::get_if<bool>(call.arguments())) {
            enabled = *value;
          }
          const bool ok = enabled ? RegisterAudioFileAssociations()
                                  : UnregisterAudioFileAssociations();
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "isAudioFileAssociationRegistered") {
          result->Success(
              flutter::EncodableValue(IsAudioFileAssociationRegistered()));
        } else if (method == "updateSystemMediaControls") {
          SmtcState state;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            state.has_track = LyricField<bool>(*args, "hasTrack");
            state.playing = LyricField<bool>(*args, "playing");
            state.loading = LyricField<bool>(*args, "loading");
            state.completed = LyricField<bool>(*args, "completed");
            state.can_previous = LyricField<bool>(*args, "canPlayPrevious");
            state.can_next = LyricField<bool>(*args, "canPlayNext");
            state.clear_cover = LyricField<bool>(*args, "clearCover");
            state.title = Utf8ToWideDisplay(LyricField<std::string>(*args, "title"));
            state.artist =
                Utf8ToWideDisplay(LyricField<std::string>(*args, "artist"));
            state.album = Utf8ToWideDisplay(LyricField<std::string>(*args, "album"));
          }
          if (smtc_) {
            smtc_->UpdateState(state);
          }
          result->Success(
              flutter::EncodableValue(smtc_ != nullptr && smtc_->is_ready()));
        } else if (method == "setSystemMediaThumbnail") {
          if (smtc_) {
            if (const auto* bytes =
                    std::get_if<std::vector<uint8_t>>(call.arguments())) {
              smtc_->SetThumbnail(*bytes);
            } else {
              smtc_->SetThumbnail({});
            }
          }
          result->Success();
        } else if (method == "updateSystemMediaTimeline") {
          int64_t pos_ms = 0;
          int64_t dur_ms = 0;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            TryReadInt64(*args, "positionMs", &pos_ms);
            TryReadInt64(*args, "durationMs", &dur_ms);
          }
          if (smtc_) {
            smtc_->UpdateTimeline(pos_ms, dur_ms);
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::RegisterAudioIntentChannel() {
  audio_intent_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "cy_shine_music/audio_intent",
          &flutter::StandardMethodCodec::GetInstance());

  audio_intent_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& method = call.method_name();
        if (method == "hasPendingAudio") {
          result->Success(
              flutter::EncodableValue(!pending_audio_path_.empty()));
        } else if (method == "takePendingAudio") {
          if (pending_audio_path_.empty()) {
            result->Success();
          } else {
            std::string path = std::move(pending_audio_path_);
            pending_audio_path_.clear();
            result->Success(flutter::EncodableValue(std::move(path)));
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
        fullscreen_ || IsZoomed(hwnd) ? kDwmwcpDoNotRound : kDwmwcpRound;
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
  const bool hide_sysmenu = fullscreen_ || (frameless_ && use_mica);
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

void FlutterWindow::InitializeDarkMenus() {
  if (GetWindowsBuildNumber() < kFirstDarkMenuBuild) return;
  HMODULE uxtheme = LoadLibraryExW(L"uxtheme.dll", nullptr,
                                   LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!uxtheme) return;
  auto set_mode = reinterpret_cast<SetPreferredAppModeFn>(
      GetProcAddress(uxtheme, MAKEINTRESOURCEA(135)));
  auto flush = reinterpret_cast<FlushMenuThemesFn>(
      GetProcAddress(uxtheme, MAKEINTRESOURCEA(136)));
  if (set_mode != nullptr && flush != nullptr) {
    set_mode(kPreferredAppModeAllowDark);
    flush();
    flush_menu_themes_ = flush;
  }
}

bool FlutterWindow::NotifyTrayIcon(HWND hwnd, bool add) {
  if (!hwnd) return false;
  if (!tray_icon_) {
    tray_icon_ = static_cast<HICON>(LoadImageW(
        GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
        LR_DEFAULTCOLOR));
  }
  if (!tray_icon_) return false;

  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = hwnd;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kWmTrayIcon;
  nid.hIcon = tray_icon_;
  const size_t max_tip = (sizeof(nid.szTip) / sizeof(nid.szTip[0])) - 1;
  const size_t tip_len = (std::min)(tray_tooltip_.size(), max_tip);
  if (tip_len > 0) {
    std::wmemcpy(nid.szTip, tray_tooltip_.data(), tip_len);
  }
  nid.szTip[tip_len] = L'\0';
  return Shell_NotifyIconW(add ? NIM_ADD : NIM_MODIFY, &nid) != FALSE;
}

void FlutterWindow::UpdateTrayIcon(HWND hwnd) {
  if (!hwnd) return;
  tray_hwnd_ = hwnd;
  tray_requested_ = true;
  const bool applied = NotifyTrayIcon(hwnd, !tray_visible_) ||
                       (tray_visible_ && NotifyTrayIcon(hwnd, true));
  if (applied) {
    tray_visible_ = true;
    KillTimer(hwnd, kTrayRetryTimerId);
  } else {
    SetTimer(hwnd, kTrayRetryTimerId, kTrayRetryIntervalMs, nullptr);
  }
}

void FlutterWindow::RestoreTrayIcon(HWND hwnd) {
  if (!hwnd) return;
  if (!tray_requested_) {
    KillTimer(hwnd, kTrayRetryTimerId);
    return;
  }
  tray_hwnd_ = hwnd;
  // An earlier NIM_ADD that timed out may still have succeeded, so try
  // NIM_MODIFY first and fall back to NIM_ADD (matching FlClash).
  if (NotifyTrayIcon(hwnd, false) || NotifyTrayIcon(hwnd, true)) {
    tray_visible_ = true;
    KillTimer(hwnd, kTrayRetryTimerId);
  } else {
    SetTimer(hwnd, kTrayRetryTimerId, kTrayRetryIntervalMs, nullptr);
  }
}

void FlutterWindow::RemoveTrayIcon() {
  HWND hwnd = tray_hwnd_ ? tray_hwnd_ : GetHandle();
  if (hwnd) {
    KillTimer(hwnd, kTrayRetryTimerId);
  }
  if (tray_requested_ && hwnd) {
    NOTIFYICONDATAW nid = {};
    nid.cbSize = sizeof(nid);
    nid.hWnd = hwnd;
    nid.uID = kTrayIconId;
    Shell_NotifyIconW(NIM_DELETE, &nid);
  }
  tray_requested_ = false;
  tray_visible_ = false;
  tray_hwnd_ = nullptr;
}

void FlutterWindow::ShowTrayMenu(HWND hwnd) {
  if (!hwnd || !tray_visible_) return;
  HMENU menu = CreatePopupMenu();
  if (!menu) return;

  const bool use_fallback = tray_menu_items_.empty();
  if (use_fallback) {
    AppendMenuW(menu, MF_STRING, 1, L"\u663e\u793a\u4e3b\u7a97\u53e3");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, 2, L"\u9000\u51fa");
  } else {
    for (size_t i = 0; i < tray_menu_items_.size(); ++i) {
      const auto& item = tray_menu_items_[i];
      if (item.separator) {
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        continue;
      }
      const UINT flags = MF_STRING | (item.enabled ? 0 : MF_GRAYED);
      const std::wstring text = EscapeWin32MenuLabel(item.label);
      AppendMenuW(menu, flags, kTrayCommandBase + i, text.c_str());
    }
  }

  POINT cursor = {};
  GetCursorPos(&cursor);
  // SetForegroundWindow + WM_NULL are required by Win32 (KB135788) so clicking
  // outside the tray popup menu dismisses it immediately.
  SetForegroundWindow(hwnd);
  const UINT command = TrackPopupMenu(
      menu,
      TPM_BOTTOMALIGN | TPM_LEFTALIGN | TPM_RETURNCMD | TPM_RIGHTBUTTON,
      cursor.x, cursor.y, 0, hwnd, nullptr);
  PostMessageW(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);

  if (command == 0) return;
  if (use_fallback) {
    if (command == 1) {
      ShowAndFocusWindow(hwnd);
    } else if (command == 2) {
      ExitApplication(hwnd);
    }
    return;
  }

  const size_t index = static_cast<size_t>(command - kTrayCommandBase);
  if (index >= tray_menu_items_.size()) return;
  const std::string action_id = tray_menu_items_[index].id;
  if (action_id.empty()) return;

  if (window_channel_) {
    window_channel_->InvokeMethod(
        "trayAction", std::make_unique<flutter::EncodableValue>(action_id));
  } else if (action_id == "show") {
    ShowAndFocusWindow(hwnd);
  } else if (action_id == "exit") {
    ExitApplication(hwnd);
  }
}

void FlutterWindow::HideToTray(HWND hwnd) {
  if (!hwnd) return;
  SaveWindowBounds(hwnd);
  if (!tray_requested_ || !tray_visible_) {
    UpdateTrayIcon(hwnd);
  }
  ShowWindow(hwnd, SW_HIDE);
  thumb_buttons_added_ = false;
  NotifyWindowVisibilityChanged(false);
}

void FlutterWindow::ShowAndFocusWindow(HWND hwnd) {
  if (!hwnd) return;
  const bool was_hidden = !IsWindowVisible(hwnd);
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  } else if (was_hidden) {
    ShowWindow(hwnd, IsZoomed(hwnd) ? SW_SHOWMAXIMIZED : SW_SHOW);
  } else {
    ShowWindow(hwnd, SW_SHOW);
  }
  SetWindowPos(hwnd, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
  SetForegroundWindow(hwnd);
  if (frameless_ && IsWindows11()) {
    const int32_t corner_pref =
        fullscreen_ || IsZoomed(hwnd) ? kDwmwcpDoNotRound : kDwmwcpRound;
    DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &corner_pref,
                          sizeof(corner_pref));
  }
  if (was_hidden) {
    thumb_buttons_added_ = false;
    InitializeTaskbarList(hwnd);
    ApplyTaskbarPlayback(hwnd);
  }
  NotifyWindowVisibilityChanged(IsWindowRenderVisible(hwnd));
  if (flutter_controller_) {
    flutter_controller_->ForceRedraw();
  }
  NotifyMaximizedChanged(IsWindowMaximized(hwnd));
}

void FlutterWindow::ExitApplication(HWND hwnd) {
  force_close_ = true;
  if (hwnd) {
    SaveWindowBounds(hwnd);
  }
  RemoveTrayIcon();
  if (hwnd) {
    // Post WM_CLOSE instead of calling DestroyWindow synchronously so any
    // in-flight MethodChannel result finishes before the Flutter engine tears
    // down inside OnDestroy().
    PostMessage(hwnd, WM_CLOSE, 0, 0);
  }
}

void FlutterWindow::RestoreWindowBounds(HWND hwnd) {
  if (!hwnd) return;

  HKEY key = nullptr;
  bool loaded = false;
  int32_t left = 0;
  int32_t top = 0;
  int32_t width = 0;
  int32_t height = 0;
  int32_t maximized = 0;
  int32_t version = 0;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kWindowStateRegKey, 0, KEY_READ,
                    &key) == ERROR_SUCCESS) {
    loaded = ReadRegInt32(key, L"Version", &version) &&
             version == static_cast<int32_t>(kWindowStateVersion) &&
             ReadRegInt32(key, L"Left", &left) &&
             ReadRegInt32(key, L"Top", &top) &&
             ReadRegInt32(key, L"Width", &width) &&
             ReadRegInt32(key, L"Height", &height) &&
             ReadRegInt32(key, L"Maximized", &maximized) &&
             width > 0 && height > 0;
    RegCloseKey(key);
  }

  if (!loaded) {
    RECT current = {};
    if (!GetWindowRect(hwnd, &current)) return;
    HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO mi = {sizeof(MONITORINFO)};
    if (!GetMonitorInfoW(monitor, &mi)) return;
    const LONG work_w = mi.rcWork.right - mi.rcWork.left;
    const LONG work_h = mi.rcWork.bottom - mi.rcWork.top;
    const LONG w = (std::min)(current.right - current.left, work_w);
    const LONG h = (std::min)(current.bottom - current.top, work_h);
    const LONG x = mi.rcWork.left + (work_w - w) / 2;
    const LONG y = mi.rcWork.top + (work_h - h) / 2;
    SetWindowPos(hwnd, nullptr, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
    last_normal_rect_ = {x, y, x + w, y + h};
    has_normal_rect_ = true;
    return;
  }

  RECT saved_rect = {left, top, left + width, top + height};
  HMONITOR monitor = MonitorFromRect(&saved_rect, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {sizeof(MONITORINFO)};
  if (!GetMonitorInfoW(monitor, &mi)) return;

  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
  const LONG min_w = static_cast<LONG>(kMinWindowLogicalWidth * scale);
  const LONG min_h = static_cast<LONG>(kMinWindowLogicalHeight * scale);
  const LONG work_w = mi.rcWork.right - mi.rcWork.left;
  const LONG work_h = mi.rcWork.bottom - mi.rcWork.top;

  LONG clamped_w = static_cast<LONG>(width);
  LONG clamped_h = static_cast<LONG>(height);
  if (work_w > 0) {
    clamped_w = (std::clamp)(clamped_w, (std::min)(min_w, work_w), work_w);
  }
  if (work_h > 0) {
    clamped_h = (std::clamp)(clamped_h, (std::min)(min_h, work_h), work_h);
  }
  const LONG max_left =
      (std::max)(mi.rcWork.left, mi.rcWork.right - clamped_w);
  const LONG max_top =
      (std::max)(mi.rcWork.top, mi.rcWork.bottom - clamped_h);
  const LONG clamped_left =
      (std::clamp)(static_cast<LONG>(left), mi.rcWork.left, max_left);
  const LONG clamped_top =
      (std::clamp)(static_cast<LONG>(top), mi.rcWork.top, max_top);

  last_normal_rect_ = {
      clamped_left,
      clamped_top,
      clamped_left + clamped_w,
      clamped_top + clamped_h,
  };
  has_normal_rect_ = true;
  restore_maximized_ = maximized != 0;

  SetWindowPos(hwnd, nullptr, clamped_left, clamped_top, clamped_w, clamped_h,
               SWP_NOZORDER | SWP_NOACTIVATE);
}

void FlutterWindow::UpdateNormalRect(HWND hwnd) {
  if (!hwnd || !shown_ || fullscreen_ || !IsWindowVisible(hwnd) ||
      IsZoomed(hwnd) || IsIconic(hwnd)) {
    return;
  }
  RECT rect = {};
  if (GetWindowRect(hwnd, &rect) && rect.right > rect.left &&
      rect.bottom > rect.top) {
    last_normal_rect_ = rect;
    has_normal_rect_ = true;
  }
}

void FlutterWindow::SaveWindowBounds(HWND hwnd) {
  if (!hwnd || !shown_ || fullscreen_) return;

  WINDOWPLACEMENT wp = {};
  wp.length = sizeof(WINDOWPLACEMENT);
  const bool has_wp = GetWindowPlacement(hwnd, &wp) != 0;

  bool maximized = false;
  if (IsIconic(hwnd)) {
    maximized = has_wp && (wp.flags & WPF_RESTORETOMAXIMIZED) != 0;
  } else {
    maximized = IsZoomed(hwnd) != 0;
  }

  if (!maximized && !IsIconic(hwnd)) {
    UpdateNormalRect(hwnd);
  }

  RECT normal_rect = {};
  if (has_normal_rect_) {
    normal_rect = last_normal_rect_;
  } else if (has_wp) {
    normal_rect = wp.rcNormalPosition;
    HMONITOR monitor = MonitorFromRect(&normal_rect, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = {sizeof(MONITORINFO)};
    if (GetMonitorInfoW(monitor, &mi)) {
      const LONG dx = mi.rcWork.left - mi.rcMonitor.left;
      const LONG dy = mi.rcWork.top - mi.rcMonitor.top;
      OffsetRect(&normal_rect, dx, dy);
    }
  } else {
    return;
  }

  const LONG width = normal_rect.right - normal_rect.left;
  const LONG height = normal_rect.bottom - normal_rect.top;
  if (width <= 0 || height <= 0) return;

  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kWindowStateRegKey, 0, nullptr,
                      REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &key,
                      nullptr) != ERROR_SUCCESS) {
    return;
  }
  WriteRegInt32(key, L"Version", static_cast<int32_t>(kWindowStateVersion));
  WriteRegInt32(key, L"Left", static_cast<int32_t>(normal_rect.left));
  WriteRegInt32(key, L"Top", static_cast<int32_t>(normal_rect.top));
  WriteRegInt32(key, L"Width", static_cast<int32_t>(width));
  WriteRegInt32(key, L"Height", static_cast<int32_t>(height));
  WriteRegInt32(key, L"Maximized", maximized ? 1 : 0);
  RegCloseKey(key);
}

bool FlutterWindow::IsWindowMaximized(HWND hwnd) const {
  if (fullscreen_) {
    return fullscreen_restore_placement_.showCmd == SW_SHOWMAXIMIZED;
  }
  return IsZoomed(hwnd) || (!shown_ && restore_maximized_);
}

void FlutterWindow::SetFullscreen(HWND hwnd, bool fullscreen) {
  if (!hwnd || fullscreen == fullscreen_) return;

  if (fullscreen) {
    MONITORINFO mi = {sizeof(MONITORINFO)};
    if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                         &mi)) {
      return;
    }
    fullscreen_restore_placement_.length = sizeof(WINDOWPLACEMENT);
    if (!GetWindowPlacement(hwnd, &fullscreen_restore_placement_)) return;
    SaveWindowBounds(hwnd);

    // Freeze the normal bounds before Windows sends synchronous MOVE/SIZE
    // messages. WS_MAXIMIZE would constrain the client to the work area.
    fullscreen_ = true;
    fullscreen_restore_style_ = GetWindowLongPtrW(hwnd, GWL_STYLE);
    const LONG_PTR style =
        (fullscreen_restore_style_ & ~(WS_OVERLAPPEDWINDOW | WS_MAXIMIZE)) |
        WS_POPUP;
    const RECT& rect = mi.rcMonitor;
    if (!SetWindowLongPtrW(hwnd, GWL_STYLE, style) ||
        !SetWindowPos(hwnd, HWND_TOP, rect.left, rect.top,
                      rect.right - rect.left, rect.bottom - rect.top,
                      SWP_FRAMECHANGED | SWP_NOOWNERZORDER)) {
      SetFullscreen(hwnd, false);
      return;
    }
  } else {
    // Let Windows restore both the show state and the workspace-relative
    // normal position. Never use the live fullscreen rect as a restore rect.
    const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
    SetWindowLongPtrW(hwnd, GWL_STYLE,
                      fullscreen_restore_style_ & ~WS_MAXIMIZE);
    if (!SetWindowPlacement(hwnd, &fullscreen_restore_placement_)) {
      SetWindowLongPtrW(hwnd, GWL_STYLE, style);
      return;
    }
    fullscreen_ = false;
    ApplyWindowStyle(hwnd);
    NotifyMaximizedChanged(IsZoomed(hwnd) != 0);
  }

  if (taskbar_list_) taskbar_list_->MarkFullscreenWindow(hwnd, fullscreen_);
  NotifyFullscreenChanged(fullscreen_);
}

void FlutterWindow::NotifyMaximizedChanged(bool maximized) {
  if (!window_channel_) return;
  window_channel_->InvokeMethod(
      "maximizedChanged",
      std::make_unique<flutter::EncodableValue>(maximized));
}

void FlutterWindow::NotifyFullscreenChanged(bool fullscreen) {
  if (!window_channel_) return;
  window_channel_->InvokeMethod(
      "fullscreenChanged",
      std::make_unique<flutter::EncodableValue>(fullscreen));
}

bool FlutterWindow::IsWindowRenderVisible(HWND hwnd) const {
  return hwnd != nullptr && IsWindowVisible(hwnd) != FALSE &&
         IsIconic(hwnd) == FALSE;
}

void FlutterWindow::NotifyWindowVisibilityChanged(bool visible) {
  const bool was_hidden = last_notified_window_visible_.has_value() &&
                          !*last_notified_window_visible_;
  if (last_notified_window_visible_.has_value() &&
      *last_notified_window_visible_ == visible) {
    return;
  }
  last_notified_window_visible_ = visible;
  if (window_channel_) {
    window_channel_->InvokeMethod(
        "windowVisibilityChanged",
        std::make_unique<flutter::EncodableValue>(visible));
  }
  if (visible && was_hidden && flutter_controller_) {
    flutter_controller_->ForceRedraw();
  }
}

void FlutterWindow::InitializeTaskbarList(HWND hwnd) {
  if (!hwnd || taskbar_list_ != nullptr) return;
  ITaskbarList3* taskbar = nullptr;
  const HRESULT hr = CoCreateInstance(CLSID_TaskbarList, nullptr,
                                      CLSCTX_INPROC_SERVER,
                                      IID_PPV_ARGS(&taskbar));
  if (SUCCEEDED(hr) && taskbar != nullptr) {
    if (SUCCEEDED(taskbar->HrInit())) {
      taskbar_list_ = taskbar;
    } else {
      taskbar->Release();
    }
  }
}

void FlutterWindow::DestroyThumbButtonIcons() {
  if (thumb_prev_icon_) {
    DestroyIcon(thumb_prev_icon_);
    thumb_prev_icon_ = nullptr;
  }
  if (thumb_play_icon_) {
    DestroyIcon(thumb_play_icon_);
    thumb_play_icon_ = nullptr;
  }
  if (thumb_pause_icon_) {
    DestroyIcon(thumb_pause_icon_);
    thumb_pause_icon_ = nullptr;
  }
  if (thumb_next_icon_) {
    DestroyIcon(thumb_next_icon_);
    thumb_next_icon_ = nullptr;
  }
  thumb_icon_size_ = 0;
}

bool FlutterWindow::EnsureThumbButtonIcons(HWND hwnd, UINT dpi_override) {
  const int desired_size = GetThumbIconSizeForDpi(hwnd, dpi_override);
  const bool desired_light = !IsTaskbarLightTheme();
  if (thumb_prev_icon_ && thumb_play_icon_ && thumb_pause_icon_ &&
      thumb_next_icon_ && thumb_icon_size_ == desired_size &&
      thumb_icons_light_ == desired_light) {
    return true;
  }
  DestroyThumbButtonIcons();
  thumb_prev_icon_ =
      CreateMediaGlyphIcon(MediaGlyph::kPrevious, desired_size, desired_light);
  thumb_play_icon_ =
      CreateMediaGlyphIcon(MediaGlyph::kPlay, desired_size, desired_light);
  thumb_pause_icon_ =
      CreateMediaGlyphIcon(MediaGlyph::kPause, desired_size, desired_light);
  thumb_next_icon_ =
      CreateMediaGlyphIcon(MediaGlyph::kNext, desired_size, desired_light);
  if (!thumb_prev_icon_ || !thumb_play_icon_ || !thumb_pause_icon_ ||
      !thumb_next_icon_) {
    DestroyThumbButtonIcons();
    return false;
  }
  thumb_icon_size_ = desired_size;
  thumb_icons_light_ = desired_light;
  return true;
}

void FlutterWindow::UpdateTaskbarButtons(HWND hwnd, UINT dpi_override) {
  if (!hwnd || taskbar_list_ == nullptr || !IsWindowVisible(hwnd)) return;
  if (!EnsureThumbButtonIcons(hwnd, dpi_override)) return;

  THUMBBUTTON buttons[3] = {};
  buttons[0].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[0].iId = kThumbButtonPrevId;
  buttons[0].hIcon = thumb_prev_icon_;
  wcscpy_s(buttons[0].szTip, L"\u4e0a\u4e00\u9996");
  buttons[0].dwFlags = taskbar_can_previous_ ? THBF_ENABLED : THBF_DISABLED;

  buttons[1].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[1].iId = kThumbButtonPlayPauseId;
  buttons[1].hIcon = taskbar_playing_ ? thumb_pause_icon_ : thumb_play_icon_;
  wcscpy_s(buttons[1].szTip,
           taskbar_playing_ ? L"\u6682\u505c" : L"\u64ad\u653e");
  buttons[1].dwFlags = taskbar_has_track_ ? THBF_ENABLED : THBF_DISABLED;

  buttons[2].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[2].iId = kThumbButtonNextId;
  buttons[2].hIcon = thumb_next_icon_;
  wcscpy_s(buttons[2].szTip, L"\u4e0b\u4e00\u9996");
  buttons[2].dwFlags = taskbar_can_next_ ? THBF_ENABLED : THBF_DISABLED;

  if (!thumb_buttons_added_) {
    if (SUCCEEDED(taskbar_list_->ThumbBarAddButtons(hwnd, 3, buttons)) ||
        SUCCEEDED(taskbar_list_->ThumbBarUpdateButtons(hwnd, 3, buttons))) {
      thumb_buttons_added_ = true;
    }
  } else if (FAILED(taskbar_list_->ThumbBarUpdateButtons(hwnd, 3, buttons))) {
    thumb_buttons_added_ =
        SUCCEEDED(taskbar_list_->ThumbBarAddButtons(hwnd, 3, buttons));
  }
}

void FlutterWindow::UpdateTaskbarProgress(HWND hwnd) {
  if (!hwnd || taskbar_list_ == nullptr || !IsWindowVisible(hwnd)) return;
  if (!taskbar_has_track_ || taskbar_duration_ms_ <= 0) {
    taskbar_list_->SetProgressState(hwnd, TBPF_NOPROGRESS);
    return;
  }
  const int64_t clamped_pos =
      (std::clamp)(taskbar_position_ms_, static_cast<int64_t>(0),
                   taskbar_duration_ms_);
  // SetProgressValue resets TBPF_NOPROGRESS to TBPF_NORMAL, so always update
  // the progress value before applying TBPF_NORMAL / TBPF_PAUSED.
  taskbar_list_->SetProgressValue(hwnd, static_cast<ULONGLONG>(clamped_pos),
                                  static_cast<ULONGLONG>(taskbar_duration_ms_));
  taskbar_list_->SetProgressState(
      hwnd, taskbar_playing_ ? TBPF_NORMAL : TBPF_PAUSED);
}

void FlutterWindow::ApplyTaskbarPlayback(HWND hwnd) {
  if (!hwnd || taskbar_list_ == nullptr) return;
  UpdateTaskbarButtons(hwnd);
  UpdateTaskbarProgress(hwnd);
}

void FlutterWindow::OnDestroy() {
  HWND hwnd = GetHandle();
  if (hwnd) {
    RemovePropW(hwnd, kMainWindowPropName);
  }
  SaveWindowBounds(hwnd);
  RemoveTrayIcon();
  if (tray_icon_) {
    DestroyIcon(tray_icon_);
    tray_icon_ = nullptr;
  }
  if (taskbar_list_) {
    taskbar_list_->Release();
    taskbar_list_ = nullptr;
  }
  thumb_buttons_added_ = false;
  DestroyThumbButtonIcons();
  if (smtc_) {
    smtc_->Shutdown();
    smtc_.reset();
  }
  desktop_lyrics_.reset();
  audio_intent_channel_ = nullptr;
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
    if (!fullscreen_ && IsZoomed(hwnd)) {
      auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
      MONITORINFO mi = {sizeof(MONITORINFO)};
      if (GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                         &mi)) {
        params->rgrc[0] = mi.rcWork;
      }
    }
    return 0;
  }

  if (frameless_ && message == WM_NCHITTEST && !IsZoomed(hwnd) &&
      !fullscreen_) {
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
    info->ptMinTrackSize.x = static_cast<LONG>(kMinWindowLogicalWidth * scale);
    info->ptMinTrackSize.y = static_cast<LONG>(kMinWindowLogicalHeight * scale);
    return 0;
  }

  if (message == WM_DESTROY) {
    for (int id : hot_keys_) UnregisterHotKey(hwnd, id);
    hot_keys_.clear();
  }

  if (message == kWmSmtcButton) {
    const char* media_key = WindowsSmtc::ActionNameForButton(wparam);
    if (media_key != nullptr && window_channel_) {
      window_channel_->InvokeMethod(
          "mediaKey",
          std::make_unique<flutter::EncodableValue>(std::string(media_key)));
    }
    return 0;
  }

  if (message == kWmSmtcSeek) {
    if (smtc_) {
      if (const auto pos_ms = smtc_->TakePendingSeekMs(); pos_ms.has_value()) {
        if (window_channel_) {
          window_channel_->InvokeMethod(
              "mediaSeek",
              std::make_unique<flutter::EncodableValue>(*pos_ms));
        }
      }
    }
    return 0;
  }

  if (message == WM_HOTKEY && hot_keys_.count(static_cast<int>(wparam))) {
    if (window_channel_) {
      window_channel_->InvokeMethod(
          "hotKey", std::make_unique<flutter::EncodableValue>(
                        static_cast<int>(wparam) - kHotKeyBase));
    }
    return 0;
  }

  if (message == WM_APPCOMMAND && (!smtc_ || !smtc_->is_ready())) {
    const int command = GET_APPCOMMAND_LPARAM(lparam);
    const char* media_key = nullptr;
    switch (command) {
      case APPCOMMAND_MEDIA_PREVIOUSTRACK:
        media_key = "previous";
        break;
      case APPCOMMAND_MEDIA_PLAY_PAUSE:
        media_key = "playPause";
        break;
      case APPCOMMAND_MEDIA_PLAY:
        media_key = "play";
        break;
      case APPCOMMAND_MEDIA_PAUSE:
        media_key = "pause";
        break;
      case APPCOMMAND_MEDIA_NEXTTRACK:
        media_key = "next";
        break;
      case APPCOMMAND_MEDIA_STOP:
        media_key = "stop";
        break;
    }
    if (media_key != nullptr && window_channel_) {
      window_channel_->InvokeMethod(
          "mediaKey",
          std::make_unique<flutter::EncodableValue>(std::string(media_key)));
      return TRUE;
    }
  }

  if (message == kWmTrayIcon) {
    const UINT tray_event = LOWORD(lparam);
    if (tray_event == WM_LBUTTONUP || tray_event == WM_LBUTTONDBLCLK) {
      ShowAndFocusWindow(hwnd);
    } else if (tray_event == WM_RBUTTONUP || tray_event == WM_CONTEXTMENU) {
      ShowTrayMenu(hwnd);
    }
    return 0;
  }

  if (message == WM_TIMER && wparam == kTrayRetryTimerId) {
    RestoreTrayIcon(hwnd);
    return 0;
  }

  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    tray_visible_ = false;
    RestoreTrayIcon(hwnd);
    return 0;
  }

  if (taskbar_button_created_msg_ != 0 &&
      message == taskbar_button_created_msg_) {
    thumb_buttons_added_ = false;
    InitializeTaskbarList(hwnd);
    ApplyTaskbarPlayback(hwnd);
    return 0;
  }

  if (message == WM_COMMAND && HIWORD(wparam) == THBN_CLICKED) {
    const UINT button_id = LOWORD(wparam);
    std::string action;
    if (button_id == kThumbButtonPrevId) {
      action = "previous";
    } else if (button_id == kThumbButtonPlayPauseId) {
      action = "toggle_play";
    } else if (button_id == kThumbButtonNextId) {
      action = "next";
    }
    if (!action.empty() && window_channel_) {
      window_channel_->InvokeMethod(
          "taskbarAction", std::make_unique<flutter::EncodableValue>(action));
    }
    return 0;
  }

  if (message == WM_COPYDATA) {
    const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
    if (cds != nullptr && cds->dwData == kCopyDataOpenAudio &&
        cds->lpData != nullptr && cds->cbData > 0 && cds->cbData <= 65536) {
      std::string path(static_cast<const char*>(cds->lpData), cds->cbData);
      while (!path.empty() && path.back() == '\0') {
        path.pop_back();
      }
      if (!path.empty()) {
        pending_audio_path_ = std::move(path);
        ShowAndFocusWindow(hwnd);
        if (audio_intent_channel_) {
          audio_intent_channel_->InvokeMethod("audioAvailable", nullptr);
        }
        return TRUE;
      }
    }
  }

  if (activate_window_msg_ != 0 && message == activate_window_msg_) {
    ShowAndFocusWindow(hwnd);
    return 0;
  }

  if (message == WM_SETTINGCHANGE && lparam != 0 &&
      lstrcmpW(reinterpret_cast<LPCWSTR>(lparam), L"ImmersiveColorSet") == 0) {
    if (flush_menu_themes_ != nullptr) {
      flush_menu_themes_();
    }
    if (thumb_buttons_added_) {
      UpdateTaskbarButtons(hwnd);
    }
  }

  if (message == WM_DPICHANGED && thumb_buttons_added_) {
    UpdateTaskbarButtons(hwnd, HIWORD(wparam));
  }

  if (message == WM_POWERBROADCAST &&
      (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND)) {
    RestoreTrayIcon(hwnd);
  }

  if (message == WM_MOVE) {
    UpdateNormalRect(hwnd);
  } else if (message == WM_EXITSIZEMOVE) {
    UpdateNormalRect(hwnd);
    SaveWindowBounds(hwnd);
  } else if (message == WM_CLOSE) {
    SaveWindowBounds(hwnd);
    if (minimize_on_exit_ && !force_close_) {
      HideToTray(hwnd);
      return 0;
    }
    RemoveTrayIcon();
  } else if (message == WM_ENDSESSION && wparam == TRUE) {
    SaveWindowBounds(hwnd);
    RemoveTrayIcon();
  }

  if (message == WM_SHOWWINDOW && shown_) {
    NotifyWindowVisibilityChanged(wparam != FALSE && !IsIconic(hwnd));
  }

  if (message == WM_SIZE) {
    if (wparam == SIZE_MINIMIZED) {
      if (shown_) {
        NotifyWindowVisibilityChanged(false);
      }
    } else if (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED) {
      const bool maximized = wparam == SIZE_MAXIMIZED;
      if (frameless_ && IsWindows11()) {
        const int32_t corner_pref =
            fullscreen_ || maximized ? kDwmwcpDoNotRound : kDwmwcpRound;
        DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &corner_pref,
                              sizeof(corner_pref));
      }
      if (shown_) {
        if (!fullscreen_) {
          if (!maximized) {
            UpdateNormalRect(hwnd);
          }
          SaveWindowBounds(hwnd);
          NotifyMaximizedChanged(maximized);
        }
        NotifyWindowVisibilityChanged(IsWindowRenderVisible(hwnd));
      }
    }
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
