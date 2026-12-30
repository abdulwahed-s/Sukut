#include "sukut-host/TrayToast.h"

#include <roapi.h>
#include <windows.data.xml.dom.h>
#include <windows.ui.notifications.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/implements.h>
#include <wrl/wrappers/corewrappers.h>

#include <atomic>
#include <memory>

namespace sukut::host {
namespace {
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;
namespace dom = ABI::Windows::Data::Xml::Dom;
namespace toast = ABI::Windows::UI::Notifications;
constexpr wchar_t kAppId[] = L"Altarafiyah.Sukut";
constexpr wchar_t kAppKey[] = L"Software\\Classes\\AppUserModelId\\Altarafiyah.Sukut";

std::wstring Escape(const std::wstring& text) {
  std::wstring out;
  for (const wchar_t c : text)
    if (c == L'&') out += L"&amp;"; else if (c == L'<') out += L"&lt;"; else if (c == L'>') out += L"&gt;";
    else if (c == L'"') out += L"&quot;"; else if (c == L'\'') out += L"&apos;"; else out += c;
  return out;
}
std::wstring FileUri(const std::filesystem::path& path) { return L"file:///" + Escape(path.generic_wstring()); }

// Only the portable copy needs this; the Store version has its own name.
void RegisterName(const std::filesystem::path& icon) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kAppKey, 0, nullptr, REG_OPTION_VOLATILE, KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) return;
  const auto set = [&](const wchar_t* name, const std::wstring& value) {
    RegSetValueExW(key, name, 0, REG_SZ, reinterpret_cast<const BYTE*>(value.c_str()), static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
  };
  set(L"DisplayName", L"Sukut");
  set(L"IconUri", icon.wstring());
  RegCloseKey(key);
}

using ActivatedHandler = ABI::Windows::Foundation::ITypedEventHandler<toast::ToastNotification*, IInspectable*>;

HRESULT Display(const TrayToast::Text& text, HWND window, UINT message, bool packaged,
                ComPtr<toast::IToastNotifier>& notifier, ComPtr<toast::IToastNotification>& shown) {
  ComPtr<IInspectable> instance;
  HRESULT hr = RoActivateInstance(HStringReference(RuntimeClass_Windows_Data_Xml_Dom_XmlDocument).Get(), &instance);
  ComPtr<dom::IXmlDocumentIO> io; ComPtr<dom::IXmlDocument> document;
  if (SUCCEEDED(hr)) hr = instance.As(&io);
  if (SUCCEEDED(hr)) hr = instance.As(&document);
  if (SUCCEEDED(hr)) hr = io->LoadXml(HStringReference(TrayToast::Xml(text).c_str()).Get());
  ComPtr<toast::IToastNotificationFactory> factory;
  if (SUCCEEDED(hr)) hr = RoGetActivationFactory(HStringReference(RuntimeClass_Windows_UI_Notifications_ToastNotification).Get(), IID_PPV_ARGS(&factory));
  if (SUCCEEDED(hr)) hr = factory->CreateToastNotification(document.Get(), &shown);
  ComPtr<toast::IToastNotificationManagerStatics> manager;
  if (SUCCEEDED(hr)) hr = RoGetActivationFactory(HStringReference(RuntimeClass_Windows_UI_Notifications_ToastNotificationManager).Get(), IID_PPV_ARGS(&manager));
  if (SUCCEEDED(hr)) hr = packaged ? manager->CreateToastNotifier(&notifier) : manager->CreateToastNotifierWithId(HStringReference(kAppId).Get(), &notifier);
  if (FAILED(hr)) return hr;
  auto handler = Microsoft::WRL::Callback<Microsoft::WRL::Implements<Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>, ActivatedHandler, Microsoft::WRL::FtmBase>>(
      [window, message](toast::IToastNotification*, IInspectable* value) -> HRESULT {
        ComPtr<toast::IToastActivatedEventArgs> args;
        Microsoft::WRL::Wrappers::HString argument;
        if (value && SUCCEEDED(value->QueryInterface(IID_PPV_ARGS(&args)))) args->get_Arguments(argument.GetAddressOf());
        const std::wstring chosen = argument.GetRawBuffer(nullptr);
        PostMessageW(window, message, chosen == L"never" ? 2 : 1, 0);
        return S_OK;
      });
  EventRegistrationToken token{};
  hr = shown->add_Activated(handler.Get(), &token);
  return SUCCEEDED(hr) ? notifier->Show(shown.Get()) : hr;
}
}  // namespace

std::wstring TrayToast::Xml(const Text& t) {
  // Silent: Sukut may be playing the sound the user listens to.
  return L"<toast launch=\"open\"><visual><binding template=\"ToastGeneric\"" + std::wstring(t.arabic ? L" lang=\"ar\"" : L"") + L"><image placement=\"hero\" src=\"" + FileUri(t.picture) +
      L"\"/><text>" + Escape(t.title) + L"</text><text>" + Escape(t.body) + L"</text><text>" + Escape(t.hint) +
      L"</text></binding></visual><actions><action content=\"" + Escape(t.open) + L"\" arguments=\"open\"/><action content=\"" +
      Escape(t.never) + L"\" arguments=\"never\"/></actions><audio silent=\"true\"/></toast>";
}

bool TrayToast::Show(const Text& text, HWND window, UINT message, bool packaged) {
  Close();
  close_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  // Shared, so that a very late answer never reaches a finished call.
  struct Reply { HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, nullptr); std::atomic<bool> shown = false; ~Reply() { if (ready) CloseHandle(ready); } };
  const auto reply = std::make_shared<Reply>();
  if (!close_ || !reply->ready) { Close(); return false; }
  // A thread of its own keeps the notification's buttons answering, and the
  // main thread's COM state as it was. It sleeps until Sukut is opened or ends.
  thread_ = std::thread([reply, text, window, message, packaged, close = close_] {
    if (FAILED(RoInitialize(RO_INIT_MULTITHREADED))) { SetEvent(reply->ready); return; }
    if (!packaged) RegisterName(text.icon);
    {
      ComPtr<toast::IToastNotifier> notifier; ComPtr<toast::IToastNotification> notice;
      const bool okay = SUCCEEDED(Display(text, window, message, packaged, notifier, notice));
      reply->shown = okay;
      SetEvent(reply->ready);
      if (okay) { WaitForSingleObject(close, INFINITE); notifier->Hide(notice.Get()); }
    }
    if (!packaged) RegDeleteKeyW(HKEY_CURRENT_USER, kAppKey);
    RoUninitialize();
  });
  WaitForSingleObject(reply->ready, 3000);
  return reply->shown;
}

void TrayToast::Close() {
  if (close_) SetEvent(close_);
  if (thread_.joinable()) thread_.join();
  if (close_) { CloseHandle(close_); close_ = nullptr; }
}
}  // namespace sukut::host
