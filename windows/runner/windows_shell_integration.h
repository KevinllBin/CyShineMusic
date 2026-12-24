#ifndef RUNNER_WINDOWS_SHELL_INTEGRATION_H_
#define RUNNER_WINDOWS_SHELL_INTEGRATION_H_

#include <windows.h>

#include <optional>
#include <string>

// WM_COPYDATA identifier used to forward an external audio file path from a
// secondary instance to the running primary CyShineMusic window.
inline constexpr ULONG_PTR kCopyDataOpenAudio = 0x43534D41;  // 'CSMA'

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
