#ifndef RUNNER_LOAN_UNLOCK_H_
#define RUNNER_LOAN_UNLOCK_H_

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <memory>

using LoanUnlockChannel = flutter::MethodChannel<flutter::EncodableValue>;

std::unique_ptr<LoanUnlockChannel> RegisterLoanUnlock(
    HWND window, flutter::BinaryMessenger* messenger);

#endif  // RUNNER_LOAN_UNLOCK_H_
