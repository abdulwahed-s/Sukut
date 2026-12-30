#pragma once
#include <windows.h>
#include <filesystem>
#include <string>
#include <thread>

namespace sukut::host {
// One Windows notification with a wide picture and two buttons. If Windows
// refuses it (notifications off, an old system), nothing happens.
class TrayToast {
 public:
  struct Text {
    std::wstring title, body, hint, open, never;
    std::filesystem::path picture, icon;
    bool arabic = false;
  };
  ~TrayToast() { Close(); }
  // Posts `message` with wparam 1 (open Sukut) or 2 (never show again).
  bool Show(const Text& text, HWND window, UINT message, bool packaged);
  void Close();
  static std::wstring Xml(const Text& text);

 private:
  std::thread thread_;
  HANDLE close_ = nullptr;
};
}  // namespace sukut::host
