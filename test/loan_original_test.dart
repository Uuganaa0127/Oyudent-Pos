import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_import.dart';
import 'package:oyudent_pos/services/loan_original.dart';
import 'package:oyudent_pos/services/loan_snapshot.dart';
import 'package:oyudent_pos/services/loan_transfer.dart';
import 'package:oyudent_pos/services/loans.dart';

LoanImportItem _input({
  String title = 'Тест №17.docx',
  String currency = 'MNT',
  String extra = 'First signed copy',
}) {
  String p(String s) => '<w:p><w:r><w:t>$s</w:t></w:r></w:p>';
  String tr(List<String> cells) =>
      '<w:tr>' + cells.map((s) => '<w:tc>${p(s)}</w:tc>').join() + '</w:tr>';
  final file = Archive()
    ..addFile(
      ArchiveFile.string(
        'word/document.xml',
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
            '${p('2025-01-01 № 17')}${p('Зээлдэгч: Тест')}${p('Нийт үнэ: 860 $currency')}'
            '<w:tbl>${tr(['Төлөх огноо', 'Төлөх дүн'])}${tr(['2025-02-01', '360'])}${tr(['2025-03-01', '500'])}</w:tbl></w:body></w:document>',
      ),
    )
    ..addFile(ArchiveFile.string('word/footer1.xml', extra))
    ..addFile(
      ArchiveFile.bytes(
        'word/media/signature.png',
        Uint8List.fromList([0, 255, 168]),
      ),
    );
  final bytes = Uint8List.fromList(ZipEncoder().encode(file));
  return parseLoanFile((file: (name: title, bytes: bytes), seller: 'Seller'))
      .single;
}

LoanBook _restart(LoanBook book) => LoanBook.restore(jsonEncode(book));

Loan _server(Loan loan) =>
    Loan(loan.name, [for (final row in loan.rows) row.copy()])
      ..serverSource = loan.source
      ..serverNumber = '17'
      ..serverId = 'server-17';

void main() {
  late Directory dir;
  late LoanOriginalStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pos-original-');
    store = LoanOriginalStore(File('${dir.path}/loan-settings/accountA.json'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('Exact bytes including images/footer survive draft, restart, sync, receipts, print preview and repeat import', () {
    final item = _input();
    final draft = item.draft!;
    final bytes = item.wordBytes!;
    final local = store.attach(LoanBook([]).saveDraft(draft), item);
    final draftRef = _restart(local).originals[draft.id]!;
    expect(draftRef.filename, 'Тест №17.docx');
    expect(store.read(draftRef), orderedEquals(bytes));
    expect(jsonEncode(local), isNot(contains(base64Encode(bytes))));
    expect(jsonEncode(local), isNot(contains(dir.path)));
    final accepted = local.confirmDraft(draft.id);
    final server = _server(accepted.loans.single);
    final snapshot = LoanSnapshot.cached(
      LoanBook([server], lastSyncedAt: DateTime.now()),
    );
    final linked = _restart(snapshot.merge(accepted));
    final synced = linked.loans.single;
    expect(synced.serverId, 'server-17');
    synced.rows.first.recordPayment(
      160,
      DateTime.utc(2025, 1, 5),
      DateTime.utc(2026),
    );
    final ref = linked.originalFor(synced)!;
    expect(ref, draftRef);
    final copy = store.printCopy(ref);
    expect(copy.readAsBytesSync(), orderedEquals(bytes));
    copy.writeAsBytesSync([6, 7]);
    expect(store.read(ref), orderedEquals(bytes));
    expect(store.attach(linked, item), same(linked));
    expect(
      store.directory.listSync().where((f) => f.path.endsWith('.bin')),
      hasLength(1),
    );
    final grant = LoanOriginalStore(
      File('${dir.path}/loan-settings/accountA.json'),
    );
    expect(grant.read(ref), orderedEquals(bytes));
    final other = LoanOriginalStore(
      File('${dir.path}/loan-settings/accountB.json'),
    );
    expect(() => other.read(ref), throwsFormatException);
  });

  test('Existing server records require unique numbered title and all due dates and amounts', () {
    final item = _input();
    final loan = _server(item.loan!);
    final book = LoanBook([loan]);
    final recovered = store.attach(book, item);
    expect(
      store.read(recovered.originalFor(loan)!),
      orderedEquals(item.wordBytes!),
    );
    final queued = store.attach(LoanBook([]), item, forTracker: true);
    expect(queued.loans, isEmpty);
    final after = LoanSnapshot.cached(
      LoanBook([loan], lastSyncedAt: DateTime.now()),
    ).merge(_restart(queued));
    expect(after.originalFor(after.loans.single), recovered.originalFor(loan));
    final duplicate = _server(item.loan!)..serverId = 'other';
    expect(
      recovered.copyWith(loans: [loan, duplicate]).originalFor(loan),
      isNull,
    );
    expect(recovered.originalFor(loan..serverNumber = '18'), isNull);
    expect(
      recovered.originalFor(
        loan
          ..serverNumber = '17'
          ..serverSource = 'Else №17',
      ),
      isNull,
    );
    loan.serverSource = item.loan!.source;
    loan.rows[0] = Installment(loan.rows.first.due, 1);
    expect(recovered.originalFor(loan), isNull);
    expect(store.attach(book, item), same(book));
  });

  test(
    'Foreign originals require matching literal held rows and survive restart',
    () {
      final item = _input(currency: 'EUR');
      final held = LoanWorkbookDraft.buildWithHeld((
        template: File('assets/loan_template.xlsx').readAsBytesSync(),
        loans: <Loan>[],
        held: [item.review!],
      )).book;
      final book = _restart(
        store.attach(keepHeldWorkbook(LoanBook([]), held), item, held: held),
      );
      final name = held.excluded.first.first;
      expect(book.loans, isEmpty);
      expect(
        store.read(book.originalForHeld(name)!),
        orderedEquals(item.wordBytes!),
      );
      expect(store.attach(book, item, held: held), same(book));
      book.excluded.first[4] = 242;
      expect(book.originalForHeld(name), isNull);
      expect(store.attach(book, item, held: held), same(book));
    },
  );

  test('Detect corruption, recover an exact reimport and reject conflicting or untrusted replacements', () {
    final item = _input();
    final loan = _server(item.loan!);
    final local = store.attach(LoanBook([loan]), item);
    final ref = local.originalFor(loan)!;
    final file = store.directory.listSync().whereType<File>().single;
    file.writeAsBytesSync([8, 9, 42]);
    expect(() => store.read(ref), throwsFormatException);
    expect(() => store.printCopy(ref), throwsFormatException);
    expect(store.attach(local, item), same(local));
    expect(store.read(ref), orderedEquals(item.wordBytes!));
    expect(
      () => store.attach(local, _input(extra: 'Different terms')),
      throwsFormatException,
    );
    expect(
      () => store.read((filename: 'x.docx', digest: '../../data')),
      throwsFormatException,
    );
    expect(LoanOriginalStore.filename(r'..\..\abc.docx'), 'abc.docx');
    expect(LoanOriginalStore.filename('abc.docx.exe'), 'Agreement.docx');
    final spoof = LoanImportItem.reviewed(item.review!, 'seller');
    expect(store.attach(LoanBook([loan]), spoof).originals, isEmpty);
  });
}
