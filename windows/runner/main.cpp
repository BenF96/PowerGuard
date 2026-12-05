#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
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
  // Open at 1280x800 (logical px), shrunk to fit small screens, centered
  // in the primary monitor's work area (excluding the taskbar).
  RECT work_area;
  ::SystemParametersInfo(SPI_GETWORKAREA, 0, &work_area, 0);
  const POINT top_left = {work_area.left, work_area.top};
  const double scale =
      FlutterDesktopGetDpiForMonitor(::MonitorFromPoint(top_left, MONITOR_DEFAULTTOPRIMARY)) / 96.0;
  const int work_x = static_cast<int>(work_area.left / scale);
  const int work_y = static_cast<int>(work_area.top / scale);
  const int work_w = static_cast<int>((work_area.right - work_area.left) / scale);
  const int work_h = static_cast<int>((work_area.bottom - work_area.top) / scale);
  const unsigned int width = static_cast<unsigned int>(std::max(480, std::min(1280, work_w - 40)));
  const unsigned int height = static_cast<unsigned int>(std::max(640, std::min(800, work_h - 40)));
  Win32Window::Point origin(
      static_cast<unsigned int>(std::max(0, work_x + (work_w - static_cast<int>(width)) / 2)),
      static_cast<unsigned int>(std::max(0, work_y + (work_h - static_cast<int>(height)) / 2)));
  Win32Window::Size size(width, height);
  if (!window.Create(L"PowerGuard IoT", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
