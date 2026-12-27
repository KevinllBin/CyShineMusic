#ifndef RUNNER_WINDOWS_SHELL_INTEGRATION_H_
#define RUNNER_WINDOWS_SHELL_INTEGRATION_H_

#include <windows.h>

#include <optional>
#include <string>

// WM_COPYDATA identifier used to forward an external audio file path from a
// secondary instance to the running primary CyShineMusic window.
inline constexpr ULONG_PTR kCopyDataOpenAudio = 0x43534D41;  // 'CSMA'

// Explicit Application User Model ID (AUMID) shared by the process, registry
// metadata, and installer shortcuts so Windows SMTC and taskbar grouping
// resolve the app name ("CyShineMusic") and icon.
inline constexpr wchar_t kAppUserModelId[] = L"com.cyshine.music";

// Sets the current process's explicit AppUserModelID and registers per-user
// HKCU\Software\Classes\AppUserModelId\<AUMID> metadata (DisplayName/IconUri)
// so Windows 11 SMTC displays "CyShineMusic" and its icon instead of
// "Unknown app" even when launched outside an installed Start Menu shortcut.
void RegisterAppUserModelId();

// Parses command-line arguments and returns the first existing non-directory
// file path encoded as UTF-8, if any.
std::optional<std::string> ExtractAudioFilePathFromCommandLine();

// Registers per-user (HKCU) "Open with" menu entries for audio files using
// only Applications\<exe> and <ext>\OpenWithList\<exe>, without registering a
// ProgID or modifying file type names, file icons, or default handlers.
// Calls SHChangeNotify only when registry entries actually changed.
bool RegisterAudioFileAssociations();

// Removes per-user (HKCU) audio "Open with" entries (and any legacy ProgID
// keys) registered by this app without deleting shared extension keys.
bool UnregisterAudioFileAssociations();

// Returns true when Applications\<exe>\shell\open\command points to the
// current executable and .mp3\OpenWithList\<exe> exists in HKCU or HKLM.
bool IsAudioFileAssociationRegistered();

#endif  // RUNNER_WINDOWS_SHELL_INTEGRATION_H_
