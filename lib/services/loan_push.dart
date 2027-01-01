import 'dart:convert';

import 'loan_api.dart';
import 'loan_snapshot.dart';
import 'loan_transfer.dart';
import 'loans.dart';

String _key(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[\u200B-\u200D\u2060\uFEFF]'), '')
    .replaceAll(RegExp(r'[\s_]+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'^№\s*'), '');

final _uuid = RegExp(
  r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  caseSensitive: false,
);

// Index once for the entire preview so checking a full offline day doesn't
// repeatedly scan every contract and draft for each selected row.
class _Preflight {
  _Preflight(LoanBook book) : snapshot = LoanSnapshot.cached(book) {
    for (final loan in book.loans) {
      counts[loan] = (counts[loan] ?? 0) + 1;
      for (final key in loan.numberKeys) {
        numberCounts[key] = (numberCounts[key] ?? 0) + 1;
      }
      if (loan.agreement case final draft?) addId(draft.id);
    }
    for (final draft in book.drafts) {
      addId(draft.id);
      draftKeys.add(_draftKey(draft));
    }
  }

  static String? _draftKey(LoanDraft draft) =>
      loanContractKey(draft.borrower, draft.contractNumber);

  final LoanSnapshot snapshot;
  final counts = <Loan, int>{};
  final numberCounts = <String, int>{};
  final ids = <String, int>{};
  final draftKeys = <String?>{};

  void addId(String value) {
    final key = _key(value);
    ids[key] = (ids[key] ?? 0) + 1;
  }

  String? problem(Loan loan) {
    if (loan.serverId != null || counts[loan] != 1) {
      return 'Сонгосон гэрээ энэ компьютерт байхгүй эсвэл серверт бүртгэлтэй байна.';
    }
    final draft = loan.agreement;
    final parts = loan.name.split('№');
    final number = parts.length == 2 ? _key(parts.last) : '';
    if (number.isEmpty ||
        _key(parts.first).isEmpty ||
        loan.source.contains(RegExp(r'[/\\]')) ||
        (draft != null && _key(draft.contractNumber) != number)) {
      return 'Гэрээний нэр, дугаарыг эх баримттай тулгана уу.';
    }
    if (snapshot.matches(loan).length != 1 ||
        (draft != null && ids[_key(draft.id)] != 1) ||
        draftKeys.contains(loanContractKey(loan.name)) ||
        (draft != null && draftKeys.contains(_draftKey(draft)))) {
      return 'Энэ компьютерт ижил гэрээ эсвэл ноорог байна.';
    }
    if (loan.numberKeys.any((key) => numberCounts[key] != 1)) {
      return loanNumberInUse;
    }
    if (draft != null) {
      draft.validate();
      if (!loan.sameSchedule(Loan(draft.source, draft.rows))) {
        return 'Хуваарь эх гэрээтэй зөрж байна.';
      }
    }
    if (loan.companyId != null && !_uuid.hasMatch(loan.companyId!)) {
      return 'Байгууллагын дугаарыг шалгана уу.';
    }
    if (loan.checkDates ||
        loan.rows.length > 600 ||
        loan.rows.any(
          (r) =>
              r.amount <= 0 ||
              r.amount >= 100000000000000 ||
              (r.received ?? 0) < 0 ||
              (r.received ?? 0) > r.amount ||
              parseLoanDate(loanDate(r.due)) != r.due ||
              (r.paidDate != null &&
                  ((r.received ?? 0) <= 0 ||
                      r.paidDate!.isAfter(loanToday()) ||
                      parseLoanDate(loanDate(r.paidDate!)) != r.paidDate)),
        )) {
      return 'Төлөлтийн дүн, хуваарь эсвэл огноог шалгана уу.';
    }
    return null;
  }
}

/// Read-only local review. The live snapshot is still checked before each
/// write because another branch may have registered a contract since review.
Map<Loan, String> loanSyncConflicts(LoanBook book, Iterable<Loan> candidates) {
  if (candidates.isEmpty) return {};
  final local = _Preflight(book);
  final issues = <Loan, String>{};
  for (final loan in candidates) {
    try {
      final reason = local.problem(loan);
      if (reason != null) issues[loan] = reason;
    } on FormatException catch (e) {
      issues[loan] = e.message;
    }
  }
  return issues;
}

/// Sends only explicitly selected local contracts. A snapshot is used for
/// duplicate detection and readback, never to merge unrelated server loans.
Future<({LoanBook book, int synced, List<String> issues})> pushLoanContracts(
  LoanBook book,
  LoanApi server,
  List<Loan> selected, {
  required LoanAccess access,
  required Future<LoanWorkbookDraft> Function(Loan) makeWorkbook,
  required bool Function(LoanBook next) save,
  bool Function()? active,
}) async {
  if (selected.isEmpty) return (book: book, synced: 0, issues: <String>[]);
  if (server.api.token.isEmpty || !access.loans || !access.payments) {
    return (
      book: book,
      synced: 0,
      issues: ['Серверийн гэрээ, төлөлтийг тулгаж шалгах эрх дутуу байна.'],
    );
  }
  final local = _Preflight(book);
  var current = book;
  var synced = 0;
  final issues = <String>[];
  for (final loan in selected.toSet()) {
    final word = loan.agreement?.id.startsWith('docx-') == true;
    void issue(String text) => issues.add('${loan.name} · $text');
    if (!(word ? access.upload : access.contracts)) {
      issue('Энэ гэрээг илгээх эрх байхгүй байна.');
      continue;
    }
    final original = jsonEncode(LoanBook([loan]));
    bool ready() {
      if (active?.call() == false || original != jsonEncode(LoanBook([loan]))) {
        issue(
          'Гэрээ эсвэл хэрэглэгч өөрчлөгдсөн тул илгээлтийг зогсоолоо. Серверт шалгана уу.',
        );
        return false;
      }
      return true;
    }

    late final LoanSnapshot before;
    LoanUploadPreview? preview;
    try {
      final problem = local.problem(loan);
      if (problem != null) {
        issue(problem);
        continue;
      }
      if (!ready()) break;
      before = await LoanSnapshot.fetch(server);
      if (!ready()) break;
      final duplicate = before.registrationProblem(loan);
      if (duplicate != null) {
        issue(duplicate);
        continue;
      }
      if (word) {
        final workbook = await makeWorkbook(loan);
        if (!ready()) break;
        if (!workbook.matchesUpload(loan)) {
          issue('Excel файл сонгосон гэрээтэй тохирохгүй байна.');
          continue;
        }
        preview = await workbook.preview(server.api);
        if (!ready()) break;
        if (!preview.ready ||
            preview.fresh.length != 1 ||
            preview.fresh.single != loan.name ||
            preview.existing.isNotEmpty ||
            preview.warnings.isNotEmpty) {
          issue(
            [
              ...preview.errors,
              ...preview.warnings,
              'Шинэ гэрээний хуваарь баталгаажаагүй тул хадгалаагүй.',
            ].join(' '),
          );
          continue;
        }
        // A Word preview involves a separate upload. Recheck after it and
        // before committing in case another register assigned this number.
        await server.checkNewNumber(loan.agreement!.contractNumber);
      }
    } on FormatException catch (error) {
      issue(error.message);
      continue;
    } catch (_) {
      issue('Серверийн мэдээллийг шалгаж чадсангүй. Илгээлтийг зогсоолоо.');
      break;
    }

    // A single commit or contract POST can change server state. Stop on
    // uncertainty and require a fresh duplicate check on any future run.
    if (!ready()) break;
    try {
      if (preview != null) {
        if (await preview.commit() != 1) {
          issue('Сервер шинэ гэрээ нэмээгүй. Бүртгэлийг шалгана уу.');
          break;
        }
      } else {
        await server.saveContracts([loan]);
      }
      if (!ready()) break;
      final after = await LoanSnapshot.fetch(server);
      if (!ready()) break;
      final verified = after.verifiedUpload(loan);
      if (verified == null ||
          before.book.loans.any((l) => l.serverId == verified.serverId) ||
          current.loans.any((l) => l.serverId == verified.serverId)) {
        issue(
          'Шинэ гэрээ, хуваарь эсвэл төлөлт баталгаажаагүй. Дахин илгээхээс өмнө серверт шалгана уу.',
        );
        break;
      }
      final linked = loan.withRows([for (final r in verified.rows) r.copy()])
        ..serverId = verified.serverId
        ..serverSource = verified.serverSource
        ..serverNumber = verified.serverNumber
        ..serverFile = verified.serverFile;
      final next = current.copyWith(
        loans: [for (final l in current.loans) l == loan ? linked : l],
      );
      if (!save(next)) {
        issue(
          'Серверт бүртгэгдсэн ч энэ компьютерт хадгалагдсангүй. Дахин илгээхгүйгээр серверээс татна уу.',
        );
        break;
      }
      current = next;
      synced++;
      if (loan.companyId != null && verified.companyId == null) {
        issue(
          'Серверт хадгалсан. Байгууллагын холбоосыг тусад нь баталгаажуулна уу.',
        );
      }
    } catch (error) {
      issue(
        [
          if (error is FormatException) error.message,
          'Илгээлтийг зогсоолоо. Дахин илгээхээс өмнө серверийн бүртгэлийг шалгана уу.',
        ].join(' '),
      );
      break;
    }
  }
  return (book: current, synced: synced, issues: issues);
}
