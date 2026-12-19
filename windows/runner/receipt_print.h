#ifndef OYUDENT_RECEIPT_PRINT_H_
#define OYUDENT_RECEIPT_PRINT_H_
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
void PrintReceipt(HWND owner, const flutter::EncodableMap &args,
                  flutter::MethodResult<flutter::EncodableValue> *result);
#endif
