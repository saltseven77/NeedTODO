#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  static constexpr UINT kRestoreMessage = WM_APP + 42;
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> platform_channel_;
  HWND desktop_parent_ = nullptr;
  LONG_PTR original_style_ = 0;
  LONG_PTR original_ex_style_ = 0;
  RECT desktop_bounds_{};
  bool embedding_transition_ = false;
  bool first_frame_presented_ = false, pending_embed_ = false;
  static constexpr UINT kEmbedAfterFrame = WM_APP + 43;
  static constexpr UINT kEmbeddedFrame = WM_APP + 44;
  static constexpr UINT_PTR kEmbedWatchdog = 71;
  UINT_PTR embed_generation_ = 0;
  bool awaiting_embed_frame_ = false;
  int embed_checks_ = 0;
  int black_samples_ = 0;
  void CheckEmbeddedCalendar();
  void ReportEmbedFailure(const char* reason);
  void RefreshContent();
  bool SetDesktopEmbedded(bool enabled);
  bool tray_enabled_ = false;
  UINT taskbar_created_ = 0;
  bool SetTrayEnabled(bool enabled);
  void ShowTrayMenu();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
