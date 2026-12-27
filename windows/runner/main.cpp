#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"
#include "windows_shell_integration.h"

namespace {

constexpr wchar_t kAppDisplayName[] = L"CyShineMusic";
constexpr wchar_t kMainWindowPropName[] = L"CyShineMusic.MainWindow";

HWND FindExistingMainWindow() {
  HWND found = nullptr;
  ::EnumWindows(
      [](HWND hwnd, LPARAM lparam) -> BOOL {
        if (::GetPropW(hwnd, kMainWindowPropName) != nullptr) {
          wchar_t class_name[64] = {};
          if (::GetClassNameW(hwnd, class_name, 64) > 0 &&
              ::lstrcmpW(class_name, L"FLUTTER_RUNNER_WIN32_WINDOW") == 0) {
            *reinterpret_cast<HWND*>(lparam) = hwnd;
            return FALSE;
          }
        }
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&found));
  if (found != nullptr) {
    return found;
  }
  return ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", kAppDisplayName);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const auto initial_audio_path = ExtractAudioFilePathFromCommandLine();

  // Single-instance guard: if CyShineMusic is already running (including when
  // minimized to the system tray or displaying the current song in its title),
  // forward any audio file path and activate its window before exiting cleanly.
  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, FALSE, L"Local\\CyshineMusicSingleInstance");
  if (instance_mutex != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = FindExistingMainWindow();
    for (int attempt = 0; existing == nullptr && attempt < 15; ++attempt) {
      ::Sleep(40);
      existing = FindExistingMainWindow();
    }
    if (existing != nullptr) {
      DWORD existing_pid = 0;
      ::GetWindowThreadProcessId(existing, &existing_pid);
      if (existing_pid != 0) {
        ::AllowSetForegroundWindow(existing_pid);
      }
      if (initial_audio_path.has_value() && !initial_audio_path->empty()) {
        COPYDATASTRUCT cds = {};
        cds.dwData = kCopyDataOpenAudio;
        cds.cbData = static_cast<DWORD>(initial_audio_path->size());
        cds.lpData = const_cast<char*>(initial_audio_path->data());
        DWORD_PTR send_result = 0;
        ::SendMessageTimeoutW(existing, WM_COPYDATA, 0,
                              reinterpret_cast<LPARAM>(&cds),
                              SMTO_ABORTIFHUNG | SMTO_NORMAL, 5000,
                              &send_result);
      } else {
        const UINT activate_msg =
            ::RegisterWindowMessageW(L"CyshineMusic.ActivateWindow");
        if (activate_msg != 0) {
          ::PostMessageW(existing, activate_msg, 0, 0);
        }
      }
      ::CloseHandle(instance_mutex);
      return EXIT_SUCCESS;
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins (and for Start Menu shortcut AUMID registration below).
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // Bind an explicit AUMID and ensure Start Menu / registry metadata exists
  // before creating the main window or initializing SMTC so Windows 11 media
  // controls show "CyShineMusic" instead of "Unknown app".
  RegisterAppUserModelId();

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  if (initial_audio_path.has_value() && !initial_audio_path->empty()) {
    window.SetInitialAudioPath(*initial_audio_path);
  }
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(kAppDisplayName, origin, size)) {
    if (instance_mutex != nullptr) {
      ::CloseHandle(instance_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (instance_mutex != nullptr) {
    ::CloseHandle(instance_mutex);
  }
  return EXIT_SUCCESS;
}
