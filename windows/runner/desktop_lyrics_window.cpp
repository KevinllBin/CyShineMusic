#include "desktop_lyrics_window.h"

#include <commctrl.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <utility>

namespace {
using Buttons = DesktopLyricsRenderer;
constexpr wchar_t kClass[] = L"CyShineMusic.DesktopLyrics";
constexpr wchar_t kState[] = L"Software\\CyshineMusic\\WindowState";
constexpr wchar_t kAnchor[] = L"DesktopLyricsAnchor";
constexpr wchar_t kWidth[] = L"DesktopLyricsWidth";
constexpr wchar_t kLayoutVersion[] = L"DesktopLyricsLayoutVersion";
constexpr UINT kRelayout = WM_APP + 1;
constexpr UINT_PTR kAnimate = 1;
constexpr UINT_PTR kCheckLock = 2;
constexpr UINT kFrameTimerMs = 10;  // Avoid Win32 16ms -> 31.25ms timer trap.
constexpr int kMinWidth = 450;
constexpr DWORD kLayoutVersionValue = 2;
constexpr double kClockCorrectionTauMs = 200.0;
constexpr double kClockDiscontinuityMs = 180.0;
constexpr const char* kActions[Buttons::kButtons] = {
    "style",   "previous", "toggle_play", "next",  "lock",  "close",
    "smaller", "larger",   "color",       "align", "stroke"};

// High-resolution monotonic clock in milliseconds (never quantized to 15.6ms).
double NowMs() {
  static const double kInvFreqMs = []() {
    LARGE_INTEGER freq = {};
    QueryPerformanceFrequency(&freq);
    return freq.QuadPart > 0 ? 1000.0 / static_cast<double>(freq.QuadPart)
                             : 1.0;
  }();
  LARGE_INTEGER counter = {};
  QueryPerformanceCounter(&counter);
  return static_cast<double>(counter.QuadPart) * kInvFreqMs;
}

float MonitorScale(HMONITOR monitor) {
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return dpi ? dpi / 96.0f : 1.0f;
}

bool MotionEnabled() {
  BOOL enabled = TRUE;
  SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0);
  return enabled != FALSE;
}

float TransitionDurationMs(DesktopLyricsTransition transition) {
  switch (transition) {
    case DesktopLyricsTransition::kAdvanceTranslation:
      return 750.0f;
    case DesktopLyricsTransition::kAdvancePromote:
    case DesktopLyricsTransition::kSwitch:
      return 600.0f;
    case DesktopLyricsTransition::kNone:
      return 1.0f;
  }
  return 600.0f;
}
}  // namespace

DesktopLyricsWindow::DesktopLyricsWindow(HWND main, Action action)
    : action_(std::move(action)) {
  RestoreAnchor(main);
  WNDCLASSW wc = {};
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpfnWndProc = WindowProc;
  wc.lpszClassName = kClass;
  if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
    return;
  constexpr DWORD styles =
      WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST;
  hwnd_ = CreateWindowExW(
      styles, kClass, L"CyShineMusic \u684c\u9762\u6b4c\u8bcd", WS_POPUP,
      anchor_.x, anchor_.y, 1, 1, nullptr, nullptr, wc.hInstance, this);
  if (!hwnd_) return;
  tooltip_ = CreateWindowExW(WS_EX_TOPMOST | WS_EX_NOACTIVATE, TOOLTIPS_CLASSW,
                             nullptr, WS_POPUP | TTS_NOPREFIX | TTS_ALWAYSTIP,
                             0, 0, 0, 0, hwnd_, nullptr, wc.hInstance, nullptr);
  // The entire lyrics HWND stays WS_EX_TRANSPARENT while locked. Only this
  // tiny owned hit target can consume input, and only while its glyph is shown.
  unlock_ =
      CreateWindowExW(styles, kClass, L"\u89e3\u9501\u684c\u9762\u6b4c\u8bcd",
                      WS_POPUP, 0, 0, 1, 1, hwnd_, nullptr, wc.hInstance, this);
  if (unlock_) SetLayeredWindowAttributes(unlock_, 0, 1, LWA_ALPHA);
}

DesktopLyricsWindow::~DesktopLyricsWindow() {
  if (hwnd_) DestroyWindow(hwnd_);
}

void DesktopLyricsWindow::RestoreAnchor(HWND main) {
  DWORD size = sizeof(width_);
  int saved = 0;
  DWORD version = 0;
  DWORD version_size = sizeof(version);
  const bool has_version =
      RegGetValueW(HKEY_CURRENT_USER, kState, kLayoutVersion,
                   RRF_RT_REG_DWORD, nullptr, &version,
                   &version_size) == ERROR_SUCCESS;
  if (RegGetValueW(HKEY_CURRENT_USER, kState, kWidth, RRF_RT_REG_DWORD, nullptr,
                   &saved, &size) == ERROR_SUCCESS &&
      saved >= kMinWidth && saved <= 16384) {
    if (!has_version || version < kLayoutVersionValue) {
      saved = std::clamp(static_cast<int>(std::lround(saved * 550.0 / 880.0)),
                         kMinWidth, 16384);
      RegSetKeyValueW(HKEY_CURRENT_USER, kState, kWidth, REG_DWORD, &saved,
                      sizeof(saved));
    }
    width_ = saved;
  }
  RegSetKeyValueW(HKEY_CURRENT_USER, kState, kLayoutVersion, REG_DWORD,
                  &kLayoutVersionValue, sizeof(kLayoutVersionValue));
  size = sizeof(anchor_);
  if (RegGetValueW(HKEY_CURRENT_USER, kState, kAnchor, RRF_RT_REG_BINARY,
                   nullptr, &anchor_, &size) == ERROR_SUCCESS &&
      size == sizeof(anchor_) &&
      MonitorFromPoint(anchor_, MONITOR_DEFAULTTONULL))
    return;
  HMONITOR monitor = MonitorFromWindow(main, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info = {sizeof(info)};
  if (!GetMonitorInfoW(monitor, &info)) return;
  const auto& work = info.rcWork;
  anchor_ = {(work.left + work.right) / 2,
             work.bottom - static_cast<LONG>(108 * MonitorScale(monitor))};
}

double DesktopLyricsWindow::CurrentClockMs(double now) const {
  if (!data_.playing) return clock_anchor_ms_;
  const double elapsed = std::max(0.0, now - clock_anchor_at_ms_);
  return clock_anchor_ms_ + elapsed +
         clock_error_ms_ * std::exp(-elapsed / kClockCorrectionTauMs);
}

double DesktopLyricsWindow::ProgressToMs(const DesktopLyricsData& data,
                                         double progress,
                                         double hint_ms) const {
  if (!data.word_starts.empty() &&
      data.word_starts.size() == data.word_stops.size()) {
    const size_t n = data.word_starts.size();
    if (progress <= 0.0) return static_cast<double>(data.word_starts.front());
    if (progress >= static_cast<double>(n))
      return static_cast<double>(data.word_stops.back());

    const size_t i = static_cast<size_t>(progress);
    const double frac = progress - static_cast<double>(i);
    if (frac <= 1e-6 && i > 0) {
      const double rest_start = static_cast<double>(data.word_stops[i - 1]);
      const double rest_end = static_cast<double>(data.word_starts[i]);
      if (hint_ms >= rest_start - 40.0 && hint_ms <= rest_end + 40.0) {
        return std::clamp(hint_ms, rest_start, std::max(rest_start, rest_end));
      }
      return rest_start;
    }
    const double start = static_cast<double>(data.word_starts[i]);
    const double span =
        static_cast<double>(std::max(1, data.word_stops[i] - data.word_starts[i]));
    return start + frac * span;
  }

  if (data.line_end_ms > data.line_start_ms) {
    return static_cast<double>(data.line_start_ms) +
           std::clamp(progress, 0.0, 1.0) *
               static_cast<double>(data.line_end_ms - data.line_start_ms);
  }
  return hint_ms;
}

bool DesktopLyricsWindow::Layout(bool animate) {
  monitor_ = MonitorFromPoint(anchor_, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info = {sizeof(info)};
  if (!GetMonitorInfoW(monitor_, &info)) return false;
  work_ = info.rcWork;
  scale_ = MonitorScale(monitor_);
  const auto width =
      std::min(std::lround(width_ * scale_), work_.right - work_.left);
  if (width <= 0 || !renderer_.Layout(data_, scale_, width, animate))
    return false;
  if (edge_ == HTBOTTOM) anchor_.y = drag_start_.top + renderer_.size().cy;
  UpdateTooltips();
  if (data_.locked) CheckLock();
  return Present();
}

POINT DesktopLyricsWindow::Origin() const {
  const auto size = renderer_.size();
  return {std::clamp(anchor_.x - size.cx / 2, work_.left,
                     std::max(work_.left, work_.right - size.cx)),
          std::clamp(anchor_.y - size.cy, work_.top,
                     std::max(work_.top, work_.bottom - size.cy))};
}

bool DesktopLyricsWindow::Update(DesktopLyricsData data) {
  if (!hwnd_) return false;
  if (edge_ == HTTOP || edge_ == HTBOTTOM) data.size = data_.size;
  const bool first = !monitor_;
  const bool lock_changed = data.locked != data_.locked;
  const bool line_changed =
      data.text != data_.text || data.subtitle != data_.subtitle ||
      data.line_key != data_.line_key || data.word_ends != data_.word_ends ||
      data.has_lyrics != data_.has_lyrics;
  const bool layout = first || line_changed || data.title != data_.title ||
                      data.artist != data_.artist || data.size != data_.size ||
                      data.font != data_.font ||
                      data.two_lines != data_.two_lines ||
                      data.preview != data_.preview || data.top != data_.top ||
                      data.bottom != data_.bottom ||
                      data.alignment != data_.alignment ||
                      data.stroke != data_.stroke;
  const bool was_playing = data_.playing;
  const double now = NowMs();
  const bool arriving = !data_.has_lyrics && data.has_lyrics;
  const bool animate = !first && layout &&
                       (data.switched || arriving || data.advance) &&
                       MotionEnabled();

  if (animate) {
    if (data.switched || arriving) {
      frame_.transition = DesktopLyricsTransition::kSwitch;
    } else {
      const bool promoted =
          data.two_lines && last_was_preview_ &&
          ((last_next_line_key_ >= 0 && data.line_key == last_next_line_key_) ||
           (!data_.subtitle.empty() && data.text == data_.subtitle));
      if (promoted) {
        frame_.transition = DesktopLyricsTransition::kAdvancePromote;
      } else if (!data.two_lines || (!last_was_preview_ && !data.preview)) {
        frame_.transition = DesktopLyricsTransition::kAdvanceTranslation;
      } else {
        frame_.transition = DesktopLyricsTransition::kSwitch;
      }
    }
    frame_.advance = 0.0f;
    line_start_at_ms_ = now;
  } else if (line_changed) {
    frame_.transition = DesktopLyricsTransition::kNone;
    frame_.advance = 1.0f;
  }

  if (first || line_changed) {
    active_line_entered_at_ms_ = now;
    frame_.line_elapsed_ms = first ? 1000.0f : 0.0f;
  }

  const double current_clock = first ? 0.0 : CurrentClockMs(now);
  const double sample_ms =
      data.position_ms >= 0
          ? static_cast<double>(data.position_ms)
          : ProgressToMs(data, data.progress, current_clock);

  if (first || data.switched || arriving) {
    clock_anchor_ms_ = sample_ms;
    clock_anchor_at_ms_ = now;
    clock_error_ms_ = 0.0;
    displayed_clock_ms_ = sample_ms;
  } else if (was_playing != data.playing) {
    clock_anchor_ms_ = sample_ms;
    clock_anchor_at_ms_ = now;
    clock_error_ms_ = 0.0;
    displayed_clock_ms_ = sample_ms;
  } else {
    const double error = current_clock - sample_ms;
    if (data.playing && std::abs(error) < kClockDiscontinuityMs) {
      clock_error_ms_ = error;
      clock_anchor_ms_ = sample_ms;
      clock_anchor_at_ms_ = now;
    } else {
      clock_error_ms_ = 0.0;
      clock_anchor_ms_ = sample_ms;
      clock_anchor_at_ms_ = now;
      displayed_clock_ms_ = sample_ms;
    }
  }
  frame_.clock_ms = displayed_clock_ms_;

  last_next_line_key_ = data.next_line_key;
  last_was_preview_ = data.preview;
  data_ = std::move(data);

  if (data_.clear_cover) SetCover(0, 0, {});
  if (lock_changed) {
    if (GetCapture() == hwnd_) ReleaseCapture();
    if (tooltip_) SendMessageW(tooltip_, TTM_ACTIVATE, !data_.locked, 0);
    LONG_PTR style = GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
    SetWindowLongPtrW(hwnd_, GWL_EXSTYLE,
                      data_.locked
                          ? style | WS_EX_TRANSPARENT
                          : style & ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT));
    frame_.editing = false;
    UpdateTooltips();
    frame_.hot = -1;
    hover_ = false;
    near_lock_ = false;
    if (data_.locked) {
      SetTimer(hwnd_, kCheckLock, 65, nullptr);
      if (!layout) CheckLock();
    } else {
      KillTimer(hwnd_, kCheckLock);
      if (unlock_) ShowWindow(unlock_, SW_HIDE);
      POINT point;
      RECT bounds;
      if (GetCursorPos(&point) && GetWindowRect(hwnd_, &bounds) &&
          PtInRect(&bounds, point)) {
        ScreenToClient(hwnd_, &point);
        Hover(renderer_.ButtonAt(point, false));
      }
    }
    StartAnimation();
  }
  if (was_playing != data_.playing && !layout) UpdateTooltips();
  if (!(layout ? Layout(animate) : Present())) return false;
  if (animate || (data_.playing && renderer_.has_active_motion(displayed_clock_ms_)))
    StartAnimation();
  if (first) ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
  return true;
}

void DesktopLyricsWindow::SetCover(int width, int height,
                                   std::vector<uint8_t> rgba) {
  renderer_.SetCover(width, height, std::move(rgba));
  if (frame_.controls <= 0 || !MotionEnabled()) {
    frame_.cover = 1.0f;
    if (width > 0 && frame_.controls > 0) Present();
    return;
  }
  // Start a clean entrance whenever new cover pixels arrive (even if clear_cover
  // already began), so async artwork never pops to 100% mid-flight.
  if (width > 0 || frame_.cover > 0.55f) {
    cover_start_at_ms_ = NowMs();
    frame_.cover = 0.0f;
  }
  StartAnimation();
}

bool DesktopLyricsWindow::SetProgress(double progress) {
  data_.progress = progress;
  if (!renderer_.needs_progress()) return true;

  const double now = NowMs();
  const double current = CurrentClockMs(now);
  const double sample_ms = ProgressToMs(data_, progress, current);
  const double error = current - sample_ms;
  if (data_.playing && std::abs(error) < kClockDiscontinuityMs) {
    clock_error_ms_ = error;
    clock_anchor_ms_ = sample_ms;
    clock_anchor_at_ms_ = now;
  } else {
    clock_error_ms_ = 0.0;
    clock_anchor_ms_ = sample_ms;
    clock_anchor_at_ms_ = now;
    displayed_clock_ms_ = sample_ms;
  }
  frame_.clock_ms = displayed_clock_ms_;

  if (data_.playing && renderer_.has_active_motion(displayed_clock_ms_)) {
    StartAnimation();
  }
  return Present();
}

bool DesktopLyricsWindow::Present() {
  if (!renderer_.Paint(data_, frame_)) return false;
  auto origin = Origin();
  auto size = renderer_.size();
  POINT source = {};
  BLENDFUNCTION blend = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  return UpdateLayeredWindow(hwnd_, nullptr, &origin, &size, renderer_.dc(),
                             &source, 0, &blend, ULW_ALPHA) != FALSE;
}

void DesktopLyricsWindow::StartAnimation() {
  if (animating_) return;
  last_tick_ms_ = NowMs();
  animating_ = SetTimer(hwnd_, kAnimate, kFrameTimerMs, nullptr) != 0;
}

void DesktopLyricsWindow::Tick() {
  const double now = NowMs();
  const float dt =
      std::clamp(static_cast<float>(now - last_tick_ms_), 1.0f, 100.0f);
  last_tick_ms_ = now;
  frame_.dt_ms = dt;
  frame_.line_elapsed_ms =
      static_cast<float>(std::max(0.0, now - active_line_entered_at_ms_));

  auto fade = [&](float value, bool show) {
    return std::clamp(value + (show ? dt : -dt) / 150.0f, 0.0f, 1.0f);
  };
  frame_.controls = fade(frame_.controls, hover_);
  frame_.unlock = fade(frame_.unlock, near_lock_);

  if (data_.playing) {
    const double next_ms = CurrentClockMs(now);
    if (next_ms >= displayed_clock_ms_ ||
        displayed_clock_ms_ - next_ms >= kClockDiscontinuityMs) {
      displayed_clock_ms_ = next_ms;
    }
    frame_.clock_ms = displayed_clock_ms_;
  }

  if (frame_.advance < 1.0f) {
    const float duration = TransitionDurationMs(frame_.transition);
    frame_.advance = std::min(
        1.0f, static_cast<float>(now - line_start_at_ms_) / duration);
    if (frame_.advance >= 1.0f) {
      frame_.transition = DesktopLyricsTransition::kNone;
    }
  }
  if (frame_.cover < 1.0f) {
    frame_.cover =
        std::min(1.0f, static_cast<float>(now - cover_start_at_ms_) / 450.0f);
  }
  if (!hover_ && frame_.controls == 0.0f && frame_.editing) {
    frame_.editing = false;
    UpdateTooltips();
  }

  Present();

  const bool active_lyric_motion =
      data_.playing && (renderer_.has_active_motion(displayed_clock_ms_) ||
                        frame_.line_elapsed_ms < 160.0f);
  if (frame_.controls == (hover_ ? 1.0f : 0.0f) &&
      frame_.unlock == (near_lock_ ? 1.0f : 0.0f) && frame_.advance >= 1.0f &&
      frame_.cover >= 1.0f && !active_lyric_motion) {
    KillTimer(hwnd_, kAnimate);
    animating_ = false;
  }
}

void DesktopLyricsWindow::CheckLock() {
  if (!data_.locked || !unlock_) return;
  POINT cursor;
  const auto origin = Origin();
  const auto size = renderer_.size();
  RECT bounds = {origin.x, origin.y, origin.x + size.cx, origin.y + size.cy};
  const bool inside = GetCursorPos(&cursor) && PtInRect(&bounds, cursor);
  if (inside) {
    auto button = renderer_.ButtonRect(Buttons::kLock, frame_.editing);
    OffsetRect(&button, origin.x, origin.y);
    RECT before;
    if (!near_lock_ || !GetWindowRect(unlock_, &before) ||
        !EqualRect(&button, &before))
      SetWindowPos(unlock_, HWND_TOPMOST, button.left, button.top,
                   button.right - button.left, button.bottom - button.top,
                   SWP_NOACTIVATE | SWP_SHOWWINDOW);
  } else if (near_lock_) {
    ShowWindow(unlock_, SW_HIDE);
  }
  if (near_lock_ == inside) return;
  near_lock_ = inside;
  StartAnimation();
}

void DesktopLyricsWindow::UpdateTooltips() {
  if (!tooltip_) return;
  const wchar_t* align_tip =
      data_.alignment == DesktopLyricsAlignment::kCenter
          ? L"\u5bf9\u9f50\u65b9\u5f0f\uff1a\u5c45\u4e2d"
          : data_.alignment == DesktopLyricsAlignment::kRight
                ? L"\u5bf9\u9f50\u65b9\u5f0f\uff1a\u53f3\u5bf9\u9f50"
                : L"\u5bf9\u9f50\u65b9\u5f0f\uff1a\u5de6\u5bf9\u9f50";
  const wchar_t* tips[Buttons::kButtons] = {
      frame_.editing ? L"\u8fd4\u56de\u64ad\u653e\u63a7\u5236"
                     : L"\u6b4c\u8bcd\u6837\u5f0f",
      L"\u4e0a\u4e00\u9996",
      data_.playing ? L"\u6682\u505c" : L"\u64ad\u653e",
      L"\u4e0b\u4e00\u9996",
      L"\u9501\u5b9a\u684c\u9762\u6b4c\u8bcd",
      L"\u9690\u85cf\u684c\u9762\u6b4c\u8bcd",
      L"\u51cf\u5c0f\u5b57\u53f7",
      L"\u589e\u5927\u5b57\u53f7",
      L"\u5207\u6362\u9ad8\u4eae\u989c\u8272",
      align_tip,
      data_.stroke ? L"\u5173\u95ed\u6b4c\u8bcd\u63cf\u8fb9"
                   : L"\u5f00\u542f\u6b4c\u8bcd\u63cf\u8fb9"};
  for (int id = 1; id <= Buttons::kButtons; ++id) {
    TOOLINFOW info = {};
    info.cbSize = sizeof(info);
    info.hwnd = hwnd_;
    info.uId = id;
    SendMessageW(tooltip_, TTM_DELTOOLW, 0, reinterpret_cast<LPARAM>(&info));
  }
  static constexpr int kPlaybackButtons[] = {
      Buttons::kStyle, Buttons::kPrevious, Buttons::kPlay,
      Buttons::kNext,  Buttons::kLock,     Buttons::kClose};
  static constexpr int kEditButtons[] = {
      Buttons::kStyle, Buttons::kSmaller, Buttons::kLarger, Buttons::kColor,
      Buttons::kAlign, Buttons::kStroke,  Buttons::kLock,   Buttons::kClose};
  const int* buttons = frame_.editing ? kEditButtons : kPlaybackButtons;
  const size_t count =
      frame_.editing ? std::size(kEditButtons) : std::size(kPlaybackButtons);
  for (size_t i = 0; i < count; ++i) {
    const int index = buttons[i];
    TOOLINFOW info = {};
    info.cbSize = sizeof(info);
    info.uFlags = TTF_SUBCLASS;
    info.hwnd = hwnd_;
    info.uId = index + 1;
    info.rect = renderer_.ButtonRect(index, frame_.editing);
    info.lpszText = const_cast<wchar_t*>(tips[index]);
    SendMessageW(tooltip_, TTM_ADDTOOLW, 0, reinterpret_cast<LPARAM>(&info));
  }
}

void DesktopLyricsWindow::Hover(int button) {
  if (!hover_) {
    TRACKMOUSEEVENT tracking = {sizeof(tracking), TME_LEAVE, hwnd_, 0};
    TrackMouseEvent(&tracking);
    hover_ = true;
    StartAnimation();
  }
  if (frame_.hot == button) return;
  frame_.hot = button;
  Present();
}

int DesktopLyricsWindow::EdgeAt(POINT point) const {
  const auto size = renderer_.size();
  const int border = static_cast<int>(7 * scale_);
  if (point.x < border) return HTLEFT;
  if (point.x >= size.cx - border) return HTRIGHT;
  if (point.y < border) return HTTOP;
  if (point.y >= size.cy - border) return HTBOTTOM;
  return 0;
}

void DesktopLyricsWindow::Drag(POINT cursor) {
  const LONG dx = cursor.x - down_.x, dy = cursor.y - down_.y;
  if (edge_ == HTLEFT || edge_ == HTRIGHT) {
    const auto pixels =
        drag_start_.right - drag_start_.left + (edge_ == HTLEFT ? -dx : dx);
    const int max_width = std::max(
        kMinWidth, static_cast<int>((work_.right - work_.left) / scale_));
    const int width = std::clamp(static_cast<int>(std::round(pixels / scale_)),
                                 kMinWidth, max_width);
    if (width_ == width) return;
    width_ = width;
    const auto radius = std::lround(width_ * scale_) / 2;
    anchor_.x = edge_ == HTLEFT ? drag_start_.right - radius
                                : drag_start_.left + radius;
    Layout();
  } else if (edge_) {
    const auto delta = (edge_ == HTTOP ? -dy : dy) /
                       ((data_.two_lines ? 2.86f : 1.78f) * scale_);
    const int font = std::clamp(
        start_font_size_ + static_cast<int>(std::round(delta)), 18, 60);
    if (font == data_.size) return;
    data_.size = font;
    Layout();
  } else {
    anchor_ = {(drag_start_.left + drag_start_.right) / 2 + dx,
               drag_start_.bottom + dy};
    if (MonitorFromPoint(anchor_, MONITOR_DEFAULTTONEAREST) != monitor_) {
      Layout();
    } else {
      const auto origin = Origin();
      SetWindowPos(hwnd_, nullptr, origin.x, origin.y, 0, 0,
                   SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
  }
}

void DesktopLyricsWindow::EndDrag() {
  pressed_ = -1;
  if (!dragging_) return;
  dragging_ = false;
  const auto top = Origin();
  const auto size = renderer_.size();
  anchor_ = {top.x + size.cx / 2, top.y + size.cy};
  RegSetKeyValueW(HKEY_CURRENT_USER, kState, kAnchor, REG_BINARY, &anchor_,
                  sizeof(anchor_));
  if (edge_ == HTLEFT || edge_ == HTRIGHT) {
    RegSetKeyValueW(HKEY_CURRENT_USER, kState, kWidth, REG_DWORD, &width_,
                    sizeof(width_));
  }
  if (edge_ == HTTOP || edge_ == HTBOTTOM) {
    action_(("size:" + std::to_string(data_.size)).c_str());
  } else if (edge_) {
    action_(renderer_.needs_progress() ? "progress_on" : "progress_off");
  }
  edge_ = 0;
}

LRESULT CALLBACK DesktopLyricsWindow::WindowProc(HWND hwnd, UINT msg, WPARAM wp,
                                                 LPARAM lp) {
  if (msg == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCTW*>(lp);
    auto* self = static_cast<DesktopLyricsWindow*>(create->lpCreateParams);
    if (!self->hwnd_) self->hwnd_ = hwnd;
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  }
  auto* self = reinterpret_cast<DesktopLyricsWindow*>(
      GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (!self) return DefWindowProcW(hwnd, msg, wp, lp);
  if (hwnd == self->hwnd_) return self->Handle(msg, wp, lp);

  switch (msg) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_SETCURSOR:
      SetCursor(LoadCursorW(nullptr, IDC_HAND));
      return TRUE;
    case WM_ERASEBKGND: {
      RECT rect;
      GetClientRect(hwnd, &rect);
      FillRect(reinterpret_cast<HDC>(wp), &rect,
               GetSysColorBrush(COLOR_WINDOWTEXT));
      return 1;
    }
    case WM_LBUTTONDOWN:
      SetCapture(hwnd);
      return 0;
    case WM_LBUTTONUP: {
      if (GetCapture() != hwnd) return 0;
      ReleaseCapture();
      RECT rect;
      POINT point = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
      if (self->data_.locked && GetClientRect(hwnd, &rect) &&
          PtInRect(&rect, point))
        self->action_("unlock");
      return 0;
    }
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT DesktopLyricsWindow::Handle(UINT msg, WPARAM wp, LPARAM lp) {
  const POINT point = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
  switch (msg) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_NCHITTEST:
      return data_.locked ? HTTRANSPARENT : HTCLIENT;
    case WM_SETCURSOR: {
      POINT local;
      if (!GetCursorPos(&local) || !ScreenToClient(hwnd_, &local)) break;
      const int edge = dragging_ ? edge_ : EdgeAt(local);
      auto cursor = edge == HTLEFT || edge == HTRIGHT ? IDC_SIZEWE
                    : edge                            ? IDC_SIZENS
                    : renderer_.ButtonAt(local, frame_.editing) >= 0
                        ? IDC_HAND
                        : IDC_SIZEALL;
      SetCursor(LoadCursorW(nullptr, cursor));
      return TRUE;
    }
    case WM_MOUSEMOVE: {
      if (data_.locked) return 0;
      POINT cursor;
      if (!dragging_)
        Hover(renderer_.ButtonAt(point, frame_.editing));
      else if (GetCursorPos(&cursor))
        Drag(cursor);
      return 0;
    }
    case WM_MOUSELEAVE:
      hover_ = false;
      frame_.hot = -1;
      StartAnimation();
      return 0;
    case WM_LBUTTONDOWN: {
      if (data_.locked) return 0;
      pressed_ = frame_.controls > 0.25f
                     ? renderer_.ButtonAt(point, frame_.editing)
                     : -1;
      SetCapture(hwnd_);
      if (pressed_ < 0) {
        edge_ = EdgeAt(point);
        GetWindowRect(hwnd_, &drag_start_);
        GetCursorPos(&down_);
        start_font_size_ = data_.size;
        dragging_ = true;
      }
      return 0;
    }
    case WM_LBUTTONUP: {
      const int button = pressed_;
      EndDrag();
      if (GetCapture() == hwnd_) ReleaseCapture();
      if (!data_.locked && button >= 0 &&
          button == renderer_.ButtonAt(point, frame_.editing) &&
          renderer_.ButtonEnabled(data_, button)) {
        if (button == Buttons::kStyle) {
          frame_.editing = !frame_.editing;
          UpdateTooltips();
          Present();
        } else {
          action_(kActions[button]);
          if (button == Buttons::kAlign || button == Buttons::kStroke) {
            UpdateTooltips();
          }
        }
      }
      return 0;
    }
    case WM_CAPTURECHANGED:
      EndDrag();
      return 0;
    case WM_MOUSEWHEEL:
      if (!data_.locked && (GET_KEYSTATE_WPARAM(wp) & MK_CONTROL))
        action_(GET_WHEEL_DELTA_WPARAM(wp) > 0 ? "larger" : "smaller");
      return 0;
    case WM_DISPLAYCHANGE:
    case WM_DPICHANGED:
      PostMessageW(hwnd_, kRelayout, 0, 0);
      return 0;
    case WM_SETTINGCHANGE:
      if (wp == SPI_SETWORKAREA) PostMessageW(hwnd_, kRelayout, 0, 0);
      break;
    case kRelayout:
      if (monitor_ && Layout())
        action_(renderer_.needs_progress() ? "progress_on" : "progress_off");
      return 0;
    case WM_TIMER:
      if (wp == kAnimate && animating_) Tick();
      if (wp == kCheckLock) CheckLock();
      return 0;
    case WM_CLOSE:
      action_("close");
      return 0;
  }
  return DefWindowProcW(hwnd_, msg, wp, lp);
}
