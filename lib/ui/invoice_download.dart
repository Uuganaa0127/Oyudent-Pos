part of '../main.dart';

class _InvoiceDownload extends StatefulWidget {
  const _InvoiceDownload(this.api, this.invoice, {this.incoming = false});
  final OyudentApi api;
  final Map<String, dynamic> invoice;
  final bool incoming;
  @override
  State<_InvoiceDownload> createState() => _InvoiceDownloadState();
}

class _InvoiceDownloadState extends State<_InvoiceDownload> {
  bool busy = false;
  Future<void> download() async {
    final invoice = widget.invoice;
    final id = invoice['id'].toString();
    final incoming = widget.incoming;
    setState(() => busy = true);
    try {
      final detail = incoming ? null : await widget.api.orderDetails(id);
      final raw = detail == null
          ? await widget.api.get(
              '/in-invoice/stock-detail/list?no_paginate=1&in_invoice_id=${Uri.encodeQueryComponent(id)}',
            )
          : detail['items'];
      final lines = _asMapList(raw).map((row) {
        final fields = incoming
            ? _noDispatchFields
            : _readDispatchNote(row['note']).fields;
        return {
          ...row,
          'lot': fields.lot ?? _stockLot(row),
          'expiry': fields.expiry ?? _lotExpiry(row),
          'variant': _receiptVariant(row),
        };
      }).toList();
      final template = await rootBundle.load(
        kIsWeb
            ? 'packages/oyudent_pos/assets/invoice_template.xlsx'
            : 'assets/invoice_template.xlsx',
      );
      final bytes = await compute(invoiceReport, (
        template: Uint8List.sublistView(template),
        invoice: {...invoice, ...?detail},
        incoming: incoming,
        lines: lines,
      ));
      if (!mounted) return;
      final number = (invoice['invoice_number'] ?? id).toString().replaceAll(
        RegExp(r'[\\/:*?"<>|\x00-\x1f]'),
        '-',
      );
      final path = await FilePicker.platform.saveFile(
        fileName: "${incoming ? 'Orlogo' : 'Zarlaga'}-$number.xlsx",
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        bytes: bytes,
      );
      if (mounted && path != null)
        _notice(context, 'Баримтыг Excel файлд хадгаллаа.');
    } catch (e) {
      if (mounted)
        _notice(context, 'Excel файл үүсгэж чадсангүй. $e', failed: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !busy && widget.invoice['id'] != null;
    final icon = busy
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.file_download_outlined);
    return widget.incoming
        ? IconButton(
            tooltip: 'Орлогын Excel татах',
            onPressed: enabled ? download : null,
            icon: icon,
          )
        : TextButton.icon(
            onPressed: enabled ? download : null,
            icon: icon,
            label: const Text('Excel татах'),
          );
  }
}
