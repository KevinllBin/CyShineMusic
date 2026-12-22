#ifndef RUNNER_DESKTOP_LYRICS_WINDOW_H_
#define RUNNER_DESKTOP_LYRICS_WINDOW_H_

#include <functional>

#include "desktop_lyrics_renderer.h"

// Unowned top-level window: hiding or minimizing Flutter must not hide lyrics.
class DesktopLyricsWindow {
 public:
  using Action = std::function<void(const char*)>;

  DesktopLyricsWindow(HWND main, Action action);
  ~DesktopLyricsWindow();

  bool Update(DesktopLyricsData data);
  bool SetProgress(double progress);
  void SetCover(int width, int height, std::vector<uint8_t> rgba);
  bool needs_progress() const { return renderer_.needs_progress(); }

 private:
  static LRESULT CALLBACK WindowProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  LRESULT Handle(UINT msg, WPARAM wp, LPARAM lp);
  void RestoreAnchor(HWND main);
  bool Layout(bool animate = false);
  POINT Origin() const;
  bool Present();
  void UpdateTooltips();
  void Hover(int button);
  void CheckLock();
  void StartAnimation();
  void Tick();
  double CurrentClockMs(double now) const;
  double ProgressToMs(const DesktopLyricsData& data, double progress,
                      double hint_ms) const;
  int EdgeAt(POINT point) const;
  void Drag(POINT cursor);
  void EndDrag();

  HWND hwnd_ = nullptr;
  HWND tooltip_ = nullptr;
  HWND unlock_ = nullptr;
  Action action_;
  DesktopLyricsData data_;
  DesktopLyricsRenderer renderer_;
  DesktopLyricsFrame frame_;
  POINT anchor_ =
      {};  // Screen-space bottom center, independent of line length.
  RECT work_ = {};
  HMONITOR monitor_ = nullptr;
  float scale_ = 1;
  int width_ = 550;
  bool hover_ = false;
  bool near_lock_ = false;
  bool animating_ = false;
  double last_tick_ms_ = 0;
  double line_start_at_ms_ = 0;
  double active_line_entered_at_ms_ = 0;
  double cover_start_at_ms_ = 0;
  double clock_anchor_ms_ = 0;
  double clock_anchor_at_ms_ = 0;
  double clock_error_ms_ = 0;
  double displayed_clock_ms_ = 0;
  int32_t last_next_line_key_ = -1;
  bool last_was_preview_ = false;
  int pressed_ = -1;
  bool dragging_ = false;
  int edge_ = 0;
  RECT drag_start_ = {};
  POINT down_ = {};
  int start_font_size_ = 0;
};

#endif  // RUNNER_DESKTOP_LYRICS_WINDOW_H_
