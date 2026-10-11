#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// A named mutex makes a second launch exit in milliseconds instead of
// booting a whole second Flutter engine. Without it every impatient
// double-click during a slow cold start becomes a full concurrent instance
// (~240MB each) and the instances contend on CPU, RAM and the SQLite file
// until all of them crawl - the retry cascade behind the startup complaints.
//
// A Dart-side guard cannot fix this: the second engine itself takes seconds
// to boot, so the check has to live here, before anything Flutter runs. A
// previous crash leaves the mutex abandoned, in which case CreateMutex
// reports success (abandonment only surfaces on Wait, which is never used)
// and the new instance simply becomes the running one.
constexpr wchar_t kSingleInstanceMutex[] =
    L"Local\\StudyReviewTrackerSingleInstance";

struct ForegroundSearch {
  DWORD current_pid;
  HWND found;
};

BOOL CALLBACK FindOtherInstanceWindow(HWND hwnd, LPARAM lparam) {
  auto* search = reinterpret_cast<ForegroundSearch*>(lparam);
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  if (pid == search->current_pid) {
    return TRUE;
  }
  // The Dart side renames the main window after boot, so match the window
  // class (owned by another process) rather than the title.
  wchar_t class_name[64] = {};
  if (::GetClassNameW(hwnd, class_name, 64) == 0) {
    return TRUE;
  }
  if (::lstrcmpW(class_name, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) {
    return TRUE;
  }
  if (!::IsWindowVisible(hwnd)) {
    return TRUE;
  }
  search->found = hwnd;
  return FALSE;
}

void FocusRunningInstance() {
  ForegroundSearch search{::GetCurrentProcessId(), nullptr};
  ::EnumWindows(FindOtherInstanceWindow, reinterpret_cast<LPARAM>(&search));
  if (search.found != nullptr) {
    ::ShowWindow(search.found, SW_RESTORE);
    ::SetForegroundWindow(search.found);
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  HANDLE single_instance =
      ::CreateMutexW(nullptr, FALSE, kSingleInstanceMutex);
  if (single_instance != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    FocusRunningInstance();
    ::CloseHandle(single_instance);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Study Review Tracker", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance != nullptr) {
    ::CloseHandle(single_instance);
  }
  return EXIT_SUCCESS;
}
