import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_pos/services/invoice_sequence.dart';

void main() {
  final year = DateTime.now().toUtc().add(const Duration(hours: 8)).year;
  late Directory local;
  setUp(() => local = Directory.systemTemp.createTempSync('oyudent-serial-'));
  tearDown(() => local.deleteSync(recursive: true));

  test('preview cancellation and retries do not advance the counter', () async {
    final first = await OutgoingInvoiceNumber.preview([], local: local);
    expect(first.number, '$year-001/001/01');
    final reviewed = await OutgoingInvoiceNumber.preview([], local: local);
    expect(reviewed.number, first.number);
    await reviewed.reserve();
    await reviewed.reserve();
    // A restarted register may see an older server snapshot.
    final next = await OutgoingInvoiceNumber.preview(
      [],
      local: Directory(local.path),
    );
    expect(next.number, '$year-001/001/02');
    await next.reserve();
    expect(
      (await OutgoingInvoiceNumber.preview([], local: local)).number,
      '$year-001/001/03',
    );
  });

  test('carries both fields and resets only on the next January', () async {
    Future<OutgoingInvoiceNumber> preview(int year, List<String> numbers) =>
        OutgoingInvoiceNumber.preview(
          [
            for (final entry in numbers.indexed)
              {entry.$1.isEven ? 'invoice_number' : 'invoiceNumber': entry.$2},
          ],
          local: local,
          businessYear: year,
        );
    final first = await preview(2026, [
      '20251227-001/901/01',
      '0000-000-001',
      '2025-999/999/99',
    ]);
    expect(first.number, '2026-001/001/01');
    await first.reserve();
    expect((await preview(2026, [])).number, '2026-001/001/02');
    final carry = await preview(2026, ['2026-001/001/99', '2026-001/001/03']);
    expect(carry.number, '2026-001/002/01');
    await carry.reserve();
    final next = await preview(2026, ['2026-001/001/04', '2026-001/999/99']);
    expect(next.number, '2026-002/001/01');
    await next.reserve();
    final january = await preview(2027, ['2026-002/001/01']);
    expect(january.number, '2027-001/001/01');
    await january.reserve();
    expect((await preview(2026, [])).number, '2026-002/001/02');
    expect((await preview(2027, [])).number, '2027-001/001/02');
  });

  test('two terminals cannot issue the same shared preview', () async {
    final shared = local.createTempSync('shared-');
    final other = local.createTempSync('second-');
    Future<OutgoingInvoiceNumber> preview(Directory terminal) =>
        OutgoingInvoiceNumber.preview([], local: terminal, shared: shared);
    final first = await preview(local);
    final second = await preview(other);
    expect(first.number, second.number);
    await first.reserve();
    await expectLater(second.reserve(), throwsFormatException);
    final updated = await preview(other);
    expect(updated.number, '$year-001/001/02');
    await updated.reserve();
    expect((await preview(local)).number, '$year-001/001/03');
  });

  test('missing shared register does not start a separate counter', () async {
    await expectLater(
      OutgoingInvoiceNumber.preview(
        [],
        local: local,
        shared: Directory('${local.path}/offline'),
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('refuses to wrap around or reset a damaged counter', () async {
    await expectLater(
      OutgoingInvoiceNumber.preview([
        {'invoice_number': '$year-999/999/99'},
      ], local: local),
      throwsFormatException,
    );
    await (await OutgoingInvoiceNumber.preview([], local: local)).reserve();
    local
        .listSync()
        .whereType<File>()
        .singleWhere((f) => f.path.endsWith('.txt'))
        .writeAsStringSync('truncated');
    await expectLater(
      OutgoingInvoiceNumber.preview([], local: local),
      throwsFormatException,
    );
  });

  test(
    'server number wins, and is claimed once before the local one',
    () async {
      final claimed = <String>[];
      var refuse = true;
      final invoice = await OutgoingInvoiceNumber.preview(
        [],
        local: local,
        businessYear: 2026,
        serverSerial: 100,
        claim: (n) async {
          if (refuse) throw const FormatException('taken');
          claimed.add(n);
        },
      );
      expect(invoice.number, '2026-001/002/01');
      await expectLater(invoice.reserve(), throwsFormatException);
      refuse = false;
      await invoice.reserve();
      await invoice.reserve();
      expect(claimed, ['2026-001/002/01']);
      // This till printed further than the server knows.
      final ahead = await OutgoingInvoiceNumber.preview(
        [],
        local: local,
        businessYear: 2026,
        serverSerial: 50,
      );
      expect(ahead.number, '2026-001/002/02');
    },
  );
}
