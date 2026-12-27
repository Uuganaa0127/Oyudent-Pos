import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/loan_company_match.dart';

void main() {
  final directory = LoanCompanyDirectory([
    {
      'id': 1,
      'name': '“Оюу Дент” ХХК',
      'register_number': '0100203',
      'contact_phone_number': '9900 1234',
    },
    {
      'id': 'two',
      'mn_name': 'Сорилт ХХК',
      'registerNumber': 7654321,
      'phone_number': '11223344',
    },
    {
      'id': 'three',
      'name': 'СОРИЛТ',
      'company_register_number': 'АБ12345678',
      'contactPhoneNumber': '00976 88-00-33-44',
    },
    {
      'id': 'four',
      'name': 'Test Clinic LLC',
      'phone': '99001234, +976 7777-0011',
    },
  ]);

  test('normalizes legal suffixes, quotes, separators and case', () {
    expect(directory.match(borrower: 'ОЮУ-ДЕНТ').companyId, '1');
    expect(directory.match(borrower: '«Оюу Дент»').companyId, '1');
    expect(directory.match(borrower: 'test clinic, L.L.C.').companyId, 'four');
    expect(directory.match(borrower: 'Test').candidates, isEmpty);
    expect(directory.match(borrower: 'Дент').companyId, isNull);
    expect(directory.match(borrower: 'Test Clinic 2').companyId, isNull);
  });

  test('registration preserves zeroes and can resolve duplicate names', () {
    expect(
      directory.match(borrower: '', registration: 'РД: 010-0203').companyId,
      '1',
    );
    expect(
      directory.match(borrower: 'Сорилт', registration: '7654321').companyId,
      'two',
    );
    expect(
      directory
          .match(borrower: 'Сорилт', registration: 'аб 12345678')
          .companyId,
      'three',
    );
    expect(
      directory.match(borrower: 'Оюу Дент', registration: '100203').companyId,
      isNull,
    );
    expect(
      directory.match(borrower: '', registration: '12345678').companyId,
      isNull,
    );
  });

  test('resolved phone may choose between exact names, never by itself', () {
    final same = directory.match(borrower: 'сорилт');
    expect(same.companyId, isNull);
    expect(same.candidates, unorderedEquals(['two', 'three']));
    final phone = directory.match(
      borrower: 'Сорилт',
      phone: '(+976) 88 00 33 44',
    );
    expect(phone.companyId, 'three');
    expect(phone.candidates, ['three']);
    expect(phone.reason, isNotEmpty);
    final only = directory.match(borrower: '', phone: '77770011');
    expect(only.companyId, isNull);
    expect(only.candidates, ['four']);
    expect(
      directory.match(borrower: '', phone: '99001234').candidates,
      unorderedEquals(['1', 'four']),
    );
    expect(
      directory.match(borrower: 'сорилт', phone: '003344').companyId,
      isNull,
    );
  });

  test('explicit conflicts and unknown identifiers block automatic links', () {
    final clash = directory.match(borrower: 'Сорилт', registration: '0100203');
    expect(clash.companyId, isNull);
    expect(clash.candidates, unorderedEquals(['1', 'two', 'three']));
    expect(
      directory.match(borrower: 'Оюу Дент', registration: '1234567').companyId,
      isNull,
    );
    expect(
      directory.match(borrower: 'Оюу Дент', phone: '11223344').companyId,
      isNull,
    );
    expect(
      directory.match(borrower: 'Оюу Дент', phone: '99220011').companyId,
      isNull,
    );
    expect(
      directory
          .match(borrower: 'Сорилт', registration: '7654321', phone: '88003344')
          .companyId,
      isNull,
    );
  });

  test(
    'duplicate directory IDs coalesce, duplicated registrations need review',
    () {
      final companies = LoanCompanyDirectory([
        {'id': 'x', 'name': 'Alpha', 'register_number': '0123456'},
        {'id': 'x', 'name': 'Alpha', 'register_number': '0123456'},
        {'id': 'y', 'name': 'Beta', 'register_number': '0123456'},
        {'id': '', 'name': 'Alpha'},
        {'id': 'bad', 'name': 'ХХК', 'register_number': '0000000'},
        {'id': 'bad2', 'name': '1234567'},
      ]);
      expect(companies.match(borrower: 'Alpha').companyId, 'x');
      final duplicate = companies.match(
        borrower: 'Alpha',
        registration: '0123456',
      );
      expect(duplicate.companyId, isNull);
      expect(duplicate.candidates, unorderedEquals(['x', 'y']));
      expect(
        companies.match(borrower: 'ХХК', registration: '0000000').candidates,
        isEmpty,
      );
      expect(companies.match(borrower: '1234567').companyId, isNull);
    },
  );
}
