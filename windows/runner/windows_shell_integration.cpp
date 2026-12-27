#include "windows_shell_integration.h"

#include <knownfolders.h>
#include <propkey.h>
#include <propvarutil.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <algorithm>
#include <cwchar>
#include <vector>

#include "utils.h"

#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "propsys.lib")
#pragma comment(lib, "shell32.lib")

namespace {

constexpr wchar_t kLegacyProgId[] = L"CyShineMusic.AudioFile";
constexpr wchar_t kLegacyProgIdKey[] =
    L"Software\\Classes\\CyShineMusic.AudioFile";
constexpr wchar_t kLegacyCapabilitiesKey[] =
    L"Software\\CyShineMusic\\Capabilities";
constexpr wchar_t kLegacyRegisteredAppsKey[] =
    L"Software\\RegisteredApplications";
constexpr wchar_t kAppName[] = L"CyShineMusic";

constexpr const wchar_t* kAudioExtensions[] = {
    L".mp3",  L".flac", L".m4a",  L".alac", L".aac",  L".ogg",
    L".opus", L".wav",  L".aif",  L".aiff", L".wma",  L".m4b",
};

std::wstring GetExecutablePath() {
  std::wstring buffer(MAX_PATH, L'\0');
  for (;;) {
    const DWORD written = ::GetModuleFileNameW(
        nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (written == 0) {
      return {};
    }
    if (written < buffer.size() - 1) {
      buffer.resize(written);
      return buffer;
    }
    if (buffer.size() >= 32768) {
      return {};
    }
    buffer.resize(buffer.size() * 2);
  }
}

std::wstring GetExecutableFileName(const std::wstring& exe_path) {
  const size_t sep = exe_path.find_last_of(L"\\/");
  if (sep == std::wstring::npos || sep + 1 >= exe_path.size()) {
    return L"CyShineMusic.exe";
  }
  return exe_path.substr(sep + 1);
}

bool ReadRegSzValue(HKEY root, const wchar_t* subkey, const wchar_t* value_name,
                    std::wstring* out) {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(root, subkey, 0, KEY_READ, &key) != ERROR_SUCCESS) {
    return false;
  }
  DWORD type = 0;
  DWORD size = 0;
  LSTATUS status =
      ::RegQueryValueExW(key, value_name, nullptr, &type, nullptr, &size);
  if (status != ERROR_SUCCESS || type != REG_SZ) {
    ::RegCloseKey(key);
    return false;
  }
  if (size == 0) {
    ::RegCloseKey(key);
    if (out != nullptr) {
      out->clear();
    }
    return true;
  }
  const size_t wchar_count = (size + sizeof(wchar_t) - 1) / sizeof(wchar_t);
  std::wstring buffer(wchar_count, L'\0');
  DWORD read_size = size;
  status = ::RegQueryValueExW(key, value_name, nullptr, &type,
                              reinterpret_cast<LPBYTE>(buffer.data()),
                              &read_size);
  ::RegCloseKey(key);
  if (status != ERROR_SUCCESS || type != REG_SZ) {
    return false;
  }
  while (!buffer.empty() && buffer.back() == L'\0') {
    buffer.pop_back();
  }
  if (out != nullptr) {
    *out = std::move(buffer);
  }
  return true;
}

bool RegKeyExists(HKEY root, const wchar_t* subkey) {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(root, subkey, 0, KEY_READ, &key) != ERROR_SUCCESS) {
    return false;
  }
  ::RegCloseKey(key);
  return true;
}

void EnsureRegKeyExists(HKEY root, const wchar_t* subkey, bool* changed,
                        bool* all_ok) {
  HKEY key = nullptr;
  DWORD disposition = 0;
  const LSTATUS status = ::RegCreateKeyExW(
      root, subkey, 0, nullptr, REG_OPTION_NON_VOLATILE, KEY_READ, nullptr,
      &key, &disposition);
  if (status != ERROR_SUCCESS) {
    *all_ok = false;
    return;
  }
  ::RegCloseKey(key);
  if (disposition == REG_CREATED_NEW_KEY) {
    *changed = true;
  }
}

void SetRegSzIfChanged(HKEY root, const wchar_t* subkey,
                       const wchar_t* value_name, const std::wstring& value,
                       bool* changed, bool* all_ok) {
  std::wstring existing;
  if (ReadRegSzValue(root, subkey, value_name, &existing) &&
      existing == value) {
    return;
  }
  HKEY key = nullptr;
  if (::RegCreateKeyExW(root, subkey, 0, nullptr, REG_OPTION_NON_VOLATILE,
                        KEY_SET_VALUE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
    *all_ok = false;
    return;
  }
  const DWORD byte_size =
      static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
  const LSTATUS status = ::RegSetValueExW(
      key, value_name, 0, REG_SZ,
      reinterpret_cast<const BYTE*>(value.c_str()), byte_size);
  ::RegCloseKey(key);
  if (status == ERROR_SUCCESS) {
    *changed = true;
  } else {
    *all_ok = false;
  }
}

void DeleteRegValueIfPresent(HKEY root, const wchar_t* subkey,
                             const wchar_t* value_name, bool* changed,
                             bool* all_ok) {
  HKEY key = nullptr;
  const LSTATUS open_status =
      ::RegOpenKeyExW(root, subkey, 0, KEY_SET_VALUE, &key);
  if (open_status == ERROR_FILE_NOT_FOUND ||
      open_status == ERROR_PATH_NOT_FOUND) {
    return;
  }
  if (open_status != ERROR_SUCCESS) {
    *all_ok = false;
    return;
  }
  const LSTATUS status = ::RegDeleteValueW(key, value_name);
  ::RegCloseKey(key);
  if (status == ERROR_SUCCESS) {
    *changed = true;
  } else if (status != ERROR_FILE_NOT_FOUND &&
             status != ERROR_PATH_NOT_FOUND) {
    *all_ok = false;
  }
}

void DeleteRegTreeIfPresent(HKEY root, const wchar_t* subkey, bool* changed,
                            bool* all_ok) {
  const LSTATUS status = ::RegDeleteTreeW(root, subkey);
  if (status == ERROR_SUCCESS) {
    *changed = true;
  } else if (status != ERROR_FILE_NOT_FOUND &&
             status != ERROR_PATH_NOT_FOUND) {
    *all_ok = false;
  }
}

void CleanupLegacyProgIdRegistration(const std::wstring& exe_name,
                                     bool* changed, bool* all_ok) {
  const std::wstring legacy_app_icon_key =
      L"Software\\Classes\\Applications\\" + exe_name + L"\\DefaultIcon";
  DeleteRegTreeIfPresent(HKEY_CURRENT_USER, kLegacyProgIdKey, changed, all_ok);
  DeleteRegTreeIfPresent(HKEY_CURRENT_USER, legacy_app_icon_key.c_str(),
                         changed, all_ok);
  DeleteRegTreeIfPresent(HKEY_CURRENT_USER, kLegacyCapabilitiesKey, changed,
                         all_ok);
  DeleteRegValueIfPresent(HKEY_CURRENT_USER, kLegacyRegisteredAppsKey, kAppName,
                          changed, all_ok);

  for (const wchar_t* ext : kAudioExtensions) {
    const std::wstring open_with_progids_key =
        std::wstring(L"Software\\Classes\\") + ext + L"\\OpenWithProgids";
    DeleteRegValueIfPresent(HKEY_CURRENT_USER, open_with_progids_key.c_str(),
                            kLegacyProgId, changed, all_ok);
  }
}

std::wstring BuildOpenCommand(const std::wstring& exe_path) {
  return L"\"" + exe_path + L"\" \"%1\"";
}

bool FileExists(const std::wstring& path) {
  if (path.empty()) {
    return false;
  }
  const DWORD attrs = ::GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::wstring ResolveAppIconPath(const std::wstring& exe_path) {
  if (exe_path.empty()) {
    return {};
  }
  const size_t sep = exe_path.find_last_of(L"\\/");
  if (sep != std::wstring::npos) {
    const std::wstring logo_path =
        exe_path.substr(0, sep + 1) + L"data\\flutter_assets\\logo.png";
    if (FileExists(logo_path)) {
      return logo_path;
    }
  }
  return exe_path;
}

std::wstring GetDirectoryName(const std::wstring& path) {
  const size_t sep = path.find_last_of(L"\\/");
  if (sep == std::wstring::npos) {
    return {};
  }
  return path.substr(0, sep);
}

bool EnsureShortcutHasAumid(const std::wstring& shortcut_path,
                            const std::wstring& exe_path, bool create_if_new) {
  using Microsoft::WRL::ComPtr;

  ComPtr<IShellLinkW> shell_link;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(shell_link.GetAddressOf()))) ||
      !shell_link) {
    return false;
  }

  ComPtr<IPersistFile> persist_file;
  if (FAILED(shell_link.As(&persist_file)) || !persist_file) {
    return false;
  }

  const bool exists = FileExists(shortcut_path);
  if (!exists && !create_if_new) {
    return false;
  }

  bool needs_save = false;
  if (exists) {
    if (FAILED(persist_file->Load(shortcut_path.c_str(), STGM_READWRITE))) {
      return false;
    }
    wchar_t target_buf[MAX_PATH] = {};
    if (FAILED(shell_link->GetPath(target_buf, MAX_PATH, nullptr, 0)) ||
        !FileExists(target_buf)) {
      shell_link->SetPath(exe_path.c_str());
      const std::wstring dir = GetDirectoryName(exe_path);
      if (!dir.empty()) {
        shell_link->SetWorkingDirectory(dir.c_str());
      }
      shell_link->SetIconLocation(exe_path.c_str(), 0);
      needs_save = true;
    }
  } else {
    shell_link->SetPath(exe_path.c_str());
    const std::wstring dir = GetDirectoryName(exe_path);
    if (!dir.empty()) {
      shell_link->SetWorkingDirectory(dir.c_str());
    }
    shell_link->SetDescription(kAppName);
    shell_link->SetIconLocation(exe_path.c_str(), 0);
    needs_save = true;
  }

  ComPtr<IPropertyStore> prop_store;
  if (FAILED(shell_link.As(&prop_store)) || !prop_store) {
    return false;
  }

  PROPVARIANT current_aumid;
  ::PropVariantInit(&current_aumid);
  bool aumid_matches = false;
  if (SUCCEEDED(prop_store->GetValue(PKEY_AppUserModel_ID, &current_aumid))) {
    if (current_aumid.vt == VT_LPWSTR && current_aumid.pwszVal != nullptr &&
        ::lstrcmpW(current_aumid.pwszVal, kAppUserModelId) == 0) {
      aumid_matches = true;
    }
    ::PropVariantClear(&current_aumid);
  }

  if (!aumid_matches) {
    PROPVARIANT new_aumid;
    ::PropVariantInit(&new_aumid);
    if (FAILED(::InitPropVariantFromString(kAppUserModelId, &new_aumid))) {
      return false;
    }
    const HRESULT set_hr =
        prop_store->SetValue(PKEY_AppUserModel_ID, new_aumid);
    ::PropVariantClear(&new_aumid);
    if (FAILED(set_hr) || FAILED(prop_store->Commit())) {
      return false;
    }
    needs_save = true;
  }

  if (!needs_save) {
    return true;
  }

  return SUCCEEDED(persist_file->Save(shortcut_path.c_str(), TRUE));
}

void EnsureStartMenuShortcutAumid(const std::wstring& exe_path) {
  if (exe_path.empty()) {
    return;
  }
  PWSTR programs_dir = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_Programs, 0, nullptr,
                                    &programs_dir)) ||
      programs_dir == nullptr) {
    return;
  }
  const std::wstring base(programs_dir);
  ::CoTaskMemFree(programs_dir);

  const std::wstring root_lnk = base + L"\\CyShineMusic.lnk";
  const std::wstring folder_lnk = base + L"\\CyShineMusic\\CyShineMusic.lnk";

  bool updated_existing = false;
  if (FileExists(root_lnk)) {
    EnsureShortcutHasAumid(root_lnk, exe_path, false);
    updated_existing = true;
  }
  if (FileExists(folder_lnk)) {
    EnsureShortcutHasAumid(folder_lnk, exe_path, false);
    updated_existing = true;
  }
  if (!updated_existing) {
    EnsureShortcutHasAumid(root_lnk, exe_path, true);
  }
}

}  // namespace

void RegisterAppUserModelId() {
  ::SetCurrentProcessExplicitAppUserModelID(kAppUserModelId);

  const std::wstring exe_path = GetExecutablePath();
  const std::wstring aumid_key =
      std::wstring(L"Software\\Classes\\AppUserModelId\\") + kAppUserModelId;
  bool changed = false;
  bool all_ok = true;
  SetRegSzIfChanged(HKEY_CURRENT_USER, aumid_key.c_str(), L"DisplayName",
                    kAppName, &changed, &all_ok);

  const std::wstring icon_path = ResolveAppIconPath(exe_path);
  if (!icon_path.empty()) {
    SetRegSzIfChanged(HKEY_CURRENT_USER, aumid_key.c_str(), L"IconUri",
                      icon_path, &changed, &all_ok);
  }

  // Windows 11 Quick Settings SMTC resolves the app name and icon via a Start
  // Menu shortcut whose PKEY_AppUserModel_ID matches the process AUMID.
  EnsureStartMenuShortcutAumid(exe_path);
}

std::optional<std::string> ExtractAudioFilePathFromCommandLine() {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::nullopt;
  }

  std::optional<std::string> result;
  for (int i = 1; i < argc; ++i) {
    const wchar_t* raw = argv[i];
    if (raw == nullptr || raw[0] == L'\0') {
      continue;
    }
    if (raw[0] == L'-' || raw[0] == L'/') {
      continue;
    }

    std::wstring candidate(raw);
    std::replace(candidate.begin(), candidate.end(), L'/', L'\\');

    const DWORD required =
        ::GetFullPathNameW(candidate.c_str(), 0, nullptr, nullptr);
    std::wstring full_path = candidate;
    if (required > 0) {
      std::vector<wchar_t> buffer(static_cast<size_t>(required), L'\0');
      const DWORD written = ::GetFullPathNameW(
          candidate.c_str(), required, buffer.data(), nullptr);
      if (written > 0 && written < required) {
        full_path.assign(buffer.data(), written);
      }
    }

    const DWORD attrs = ::GetFileAttributesW(full_path.c_str());
    if (attrs != INVALID_FILE_ATTRIBUTES &&
        (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      std::string utf8 = Utf8FromUtf16(full_path.c_str());
      if (!utf8.empty()) {
        result = std::move(utf8);
        break;
      }
    }
  }

  ::LocalFree(argv);
  return result;
}

bool RegisterAudioFileAssociations() {
  const std::wstring exe_path = GetExecutablePath();
  if (exe_path.empty()) {
    return false;
  }
  const std::wstring exe_name = GetExecutableFileName(exe_path);
  const std::wstring command_value = BuildOpenCommand(exe_path);
  const std::wstring app_key = L"Software\\Classes\\Applications\\" + exe_name;
  const std::wstring app_open_key = app_key + L"\\shell\\open";
  const std::wstring app_cmd_key = app_open_key + L"\\command";
  const std::wstring app_types_key = app_key + L"\\SupportedTypes";

  bool changed = false;
  bool all_ok = true;

  // Migrate away from older builds that registered a ProgID / DefaultIcon.
  CleanupLegacyProgIdRegistration(exe_name, &changed, &all_ok);

  SetRegSzIfChanged(HKEY_CURRENT_USER, app_key.c_str(), L"FriendlyAppName",
                    kAppName, &changed, &all_ok);
  SetRegSzIfChanged(HKEY_CURRENT_USER, app_open_key.c_str(), L"FriendlyAppName",
                    kAppName, &changed, &all_ok);
  SetRegSzIfChanged(HKEY_CURRENT_USER, app_cmd_key.c_str(), nullptr,
                    command_value, &changed, &all_ok);

  for (const wchar_t* ext : kAudioExtensions) {
    SetRegSzIfChanged(HKEY_CURRENT_USER, app_types_key.c_str(), ext, L"",
                      &changed, &all_ok);
    const std::wstring open_with_list_key =
        std::wstring(L"Software\\Classes\\") + ext + L"\\OpenWithList\\" +
        exe_name;
    EnsureRegKeyExists(HKEY_CURRENT_USER, open_with_list_key.c_str(), &changed,
                       &all_ok);
  }

  if (changed) {
    ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  }
  return all_ok;
}

bool UnregisterAudioFileAssociations() {
  const std::wstring exe_path = GetExecutablePath();
  const std::wstring exe_name =
      exe_path.empty() ? L"CyShineMusic.exe" : GetExecutableFileName(exe_path);
  const std::wstring app_key = L"Software\\Classes\\Applications\\" + exe_name;

  bool changed = false;
  bool all_ok = true;

  CleanupLegacyProgIdRegistration(exe_name, &changed, &all_ok);
  DeleteRegTreeIfPresent(HKEY_CURRENT_USER, app_key.c_str(), &changed, &all_ok);

  for (const wchar_t* ext : kAudioExtensions) {
    const std::wstring open_with_list_key =
        std::wstring(L"Software\\Classes\\") + ext + L"\\OpenWithList\\" +
        exe_name;
    DeleteRegTreeIfPresent(HKEY_CURRENT_USER, open_with_list_key.c_str(),
                           &changed, &all_ok);
  }

  if (changed) {
    ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  }
  return all_ok;
}

bool IsAudioFileAssociationRegistered() {
  const std::wstring exe_path = GetExecutablePath();
  if (exe_path.empty()) {
    return false;
  }
  const std::wstring exe_name = GetExecutableFileName(exe_path);
  const std::wstring expected_command = BuildOpenCommand(exe_path);
  const std::wstring app_cmd_key =
      L"Software\\Classes\\Applications\\" + exe_name + L"\\shell\\open\\command";
  const std::wstring mp3_open_with_key =
      L"Software\\Classes\\.mp3\\OpenWithList\\" + exe_name;

  std::wstring registered_command;
  if (!ReadRegSzValue(HKEY_CURRENT_USER, app_cmd_key.c_str(), nullptr,
                      &registered_command) &&
      !ReadRegSzValue(HKEY_LOCAL_MACHINE, app_cmd_key.c_str(), nullptr,
                      &registered_command)) {
    return false;
  }
  if (::_wcsicmp(registered_command.c_str(), expected_command.c_str()) != 0) {
    return false;
  }

  return RegKeyExists(HKEY_CURRENT_USER, mp3_open_with_key.c_str()) ||
         RegKeyExists(HKEY_LOCAL_MACHINE, mp3_open_with_key.c_str());
}
