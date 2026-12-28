#include "loan_unlock.h"

#include <UserConsentVerifierInterop.h>
#include <dpapi.h>
#include <roapi.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Security.Credentials.UI.h>

#include <chrono>
#include <cstdlib>
#include <string>
#include <vector>

namespace {
using namespace winrt::Windows::Security::Credentials::UI;
using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
using Bytes = std::vector<uint8_t>;
using Verification =
    winrt::Windows::Foundation::IAsyncOperation<UserConsentVerificationResult>;

struct Session {
  HRESULT runtime = RoInitialize(RO_INIT_SINGLETHREADED);
  bool busy = false;
  ~Session() {
    if (SUCCEEDED(runtime)) RoUninitialize();
  }
};

int64_t Now() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

// Only this app's grant schema is accepted. The timestamp and account scope
// are protected together under current-user DPAPI, never LOCAL_MACHINE.
Bytes Protect(const std::string& scope) {
  std::string data = std::to_string(Now()) + "\n" + scope;
  DATA_BLOB in{static_cast<DWORD>(data.size()),
               reinterpret_cast<BYTE*>(data.data())};
  DATA_BLOB out{};
  if (!CryptProtectData(&in, L"Oyudent POS offline loans v1", nullptr, nullptr,
                        nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)) {
    throw winrt::hresult_access_denied();
  }
  Bytes blob(out.pbData, out.pbData + out.cbData);
  LocalFree(out.pbData);
  return blob;
}

struct Grant {
  int64_t issued;
  std::string scope;
};

Grant Unprotect(const Bytes& blob) {
  if (blob.empty() || blob.size() > 8192)
    throw winrt::hresult_invalid_argument();
  DATA_BLOB in{static_cast<DWORD>(blob.size()), const_cast<BYTE*>(blob.data())};
  DATA_BLOB out{};
  LPWSTR description = nullptr;
  if (!CryptUnprotectData(&in, &description, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &out)) {
    throw winrt::hresult_access_denied();
  }
  const bool ours =
      description && wcscmp(description, L"Oyudent POS offline loans v1") == 0;
  LocalFree(description);
  const std::string text(reinterpret_cast<char*>(out.pbData), out.cbData);
  SecureZeroMemory(out.pbData, out.cbData);
  LocalFree(out.pbData);
  const size_t split = text.find('\n');
  if (!ours || split == std::string::npos || split > 16) {
    throw winrt::hresult_access_denied();
  }
  const auto issued = std::strtoll(text.c_str(), nullptr, 10);
  const auto now = Now();
  if (issued <= 0 || issued > now || now - issued >= 86400000 ||
      std::to_string(issued) != text.substr(0, split)) {
    throw winrt::hresult_access_denied();
  }
  return {issued, text.substr(split + 1)};
}

// C++/WinRT restores the window's STA after each await. Never wait
// synchronously on the Flutter platform thread or accept a fallback result.
winrt::fire_and_forget Verify(HWND window, std::weak_ptr<Session> session,
                              Value argument, std::unique_ptr<Result> reply) {
  try {
    const auto available =
        co_await UserConsentVerifier::CheckAvailabilityAsync();
    if (session.expired()) co_return;
    if (available != UserConsentVerifierAvailability::Available) {
      throw winrt::hresult_access_denied();
    }
    const auto interop =
        winrt::get_activation_factory<UserConsentVerifier,
                                      IUserConsentVerifierInterop>();
    const auto* scope = std::get_if<std::string>(&argument);
    const winrt::hstring prompt =
        scope
            ? L"Oyudent POS: Enable the selected offline access for 24 hours"
            : L"Oyudent POS: Open saved offline data";
    Verification operation{nullptr};
    winrt::check_hresult(interop->RequestVerificationForWindowAsync(
        window, static_cast<HSTRING>(winrt::get_abi(prompt)),
        winrt::guid_of<Verification>(), winrt::put_abi(operation)));
    const auto status = co_await operation;
    const auto active = session.lock();
    if (!active) co_return;
    active->busy = false;
    if (status != UserConsentVerificationResult::Verified) {
      throw winrt::hresult_access_denied();
    }
    if (scope) {
      reply->Success(Value(Protect(*scope)));
    } else {
      const auto grant = Unprotect(std::get<Bytes>(argument));
      reply->Success(Value(
          flutter::EncodableList{Value(grant.issued), Value(grant.scope)}));
    }
  } catch (...) {
    if (const auto active = session.lock()) {
      active->busy = false;
      reply->Error("denied");
    }
  }
}
}  // namespace

std::unique_ptr<LoanUnlockChannel> RegisterLoanUnlock(
    HWND window, flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<LoanUnlockChannel>(
      messenger, "oyudent/loan_unlock",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([window, session = std::make_shared<Session>()](
                                    const auto& call, auto reply) {
    const auto* args = call.arguments();
    if (!args || FAILED(session->runtime)) {
      reply->Error("unavailable");
      return;
    }
    const auto& name = call.method_name();
    if (name == "matches" || name == "enrolled") {
      // These probes return only a boolean. Identity is released only
      // after Windows Hello verifies the person opening the account.
      try {
        if (name == "enrolled") {
          const auto* blob = std::get_if<Bytes>(args);
          if (!blob) throw winrt::hresult_invalid_argument();
          Unprotect(*blob);
          reply->Success(Value(true));
        } else {
          const auto* fields = std::get_if<flutter::EncodableList>(args);
          if (!fields || fields->size() != 2)
            throw winrt::hresult_invalid_argument();
          const auto* blob = std::get_if<Bytes>(&(*fields)[0]);
          const auto* scope = std::get_if<std::string>(&(*fields)[1]);
          reply->Success(
              Value(blob && scope && Unprotect(*blob).scope == *scope));
        }
      } catch (...) {
        reply->Success(Value(false));
      }
      return;
    }
    const auto* scope = std::get_if<std::string>(args);
    const auto* bytes = std::get_if<Bytes>(args);
    if (session->busy || !((name == "enroll" && scope && !scope->empty() &&
                            scope->size() <= 1024) ||
                           (name == "open" && bytes && !bytes->empty() &&
                            bytes->size() <= 8192))) {
      reply->Error("unavailable");
      return;
    }
    session->busy = true;
    Verify(window, session, *args, std::move(reply));
  });
  return channel;
}
