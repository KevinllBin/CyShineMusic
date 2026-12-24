#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <cstdint>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "win32_window.h"

struct ITaskbarList3;
class DesktopLyricsWindow;
class WindowsSmtc;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  void SetInitialAudioPath(std::string path);

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  struct TrayMenuItem {
    std::string id;
    std::wstring label;
    bool enabled = true;
    bool separator = false;
  };

  void RegisterDesktopWindowChannel();
  void RegisterAudioIntentChannel();
  void ApplyWindowStyle(HWND hwnd);
  void InitializeDarkMenus();
  bool NotifyTrayIcon(HWND hwnd, bool add);
  void UpdateTrayIcon(HWND hwnd);
  void RestoreTrayIcon(HWND hwnd);
  void RemoveTrayIcon();
  void ShowTrayMenu(HWND hwnd);
  void HideToTray(HWND hwnd);
  void ShowAndFocusWindow(HWND hwnd);
  void ExitApplication(HWND hwnd);
  void RestoreWindowBounds(HWND hwnd);
  void UpdateNormalRect(HWND hwnd);
  void SaveWindowBounds(HWND hwnd);
  bool IsWindowMaximized(HWND hwnd) const;
  void NotifyMaximizedChanged(bool maximized);
  void SetFullscreen(HWND hwnd, bool fullscreen);
  void NotifyFullscreenChanged(bool fullscreen);
  bool IsWindowRenderVisible(HWND hwnd) const;
  void NotifyWindowVisibilityChanged(bool visible);
  void InitializeTaskbarList(HWND hwnd);
  void DestroyThumbButtonIcons();
  bool EnsureThumbButtonIcons(HWND hwnd, UINT dpi_override = 0);
  void UpdateTaskbarButtons(HWND hwnd, UINT dpi_override = 0);
  void UpdateTaskbarProgress(HWND hwnd);
  void ApplyTaskbarPlayback(HWND hwnd);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native window control channel for custom desktop title bar and tray.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      audio_intent_channel_;
  std::string pending_audio_path_;
  std::unique_ptr<DesktopLyricsWindow> desktop_lyrics_;
  std::unique_ptr<WindowsSmtc> smtc_;
  std::set<int> hot_keys_;
  bool frameless_ = false;
  bool backdrop_enabled_ = false;
  bool dark_mode_set_ = false;
  bool dark_mode_ = false;
  uint32_t backdrop_tint_argb_ = 0;
  bool minimize_on_exit_ = true;
  bool force_close_ = false;
  bool tray_requested_ = false;
  bool tray_visible_ = false;
  HWND tray_hwnd_ = nullptr;
  HICON tray_icon_ = nullptr;
  std::wstring tray_tooltip_ = L"CyShineMusic";
  std::wstring window_title_ = L"CyShineMusic";
  std::vector<TrayMenuItem> tray_menu_items_;
  UINT taskbar_created_msg_ = 0;
  UINT taskbar_button_created_msg_ = 0;
  UINT activate_window_msg_ = 0;
  ITaskbarList3* taskbar_list_ = nullptr;
  bool thumb_buttons_added_ = false;
  bool taskbar_has_track_ = false;
  bool taskbar_playing_ = false;
  bool taskbar_can_previous_ = false;
  bool taskbar_can_next_ = false;
  int64_t taskbar_position_ms_ = 0;
  int64_t taskbar_duration_ms_ = 0;
  HICON thumb_prev_icon_ = nullptr;
  HICON thumb_play_icon_ = nullptr;
  HICON thumb_pause_icon_ = nullptr;
  HICON thumb_next_icon_ = nullptr;
  int thumb_icon_size_ = 0;
  bool thumb_icons_light_ = true;
  void(WINAPI* flush_menu_themes_)() = nullptr;
  bool shown_ = false;
  std::optional<bool> last_notified_window_visible_;
  bool restore_maximized_ = false;
  bool has_normal_rect_ = false;
  RECT last_normal_rect_ = {};
  bool fullscreen_ = false;
  WINDOWPLACEMENT fullscreen_restore_placement_ = {};
  LONG_PTR fullscreen_restore_style_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
