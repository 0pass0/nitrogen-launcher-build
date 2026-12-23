/* Nitrogen launcher (Windows). Mirrors browser/app/nsBrowserApp.cpp: the
 * wrapper in nsWindowsWMain.cpp provides wmain and converts the arguments,
 * then this main loads libxul at runtime and calls XRE_main. */

#define XRE_WANT_ENVIRON
#include "nsWindowsWMain.cpp"

#include "application.ini.h"
#include "BinaryPath.h"
#include "XREChildData.h"
#include "mozilla/Bootstrap.h"
#include "mozilla/ProcessType.h"
#include "mozilla/UniquePtrExtensions.h"
#include "nsXULAppAPI.h"
#include "NitrogenSandbox.cpp"
#include <fcntl.h>
#include <io.h>
#include <sys/stat.h>

#if defined(XP_WIN) && defined(MOZ_SANDBOX)
#  include "mozilla/sandboxing/SandboxInitialization.h"
#endif

#include <stdio.h>
#include <string.h>
#include <windows.h>

// Path of the startup log, %LOCALAPPDATA%\Nitrogen\launch.log. The directory
// comes from GetEnvironmentVariableA rather than getenv, because this runs
// before the CRT's narrow environment is guaranteed to exist.
static bool LaunchLogPath(char* aBuffer, size_t aSize) {
  char base[MAX_PATH];
  if (!GetEnvironmentVariableA("LOCALAPPDATA", base, MAX_PATH)) return false;
  char dir[MAX_PATH];
  snprintf(dir, sizeof(dir), "%s\\Nitrogen", base);
  CreateDirectoryA(dir, nullptr);
  snprintf(aBuffer, aSize, "%s\\launch.log", dir);
  return true;
}

// Appends one line to the startup log. A GUI build has no console, so every
// startup step records itself here.
static void LaunchLog(const char* message) {
  char file[MAX_PATH];
  if (!LaunchLogPath(file, sizeof(file))) return;
  FILE* log = fopen(file, "a");
  if (!log) return;
  fprintf(log, "%s\n", message);
  fclose(log);
}

// Gecko reports a failed MOZ_CRASH or MOZ_RELEASE_ASSERT by writing the reason
// to stderr and then calling __debugbreak, which reaches Windows as
// 0x80000003. A GUI program has no console to receive that text, so the crash
// arrives with no explanation at all. Point stderr at the log instead.
static void RedirectStderrToLog() {
  char file[MAX_PATH];
  if (!LaunchLogPath(file, sizeof(file))) return;
  // Redirect the descriptor rather than reopening the stderr FILE. freopen_s
  // reports bad arguments through the CRT invalid-parameter handler, which
  // raises a fast-fail that no exception filter can catch, so a mistake here
  // kills the process with nothing in the log. dup2 cannot fail that way.
  int descriptor = _open(file, _O_WRONLY | _O_CREAT | _O_APPEND | _O_BINARY,
                         _S_IREAD | _S_IWRITE);
  if (descriptor < 0) return;
  // _open returns the lowest free descriptor, which can be 2 when the process
  // has no standard handles. Duplicating 2 onto itself then closing it would
  // leave stderr pointing at a closed descriptor, and every later write from
  // Gecko would fail silently - which is the one thing this function exists to
  // prevent.
  if (descriptor != 2) {
    if (_dup2(descriptor, 2) != 0) {
      _close(descriptor);
      return;
    }
    _close(descriptor);
  }
  // Without this the C runtime buffers stderr, because descriptor 2 is now a
  // file rather than a console. Gecko's diagnostics then sit in that buffer and
  // are discarded when the process dies abruptly, which is exactly the case
  // they are needed for.
  setvbuf(stderr, nullptr, _IONBF, 0);
}

// Turns a bare 0xC0000005 into a named fault, so a crash report says which module
// faulted and at what address instead of only an exit code.
static LONG WINAPI NitrogenUnhandledException(EXCEPTION_POINTERS* info) {
  const void* address = info->ExceptionRecord->ExceptionAddress;
  char module[MAX_PATH] = "an unknown module";
  HMODULE handle = nullptr;
  if (GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                             GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                         reinterpret_cast<LPCSTR>(address), &handle)) {
    GetModuleFileNameA(handle, module, MAX_PATH);
  }
  char message[2 * MAX_PATH + 96];
  snprintf(message, sizeof(message),
           "unhandled exception 0x%08lX at %p (module base %p, offset 0x%llX) in %s",
           static_cast<unsigned long>(info->ExceptionRecord->ExceptionCode),
           address, static_cast<const void*>(handle),
           static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(address) -
                                           reinterpret_cast<uintptr_t>(handle)),
           module);
  LaunchLog(message);
  return EXCEPTION_EXECUTE_HANDLER;
}

// Records whether a file the runtime needs sits beside the executable.
static void LogPresence(const char* directory, const char* name) {
  char path[MAX_PATH];
  snprintf(path, sizeof(path), "%s\\%s", directory, name);
  char message[MAX_PATH + 64];
  snprintf(message, sizeof(message), "%s: %s", name,
           GetFileAttributesA(path) == INVALID_FILE_ATTRIBUTES ? "missing"
                                                               : "present");
  LaunchLog(message);
}

// browser/app/nsBrowserApp.cpp defines this locally; the toolkit headers do not
// export it. It matches "-name", "--name" and "/name".
#define strcasecmp _stricmp
static bool IsArg(const char* arg, const char* s) {
  if (*arg == '-') {
    if (*++arg == '-') ++arg;
    return !strcasecmp(arg, s);
  }
  return *arg == '/' && !strcasecmp(++arg, s);
}

// Written as the first line of every launch log. A log that does not carry the
// current stamp did not come from this binary, which is otherwise impossible to
// tell once several builds are extracted side by side.
static const char* kLauncherBuild = "launcher build 2026-12-23.5";

int main(int argc, char* argv[], char* envp[]) {
  SetUnhandledExceptionFilter(NitrogenUnhandledException);
  LaunchLog(kLauncherBuild);
  LaunchLog("main: start");
  LaunchLog("main: redirecting stderr");
  RedirectStderrToLog();
  LaunchLog("main: stderr redirected");

  // Gecko launches a renderer by re-running this executable with
  // "-contentproc <type> <child id>". Nothing else records those, and
  // XRE_InitChildProcess expects them already removed from argv, so read them
  // here exactly as browser/app/nsBrowserApp.cpp does.
  if (argc > 1 && IsArg(argv[1], "contentproc")) {
    mozilla::SetGeckoProcessType(argv[--argc]);
    mozilla::SetGeckoChildID(argv[--argc]);
  }
  mozilla::UniqueFreePtr<char> exePath = mozilla::BinaryPath::Get();
  if (!exePath) {
    LaunchLog("main: BinaryPath failed");
    return 1;
  }
  {
    char line[MAX_PATH + 16];
    snprintf(line, sizeof(line), "main: exe %s", exePath.get());
    LaunchLog(line);
    char directory[MAX_PATH];
    snprintf(directory, sizeof(directory), "%s", exePath.get());
    char* separator = strrchr(directory, '\\');
    if (separator) {
      *separator = 0;
      LogPresence(directory, "xul.dll");
      LogPresence(directory, "mozglue.dll");
      LogPresence(directory, "application.ini");
    }
  }
  LaunchLog("main: BinaryPath ok");

  // Asked before any window exists. Choosing the sandbox hands the launch to
  // Windows Sandbox and ends this process, so a Nitrogen window is never shown
  // running outside the isolation the user asked for. Content processes return
  // above and never reach this.
  {
    bool alreadySandboxed = false;
    bool skipPrompt = false;
    for (int index = 1; index < argc; index++) {
      if (IsArg(argv[index], "nitrogen-sandboxed")) alreadySandboxed = true;
      if (IsArg(argv[index], "nitrogen-no-ask")) skipPrompt = true;
    }
    if (getenv("NITROGEN_NO_ASK")) skipPrompt = true;

    if (!alreadySandboxed && !skipPrompt) {
      char reason[512];
      reason[0] = 0;
      nitrogen::LaunchChoice choice =
          nitrogen::AskLaunchChoice(reason, sizeof(reason));
      if (choice == nitrogen::kLaunchCancel) {
        LaunchLog("main: cancelled at the sandbox prompt");
        return 0;
      }
      if (choice == nitrogen::kLaunchSandbox) {
        char directory[MAX_PATH];
        snprintf(directory, sizeof(directory), "%s", exePath.get());
        char* separator = strrchr(directory, '\\');
        if (separator) {
          *separator = 0;
        }
        wchar_t wide[MAX_PATH];
        MultiByteToWideChar(CP_UTF8, 0, directory, -1, wide, MAX_PATH);
        if (nitrogen::StartSandboxed(wide, reason, sizeof(reason))) {
          LaunchLog("main: handed off to Windows Sandbox");
          return 0;
        }
        char line[MAX_PATH + 64];
        snprintf(line, sizeof(line), "main: sandbox hand-off failed: %s", reason);
        LaunchLog(line);
        MessageBoxW(nullptr,
                    L"Windows Sandbox could not be started. Nitrogen will not "
                    L"start unsandboxed when isolation was requested.",
                    L"Nitrogen", MB_OK | MB_ICONERROR);
        return 1;
      }
      LaunchLog("main: starting normally");
    }
  }

  auto bootstrapResult = mozilla::GetBootstrap(
      exePath.get(), mozilla::LibLoadingStrategy::ReadAhead);
  if (bootstrapResult.isErr()) {
    LaunchLog("main: GetBootstrap failed");
    return 1;
  }
  LaunchLog("main: GetBootstrap ok");
  mozilla::Bootstrap::UniquePtr bootstrap = bootstrapResult.unwrap();

  bootstrap->NS_LogInit();
  LaunchLog("main: NS_LogInit ok");

  // Gecko starts content processes by running this same executable with
  // -contentproc. Those must hand control to XRE_InitChildProcess; going
  // through XRE_main in a child would start a second browser instead.
  if (mozilla::GetGeckoProcessType() != GeckoProcessType_Default) {
    XREChildData childData;
#if defined(XP_WIN) && defined(MOZ_SANDBOX)
    if (IsSandboxedProcess()) {
      childData.sandboxTargetServices =
          mozilla::sandboxing::GetInitializedTargetServices();
      if (!childData.sandboxTargetServices) {
        LaunchLog("child: target services failed");
        return 1;
      }
      LaunchLog("child: target services ok");
    }
#endif
    LaunchLog("child: calling XRE_InitChildProcess");
    nsresult rv = bootstrap->XRE_InitChildProcess(argc, argv, &childData);
    char done[64];
    snprintf(done, sizeof(done), "child: XRE_InitChildProcess returned %d",
             static_cast<int>(rv));
    LaunchLog(done);
    bootstrap->NS_LogTerm();
    return static_cast<int>(rv);
  }

  // BootstrapConfig is a plain aggregate with no default member initialisers, so
  // declaring it without braces leaves appDataPath and sandboxBrokerServices
  // holding stack garbage. appDataPath is read as a C string during startup, and
  // garbage there crashed strlen() inside ucrtbase.dll before the first window.
  mozilla::BootstrapConfig config{};
  config.appData = &sAppData;

#if defined(XP_WIN) && defined(MOZ_SANDBOX)
  // Gecko refuses to continue without broker services once remote tabs are
  // expected: nsAppRunner MOZ_CRASHes with "Failed to initialize broker
  // services, can't continue." rather than start content processes it cannot
  // sandbox. Firefox's launcher initialises them here and gives up with 255 if
  // it cannot, so Nitrogen does the same. This is also what puts content
  // processes inside the Chromium sandbox.
  sandbox::BrokerServices* brokerServices =
      mozilla::sandboxing::GetInitializedBrokerServices();
  if (!brokerServices) {
    LaunchLog("main: broker services failed");
    return 255;
  }
  config.sandboxBrokerServices = brokerServices;
  LaunchLog("main: broker services ok");
#endif

  LaunchLog("main: calling XRE_main");
  int rv = bootstrap->XRE_main(argc, argv, config);
  char done[64];
  snprintf(done, sizeof(done), "main: XRE_main returned %d", rv);
  LaunchLog(done);
  bootstrap->NS_LogTerm();
  LaunchLog("main: end");
  return rv;
}
