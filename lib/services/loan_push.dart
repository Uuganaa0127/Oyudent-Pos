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

String? _problem(LoanBook book, LoanSnapshot local, Loan loan) {
  if (loan.serverId != null || book.loans.where((l) => l == loan).length != 1) {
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
  if (local.matches(loan).length != 1 ||
      (draft != null &&
          book.loans.any(
            (other) =>
                other != loan &&
                other.agreement != null &&
                _key(other.agreement!.id) == _key(draft.id),
          )) ||
      book.drafts.any(
        (d) =>
            _key(d.contractNumber) == number ||
            (draft != null && _key(d.id) == _key(draft.id)),
      )) {
    return 'Энэ компьютерт ижил гэрээ эсвэл ноорог байна.';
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
  final local = LoanSnapshot.cached(book);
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
      final problem = _problem(book, local, loan);
      if (problem != null) {
        issue(problem);
        continue;
      }
      if (!ready()) break;
      before = await LoanSnapshot.fetch(server);
      if (!ready()) break;
      final duplicate = before.duplicateReason(loan);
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
