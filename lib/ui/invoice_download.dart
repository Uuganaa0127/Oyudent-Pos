part of '../main.dart';

class _InvoiceDownload extends StatefulWidget {
  const _InvoiceDownload(this.invoice, this.loadDetail);
  final Future<LoanRow> Function() loadDetail;
  final Map<String, dynamic> invoice;
  @override
  State<_InvoiceDownload> createState() => _InvoiceDownloadState();
}

class _InvoiceDownloadState extends State<_InvoiceDownload> {
  bool busy = false;
  Future<void> download() async {
    final invoice = widget.invoice;
    final id = invoice['id'].toString();
    setState(() => busy = true);
    try {
      final detail = await widget.loadDetail();
      if (!mounted) return;
      final lines = _asMapList(detail['items']).map((row) {
        final fields = _readDispatchNote(row['note']).fields;
        return {
          ...row,
          'lot': fields.lot ?? _stockLot(row),
          'expiry': fields.expiry ?? _lotExpiry(row),
          'variant': _receiptVariant(row),
        };
      }).toList();
      final template = await rootBundle.load('assets/invoice_template.xlsx');
      final bytes = await compute(invoiceReport, (
        template: Uint8List.sublistView(template),
        invoice: {...invoice, ...detail},
        lines: lines,
      ));
      if (!mounted) return;
      final number = invoiceFileNumber(
        invoice['invoice_number'] ?? invoice['invoiceNumber'] ?? id,
      );
      final path = await FilePicker.platform.saveFile(
        fileName: 'Zarlaga-$number.xlsx',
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
    return TextButton.icon(
      onPressed: enabled ? download : null,
      icon: icon,
      label: const Text('Excel татах'),
    );
  }
}
