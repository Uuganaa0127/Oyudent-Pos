#include "receipt_print.h"
#include <algorithm>
#include <climits>
#include <commdlg.h>
#include <objidl.h>
#include <string>
#ifdef NOMINMAX
using std::max;
using std::min;
#endif
#include <gdiplus.h>
#include <shlwapi.h>

using flutter::EncodableValue;
namespace {
struct PrintDialog {
  PRINTDLGW dialog{};
  ~PrintDialog() {
    if (dialog.hDC)
      DeleteDC(dialog.hDC);
    if (dialog.hDevMode)
      GlobalFree(dialog.hDevMode);
    if (dialog.hDevNames)
      GlobalFree(dialog.hDevNames);
  }
};
bool DrawPage(HDC dc, const std::vector<uint8_t> &bytes) {
  if (bytes.empty() || bytes.size() > UINT_MAX)
    return false;
  IStream *stream =
      SHCreateMemStream(bytes.data(), static_cast<UINT>(bytes.size()));
  if (!stream)
    return false;
  bool ok = false;
  {
    Gdiplus::Bitmap bitmap(stream);
    if (bitmap.GetLastStatus() == Gdiplus::Ok && bitmap.GetWidth() &&
        bitmap.GetHeight()) {
      Gdiplus::Graphics g(dc);
      g.SetPageUnit(Gdiplus::UnitPixel);
      const int w = GetDeviceCaps(dc, HORZRES), h = GetDeviceCaps(dc, VERTRES);
      const double scale =
          (std::min)(static_cast<double>(w) / bitmap.GetWidth(),
                     static_cast<double>(h) / bitmap.GetHeight());
      const int dw = static_cast<int>(scale * bitmap.GetWidth());
      const int dh = static_cast<int>(scale * bitmap.GetHeight());
      ok = g.DrawImage(&bitmap, (w - dw) / 2, (h - dh) / 2, dw, dh) ==
           Gdiplus::Ok;
    }
  }
  stream->Release();
  return ok;
}
} // namespace
void PrintReceipt(HWND owner, const flutter::EncodableMap &args,
                  flutter::MethodResult<EncodableValue> *result) {
  const auto found = args.find(EncodableValue("pages"));
  const auto pages = found == args.end()
                         ? nullptr
                         : std::get_if<flutter::EncodableList>(&found->second);
  if (!pages || pages->empty()) {
    result->Error("pages", "No receipt pages");
    return;
  }
  PrintDialog state;
  auto &dialog = state.dialog;
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.Flags = PD_RETURNDEFAULT;
  if (PrintDlgW(&dialog) && dialog.hDevMode) {
    auto mode = static_cast<DEVMODEW *>(GlobalLock(dialog.hDevMode));
    if (mode) {
      const auto orientation = args.find(EncodableValue("landscape"));
      const auto cut = args.find(EncodableValue("cutSheet"));
      mode->dmFields &= ~(DM_PAPERLENGTH | DM_PAPERWIDTH);
      mode->dmFields |= DM_ORIENTATION | DM_PAPERSIZE;
      mode->dmPaperSize = (cut != args.end() && cut->second == EncodableValue(true)) ? DMPAPER_A5 : DMPAPER_A4;
      mode->dmOrientation = (orientation != args.end() &&
                             orientation->second == EncodableValue(true))
                                ? DMORIENT_LANDSCAPE
                                : DMORIENT_PORTRAIT;
      GlobalUnlock(dialog.hDevMode);
    }
  }
  dialog.Flags = PD_RETURNDC | PD_NOPAGENUMS | PD_NOSELECTION |
                 PD_USEDEVMODECOPIESANDCOLLATE | PD_HIDEPRINTTOFILE;
  dialog.nCopies = 1;
  if (!PrintDlgW(&dialog)) {
    if (CommDlgExtendedError() == 0)
      result->Success(EncodableValue(false));
    else
      result->Error("printer", "Windows could not open the print dialog.");
    return;
  }
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token = 0;
  if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) {
    result->Error("printer", "Graphics initialization failed.");
    return;
  }
  DOCINFOW doc{};
  doc.cbSize = sizeof(doc);
  // Print-to-PDF drivers can use this as the file or document name.
  wchar_t jobTitle[256]{};
  const auto title = args.find(EncodableValue("title"));
  const auto text = title == args.end()
                        ? nullptr
                        : std::get_if<std::string>(&title->second);
  doc.lpszDocName = L"Receipt";
  if (text && !text->empty() &&
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->c_str(), -1,
                          jobTitle, _countof(jobTitle)) > 0) {
    doc.lpszDocName = jobTitle;
  }
  SetLastError(ERROR_SUCCESS);
  const int job = StartDocW(dialog.hDC, &doc);
  bool ok = job > 0;
  for (const auto &page : *pages) {
    if (!ok)
      break;
    const auto bytes = std::get_if<std::vector<uint8_t>>(&page);
    ok = bytes && StartPage(dialog.hDC) > 0 && DrawPage(dialog.hDC, *bytes) &&
         EndPage(dialog.hDC) > 0;
  }
  if (ok)
    ok = EndDoc(dialog.hDC) > 0;
  const DWORD error = GetLastError();
  if (!ok && job > 0)
    AbortDoc(dialog.hDC);
  Gdiplus::GdiplusShutdown(token);
  if (ok)
    result->Success(EncodableValue(true));
  else if (error == ERROR_CANCELLED || job == SP_USERABORT)
    result->Success(EncodableValue(false));
  else
    result->Error("print_failed",
                  "Windows did not accept the complete print job.");
}
