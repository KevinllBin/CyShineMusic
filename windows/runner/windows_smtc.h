#ifndef RUNNER_WINDOWS_SMTC_H_
#define RUNNER_WINDOWS_SMTC_H_

#include <windows.h>

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <vector>

struct SmtcState {
  bool has_track = false;
  bool playing = false;
  bool loading = false;
  bool completed = false;
  bool can_previous = false;
  bool can_next = false;
  bool clear_cover = false;
  std::wstring title;
  std::wstring artist;
  std::wstring album;
};

// Integrates the Win32 main window with Windows System Media Transport Controls
// (SMTC) so hardware media keys, headset controls, and the system media OSD
// flyout work through the standard Windows shell pipeline.
class WindowsSmtc {
 public:
  WindowsSmtc();
  ~WindowsSmtc();

  WindowsSmtc(const WindowsSmtc&) = delete;
  WindowsSmtc& operator=(const WindowsSmtc&) = delete;

  bool Initialize(HWND hwnd, UINT button_msg, UINT seek_msg);
  void Shutdown();
  bool is_ready() const;

  void UpdateState(const SmtcState& state);
  void SetThumbnail(const std::vector<uint8_t>& png_bytes);
  void UpdateTimeline(int64_t position_ms, int64_t duration_ms);
  std::optional<int64_t> TakePendingSeekMs();

  static const char* ActionNameForButton(WPARAM button);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_WINDOWS_SMTC_H_
