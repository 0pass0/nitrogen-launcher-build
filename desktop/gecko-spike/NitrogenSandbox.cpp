/* Sandbox choice for the Nitrogen launcher.

 * Asked before any window exists, because the answer decides whether this
 * process runs the browser at all: choosing the sandbox hands the job to
 * Windows Sandbox and exits, so the user never sees a Nitrogen window that is
 * running outside the isolation they asked for.

 * The sandbox option is offered only when Windows Sandbox is actually present.
 * When it is not, the dialog says so and the only ways out are starting
 * normally or cancelling. A failed hand-off is reported and the launcher exits
 * non-zero rather than quietly starting unsandboxed, because silently dropping
 * a requested security boundary is worse than refusing to start.
 */

#ifndef NITROGEN_SANDBOX_INCLUDED
#define NITROGEN_SANDBOX_INCLUDED

#include <windows.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace nitrogen {

enum LaunchChoice {
  kLaunchNormal = 0,
  kLaunchSandbox = 1,
  kLaunchCancel = 2,
};

static bool FileExistsW(const wchar_t* path) {
  DWORD attributes = GetFileAttributesW(path);
  return attributes != INVALID_FILE_ATTRIBUTES &&
         !(attributes & FILE_ATTRIBUTE_DIRECTORY);
}

static bool SandboxExecutable(wchar_t* out, size_t count) {
  wchar_t system[MAX_PATH];
  UINT length = GetSystemDirectoryW(system, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) {
    return false;
  }
  int written = _snwprintf_s(out, count, _TRUNCATE,
                             L"%s\\WindowsSandbox.exe", system);
  return written > 0;
}

/* Windows removes the Windows Sandbox payload when the optional feature is
 * turned off, so the executable being present is the check that needs no
 * administrator rights. */
static bool SandboxAvailable() {
  wchar_t executable[MAX_PATH];
  return SandboxExecutable(executable, MAX_PATH) && FileExistsW(executable);
}

static void Utf16ToUtf8(const wchar_t* source, char* destination, size_t count) {
  if (!count) {
    return;
  }
  int written = WideCharToMultiByte(CP_UTF8, 0, source, -1, destination,
                                    (int)count - 1, nullptr, nullptr);
  destination[written > 0 ? written : 0] = 0;
}

static bool EnsureDirectory(const wchar_t* path) {
  if (CreateDirectoryW(path, nullptr)) {
    return true;
  }
  return GetLastError() == ERROR_ALREADY_EXISTS;
}

/* Writes the sandbox definition and starts Windows Sandbox. Returns false and
 * fills `reason` when the hand-off did not happen. */
static bool StartSandboxed(const wchar_t* applicationDirectory, char* reason,
                           size_t reasonCount) {
  wchar_t executable[MAX_PATH];
  if (!SandboxExecutable(executable, MAX_PATH) || !FileExistsW(executable)) {
    snprintf(reason, reasonCount,
             "Windows Sandbox is not installed on this device.");
    return false;
  }

  const wchar_t* localAppData = _wgetenv(L"LOCALAPPDATA");
  if (!localAppData || !*localAppData) {
    snprintf(reason, reasonCount, "LOCALAPPDATA is not set.");
    return false;
  }

  wchar_t directory[MAX_PATH];
  if (_snwprintf_s(directory, MAX_PATH, _TRUNCATE, L"%s\\Nitrogen",
                   localAppData) <= 0) {
    snprintf(reason, reasonCount, "The Nitrogen data directory path is too long.");
    return false;
  }
  EnsureDirectory(directory);

  wchar_t definition[MAX_PATH];
  if (_snwprintf_s(definition, MAX_PATH, _TRUNCATE, L"%s\\sandbox.wsb",
                   directory) <= 0) {
    snprintf(reason, reasonCount, "The sandbox definition path is too long.");
    return false;
  }

  char host[1024];
  Utf16ToUtf8(applicationDirectory, host, sizeof(host));

  FILE* file = _wfopen(definition, L"wb");
  if (!file) {
    snprintf(reason, reasonCount, "The sandbox definition could not be written.");
    return false;
  }
  fprintf(file,
          "<Configuration>\n"
          "  <Networking>Enable</Networking>\n"
          "  <MappedFolders>\n"
          "    <MappedFolder>\n"
          "      <HostFolder>%s</HostFolder>\n"
          "      <SandboxFolder>C:\\Nitrogen</SandboxFolder>\n"
          "      <ReadOnly>true</ReadOnly>\n"
          "    </MappedFolder>\n"
          "  </MappedFolders>\n"
          "  <LogonCommand>\n"
          "    <Command>C:\\Nitrogen\\nitrogen.exe -nitrogen-sandboxed</Command>\n"
          "  </LogonCommand>\n"
          "</Configuration>\n",
          host);
  fclose(file);

  wchar_t command[MAX_PATH * 2];
  if (_snwprintf_s(command, MAX_PATH * 2, _TRUNCATE, L"\"%s\" \"%s\"",
                   executable, definition) <= 0) {
    snprintf(reason, reasonCount, "The Windows Sandbox command is too long.");
    return false;
  }

  STARTUPINFOW startup;
  PROCESS_INFORMATION process;
  ZeroMemory(&startup, sizeof(startup));
  startup.cb = sizeof(startup);
  ZeroMemory(&process, sizeof(process));
  if (!CreateProcessW(executable, command, nullptr, nullptr, FALSE, 0,
                      nullptr, nullptr, &startup, &process)) {
    snprintf(reason, reasonCount,
             "Windows Sandbox could not be started (error %lu).",
             (unsigned long)GetLastError());
    return false;
  }
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return true;
}

/* Returns kLaunchSandbox only when the sandbox was actually started. */
static LaunchChoice AskLaunchChoice(char* reason, size_t reasonCount) {
  const wchar_t* title = L"Nitrogen";

  if (!SandboxAvailable()) {
    int answer = MessageBoxW(
        nullptr,
        L"Windows Sandbox is not available on this device.\n\n"
        L"To run Nitrogen isolated, enable the optional feature:\n"
        L"Windows Features > Windows Sandbox, then restart.\n\n"
        L"Start Nitrogen normally?",
        title, MB_OKCANCEL | MB_ICONINFORMATION | MB_DEFBUTTON1);
    return answer == IDOK ? kLaunchNormal : kLaunchCancel;
  }

  int answer = MessageBoxW(
      nullptr,
      L"Start Nitrogen inside Windows Sandbox?\n\n"
      L"Sandbox: isolated and disposable. Nothing is kept after you close it, "
      L"and the Nitrogen folder is mounted read-only.\n\n"
      L"Normal: runs on this PC and keeps your profile, history and settings.",
      title, MB_YESNOCANCEL | MB_ICONQUESTION | MB_DEFBUTTON2);
  if (answer == IDYES) {
    return kLaunchSandbox;
  }
  return answer == IDNO ? kLaunchNormal : kLaunchCancel;
}

}  // namespace nitrogen

#endif  // NITROGEN_SANDBOX_INCLUDED
