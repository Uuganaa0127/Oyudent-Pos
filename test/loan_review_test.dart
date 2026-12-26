import 'dart:convert';

import 'package:oyudent_pos/services/loan_review.dart';
import 'package:oyudent_pos/services/loans.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

import 'cashier_fixture.dart';

void main() {
  final source = {
    'id': 'a' * 64,
    'currency': 'MNT',
    'contractNumber': '01',
    'borrower': 'Sample',
    'total': 123400,
    'downPayment': null,
    'agreementDate': '2026-04-07',
    'rows': [
      {'due': '2026-05-07', 'amount': 60000},
      {'due': '2026-06-07', 'amount': 63400},
    ],
  };
  test('Review only, recognizes repeated documents and keeps minor units', () {
    final response = LoanReview.parse(
      jsonEncode({
        'schema': 'oyudent-loan-review-v1',
        'records': [source, source],
      }),
    );
    expect(response.records.length, 1);
    final agreement = response.records.single;
    final d = agreement.draft('Sample');
    expect(d.rows.last.amount, 63400);
    expect(d.rows.last.received, isNull);
    final book = LoanBook([]).saveDraft(d);
    expect(book.loans, isEmpty);
    expect(agreement.alreadyImported(book), isTrue);
    expect(agreement.alreadyImported(book.confirmDraft(d.id)), isTrue);
  });
  test('Missing money or currency cannot silently become a payment', () {
    final gap = ReviewedAgreement({...source, 'total': 153400});
    expect(gap.issue, isNotNull);
    expect(gap.editable('Sample')!.downPayment, 0);
    expect(() => gap.editable('Sample')!.validate(), throwsFormatException);
    expect(
      ReviewedAgreement({...source, 'currency': 'EUR'}).editable('Sample'),
      isNull,
    );
    expect(
      ReviewedAgreement({...source, 'agreementDate': null}).editable('Sample'),
      isNull,
    );
  });

  testWidgets(
    'A VAT exempt product opens a settlement sheet, and a mixed cart taxes only the taxable line',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await withCashier(
        tester,
        () async {
          await tester.tap(find.text('Exempt product'));
          await tester.pumpAndSettle();
          expect(find.text('Тооцооны хуудас'), findsOneWidget);
          expect(find.text('НӨАТ-гүй ₮200'), findsOneWidget);
          await tester.tap(find.text('Баримт шалгах'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            find.bySemanticsLabel(RegExp('Тооцооны хуудас № ')),
            findsWidgets,
          );
          await tester.tap(find.text('Сагс руу буцах'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Composite'));
          await tester.pumpAndSettle();
          expect(find.text('₮310'), findsOneWidget);
          expect(find.text('Тооцооны хуудас'), findsNothing);
        },
        extraStock: [
          {
            'product_id': 'p3',
            'product_name': 'Exempt product',
            'variant_id': 'v3',
            'branch_id': 'b',
            'warehouse_id': 'w',
            'unit_price': 200,
            'quantity': 8,
            'is_vat': false,
          },
        ],
      );
    },
  );
}
