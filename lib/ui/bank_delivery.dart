part of '../main.dart';

bool _paidByStatement(RegisterSnapshot book, RecordRow row) =>
    !_delivered(row) &&
    book.bankDue(row) == 0 &&
    book.records(row).any((entry) => entry['bankKey'] != null);

Future<bool> _confirmBankDelivery(
  BuildContext context,
  RecordRow row, {
  bool demo = false,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Хүргэлтийг баталгаажуулах уу?'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _invoiceLabel(row),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${_mnt(invoiceTotal(row))} · Бүрэн төлсөн',
                    style: const TextStyle(
                      color: green,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '${_ZarlagaInvoicePageState.labels[row["status_code"]]} → Хүргэгдсэн',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    demo
                        ? 'Туршилт. Бодит захиалга болон агуулахын үлдэгдэл өөрчлөгдөхгүй.'
                        : 'Зөвхөн барааг хүлээлгэн өгсөн бол баталгаажуулна уу. Захиалгын төлөв серверт өөрчлөгдөнө. Агуулахын үлдэгдэлд нөлөөлж болзошгүй. Шинэ зарлагын баримт үүсгэхгүй.',
                    style: const TextStyle(color: warningInk),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '“Дараа” гэвэл төлбөр бүртгэлтэй үлдэж, хүргэлтийн төлөв өөрчлөгдөхгүй.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Дараа'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.local_shipping_outlined, size: 18),
              label: const Text('Хүргэгдсэн болгох'),
            ),
          ],
        ),
      ) ??
      false;
}

// Reuse the sales page's allowed forward transitions. Never call /ship here.
// Each transition is checked against the server before proceeding, including
// after the last POST. An interrupted run can be resumed from Төлбөр.
Future<void> _finishBankDelivery({
  required RecordRow row,
  required OyudentApi api,
  required List<RecordRow> branches,
  required PaymentRegister register,
  required bool Function() active,
  Directory? directory,
}) async {
  final id = row['id'].toString();
  final marker = _posFile('shipment-check', [id], directory: directory);
  var expected = row;
  while (active()) {
    final current = await _verifiedInvoice(
      api,
      expected,
      branches,
      statement: true,
    );
    if (_delivered(current)) return;
    final book = await register.read();
    if (!_paidByStatement(book, current) || marker.existsSync()) {
      throw const FormatException(
        'Төлбөр эсвэл зарлагын баримтыг дахин шалгана уу.',
      );
    }
    final next = switch (current['status_code']) {
      'ORDER_STATUS_PENDING' => 'ORDER_STATUS_PROCESSING',
      'ORDER_STATUS_PROCESSING' ||
      'ORDER_STATUS_FAILED_DELIVERY' => 'ORDER_STATUS_SHIPPING',
      'ORDER_STATUS_SHIPPING' => 'ORDER_STATUS_DELIVERED',
      _ => null,
    };
    if (next == null ||
        _ZarlagaInvoicePageState.transitions[current['status_code']]?.contains(
              next,
            ) !=
            true) {
      throw const FormatException('Хүргэлтийн төлөв өөрчлөгдсөн байна.');
    }
    if (!active()) return;
    await api.post('/order/change-status', {'id': id, 'statusCode': next});
    expected = {...row, 'status_code': next};
  }
}
