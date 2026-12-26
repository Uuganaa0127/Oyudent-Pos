import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/bank_match.dart';
import 'package:oyudent_pos/services/invoice_payment.dart';
import 'package:oyudent_pos/services/payment_register.dart';

import 'cashier_fixture.dart';

RecordRow invoice(String id, {bool vat = false}) => {
  'id': id,
  'invoice_number': 'E01/$id/25',
  'company_name': 'Саруул Дент ХХК',
  'company_register_number': '7654321',
  'branch_id': 'b',
  'company_id': 'org$id',
  'invoice_date': '2025-02-01',
  'status_code': 'ORDER_STATUS_DELIVERED',
  'total_gross': 1000,
  'is_vat': vat,
};

const first =
    'Валют:,MNT,IBAN: MN110000000000000001\n'
    'Гүйлгээний огноо,Салбар,Эхний үлдэгдэл,Кредит гүйлгээ,Дебит гүйлгээ,Эцсийн үлдэгдэл,Гүйлгээний утга,Харьцсан данс\n'
    '2025-02-04 12:31:30,12,0,1000,0,1000,E01-101-25,1111111111\n'
    'Нийт дүн:,,,1000,0';
const second =
    'Дансны дугаар,0000000002 [MNT],IBAN,MN11 0000 0000 0000 0002\n'
    'Гүйлгээний огноо,Эхний үлдэгдэл,Зарлага,Орлого,Эцсийн үлдэгдэл,Гүйлгээний утга,Харьцсан данс\n'
    '2025-02-05T14:01,0,,500,500,РД7654321,2222222222\n'
    '2025-02-05T14:03:20,500,50,,450,fee,\n'
    '2025-02-05T14:07:00,450,,500,950,РД7654321,2222222222';

Statement load(String csv) => readStatement((utf8.encode(csv), 'csv'));

class _Picker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(allowMultiple, isTrue);
    return FilePickerResult([
      for (final (i, s) in [first, second].indexed)
        PlatformFile(
          name: 'test$i.csv',
          size: utf8.encode(s).length,
          bytes: utf8.encode(s),
        ),
    ]);
  }
}

void main() {
  test('Only statement credits can prepay an active sale and stay paid after delivery', () async {
    final dir = Directory.systemTemp.createTempSync('bank-advance');
    addTearDown(() => dir.deleteSync(recursive: true));
    final register = PaymentRegister(dir, 'cashier', shared: false);
    await register.initialize();
    final row = {
      ...invoice('101'),
      'invoice_number': '2026-001/001/01',
      'status_code': 'ORDER_STATUS_PENDING',
    };
    final credit = load(
      'Date,Credit,Memo,Transaction ID\n2025-02-06,500,2026-001/001/01,AB1',
    ).deposits.single;
    final empty = await register.read();
    for (final status in [
      'PENDING',
      'PROCESSING',
      'SHIPPING',
      'FAILED_DELIVERY',
    ]) {
      final sale = {...row, 'status_code': 'ORDER_STATUS_$status'};
      expect(empty.due(sale), isNull);
      expect(empty.bankDue(sale), 100000);
      expect(
        BankMatcher([sale], empty).rank(credit).single.reason,
        contains('Баримтын №'),
      );
    }
    for (final invalid in [
      for (final status in ['RETURNED', 'CANCELLED', 'OTHER'])
        {...row, 'status_code': 'ORDER_STATUS_$status'},
      {...row, 'isLoan': 1},
      {...row, 'isInternalTransfer': true},
      {...row, 'is_paid': true},
    ]) {
      expect(empty.bankDue(invalid), isNull);
    }
    for (final method in ['cash', 'bank', 'card']) {
      await expectLater(
        register.record(
          row,
          revision: 0,
          day: credit.day,
          amount: credit.amount,
          method: method,
          bankNumber: method == 'bank' ? '12345678' : '',
        ),
        throwsFormatException,
      );
    }
    Future<RegisterSnapshot> record(int revision, String key) =>
        register.record(
          row,
          revision: revision,
          day: credit.day,
          amount: credit.amount,
          method: 'bank',
          bankKey: key,
        );
    final half = await record(0, credit.dayKey);
    expect(half.payment(row, shared: false)?.state, PaymentState.partial);
    expect(half.bankDue(row), 50000);
    await expectLater(record(1, credit.dayKey), throwsFormatException);
    final full = await record(1, 'another-credit');
    expect(full.payment(row, shared: false)?.state, PaymentState.paid);
    expect(full.due({...row, 'status_code': 'ORDER_STATUS_DELIVERED'}), 0);
    expect(full.bankDue({...row, 'total_gross': 1200}), isNull);
    expect(BankMatcher([row], full).options(credit), isEmpty);
  });

  for (final scenario in ['confirm', 'defer', 'partial', 'interrupted']) {
    testWidgets(
      'Unfinished bank match requires separate payment and delivery confirmation ($scenario)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.reset);
        FilePicker.platform = _Picker();
        final order = {
          ...invoice('101'),
          'status_code': 'ORDER_STATUS_PENDING',
          if (scenario == 'partial') 'total_gross': 1500,
        };
        final requests = <String>[];
        Future<void> waitFor(String part) async {
          for (int i = 0; i < 140; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 12)),
            );
            await tester.pump(const Duration(milliseconds: 40));
            if (find.textContaining(part).evaluate().isNotEmpty &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty) {
              await tester.pump(const Duration(milliseconds: 350));
              return;
            }
          }
          expect(find.textContaining(part), findsWidgets);
        }

        Future<void> tap(String label) async {
          await tester.tap(find.text(label).first);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        }

        await withCashier(
          tester,
          () async {
            await tap('Банк тулгах');
            await waitFor('Хуулга оруулах');
            await tap('Хуулга оруулах');
            await waitFor('2 файл · Орлого 3');
            await tap('Баримттай тулгах');
            await tap('E01/101/25 · Саруул Дент ХХК');
            expect(find.text('Банкны гүйлгээ тулгах'), findsOneWidget);
            expect(requests, isEmpty);
            await tap('Баталгаажуулах');
            await waitFor('Бүртгэгдсэн');
            expect(requests, isEmpty);
            if (scenario == 'partial') {
              expect(find.text('Хүргэгдсэн болгох'), findsNothing);
            } else {
              expect(find.text('Хүргэгдсэн болгох'), findsOneWidget);
              if (scenario == 'defer') {
                await tap('Дараа');
                expect(requests, isEmpty);
                await tap('Төлбөр');
                await waitFor('Хүргэлт дуусгах');
                await tap('Хүргэлт дуусгах');
                expect(requests, isEmpty);
              }
              await tap('Хүргэгдсэн болгох');
              if (scenario == 'interrupted') {
                await waitFor('Хүргэлт баталгаажаагүй');
                expect(requests, [
                  'ORDER_STATUS_PROCESSING',
                  'ORDER_STATUS_SHIPPING',
                ]);
                expect(find.text('Бүртгэгдсэн'), findsOneWidget);
              } else {
                await waitFor('хүргэлт дууслаа');
                expect(requests, [
                  'ORDER_STATUS_PROCESSING',
                  'ORDER_STATUS_SHIPPING',
                  'ORDER_STATUS_DELIVERED',
                ]);
              }
            }
            expect(tester.takeException(), isNull);
          },
          orders: [order],
          onChangeStatus: (id, status) {
            expect(id, '101');
            requests.add(status);
            if (scenario == 'interrupted' && requests.length == 2) return false;
            order['status_code'] = status;
            return true;
          },
        );
      },
    );
  }
  test(
    'Recognizes both bank layouts, skips totals and debits, checks currencies',
    () {
      final data = Statement.combine([load(first), load(second)]);
      expect(data.fileCount, 2);
      expect(data.skipped, 1);
      expect(data.deposits.map((d) => d.amount), [100000, 50000, 50000]);
      expect(data.deposits.map((d) => d.source), [1, 2, 2]);
      expect(data.deposits.first.sourceLabel, endsWith('0001'));
      expect(data.deposits.last.sourceLabel, endsWith('0002'));
      expect(data.deposits.last.reference, isEmpty);
      expect(data.deposits.map((d) => d.key).toSet(), hasLength(3));
      expect(load(second).deposits.last.key, data.deposits.last.key);
      for (final source in [first, second]) {
        expect(
          () => load(source.replaceAll('MNT', 'USD')),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'Ranks memo evidence across VAT modes and flags conflicts and weak matches',
    () {
      final vat = invoice('101', vat: true);
      final plain = {
        ...invoice('102'),
        'company_name': 'Дентал Арт ХХК',
        'company_register_number': '1234567',
        'contact_name': 'Болормаа',
      };
      final matcher = BankMatcher([plain, vat], RegisterSnapshot([]));
      List<Suggestion> check(String memo, {String ref = ''}) =>
          matcher.rank(Deposit('2025-02-05', 100000, '', memo, ref));
      expect(check('№ E0110125').first.row, vat);
      expect(check('E01/102/25').first.row, plain);
      expect(check('РД7654321-төлбөр').first.row, vat);
      expect(check('1234567, төлбөр').first.row, plain);
      expect(check('САРУУЛ-ДЕНТ').first.row, vat);
      expect(check('үйлчилгээ Болормаа').first.row, plain);
      expect(check('Саруулдент').first.reason, contains('Нэр'));
      expect(check('Saruul Dent').first.reason, contains('Нэр төстэй'));
      expect(needsReview(check('Saruul Dent')), isTrue);
      expect(needsReview(check('7654321, E01/102/25')), isTrue);
      expect(needsReview(check('176543210', ref: 'E01/102/25')), isTrue);
      expect(check('176543210').first.score, 10);
      expect(needsReview(check('E01/102/25')), isFalse);
      expect(needsReview(check('E01/102/25, E01/101/25')), isTrue);
      expect(invoiceVatLabel(vat), 'НӨАТ-тай');
      expect(invoiceVatLabel(plain), 'НӨАТ-гүй');
    },
  );

  test('Only open ordinary invoices dated on or before the transfer are selectable', () {
    final sale = invoice('101');
    final matcher = BankMatcher([
      sale,
      {...invoice('102'), 'is_loan': true},
      {...invoice('103'), 'is_paid': true},
      {...invoice('104'), 'invoice_date': '2025-02-08'},
      {...invoice('105'), 'total_gross': 500},
      {...invoice('106'), 'is_internal_transfer': true},
      {...invoice('107'), 'status_code': 'DRAFT'},
    ], RegisterSnapshot([]));
    final tx = load(first).deposits.single;
    expect(matcher.options(tx), [sale]);
    expect(matcher.rank(tx).single.row, sale);
  });

  test('Two same-day credits post separately, repeat imports and legacy records stay protected', () async {
    final dir = await Directory.systemTemp.createTemp('bank-match');
    addTearDown(() => dir.delete(recursive: true));
    final register = PaymentRegister(dir, 'test', shared: true);
    await register.initialize();
    final sale = invoice('101');
    final pair = load(second).deposits;
    Future<RegisterSnapshot> post(Deposit d, int rev) => register.record(
      sale,
      revision: rev,
      day: d.day,
      amount: d.amount,
      method: 'bank',
      bankKey: d.dayKey,
      bankEventKey: d.key,
    );
    final book = await post(pair.first, 0);
    expect(pair.first.recorded(book), isTrue);
    expect(pair.last.recorded(book), isFalse);
    await expectLater(post(pair.first, 1), throwsFormatException);
    expect((await post(pair.last, 1)).due(sale), 0);
    expect(pair.last.recorded(await register.read()), isTrue);
    final legacy = RegisterSnapshot([
      {...book.entries.single}..remove('bankEventKey'),
    ]);
    expect(pair.last.recorded(legacy), isTrue);
    expect(await register.file.readAsString(), isNot(contains('7654321')));
  });

  testWidgets('Cashier reviews both files, cancels, then confirms one match', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    FilePicker.platform = _Picker();
    Future<void> waitFor(String label) async {
      for (
        var i = 0;
        i < 100 && find.textContaining(label).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining(label), findsWidgets);
    }

    Future<void> tap(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
    }

    await withCashier(tester, () async {
      await tester.tap(find.text('Банк тулгах').first);
      await waitFor('Хуулга оруулах');
      await tester.tap(find.text('Хуулга оруулах'));
      await waitFor('2 файл · Орлого 3');
      for (final confirm in [false, true]) {
        await tap('Баримттай тулгах');
        await tap('E01/101/25 · Саруул Дент ХХК');
        expect(find.text('Банкны гүйлгээ тулгах'), findsOneWidget);
        if (!confirm) {
          await tap('Болих');
          expect(find.text('Бүртгэгдсэн'), findsNothing);
        } else {
          await tester.tap(find.text('Баталгаажуулах'));
          await waitFor('Бүртгэгдсэн');
        }
      }
      expect(find.text('Бүртгэгдсэн'), findsOneWidget);
      await tap('Бүртгээгүй');
      expect(find.text('Бүртгэгдсэн'), findsNothing);
      expect(tester.takeException(), isNull);
    }, orders: [invoice('101', vat: true), invoice('102')]);
  });
}
