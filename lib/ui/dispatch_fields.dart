part of '../main.dart';

// Outgoing order items have a persisted note. Keep the printed lot and date
// there so POS clients can reprint it without modifying the warehouse lot.
final _expirySuffix = RegExp(
  r'(?:^|\n)\[Падааны дуусах огноо: (\d{4}-\d{2}(?:-\d{2})?)\]$',
);

String? _normalizedExpiry(String value) {
  final match = RegExp(r'^(\d{4})-(\d{1,2})(?:-(\d{1,2}))?$')
      .firstMatch(value.trim());
  if (match == null) return null;
  final year = int.parse(match[1]!), month = int.parse(match[2]!);
  if (year < 1000 || month < 1 || month > 12) return null;
  final prefix = '${match[1]}-${month.toString().padLeft(2, '0')}';
  if (match[3] == null) return prefix;
  final day = int.parse(match[3]!);
  if (day < 1 || day > DateTime(year, month + 1, 0).day) return null;
  return '$prefix-${day.toString().padLeft(2, '0')}';
}

String _lotExpiry(Map? stock) {
  final raw = (stock?['expiration_date'] ?? '').toString().trim();
  final date = raw.split(RegExp('[T ]')).first;
  if (date.startsWith('0001-') || date.startsWith('0000-')) return '';
  return _normalizedExpiry(date) ?? raw;
}

typedef _DispatchFields = ({String? lot, String? expiry});
const _noDispatchFields = (lot: null, expiry: null);
final _lotSuffix = RegExp(r'(?:^|\n)\[Падааны лот: ([^\r\n]+)\]$');

String _stockLot(Map? row) => row == null ? '' : _productLot(row);

({String note, _DispatchFields fields}) _readDispatchNote(dynamic value) {
  var note = value?.toString() ?? '';
  final dateMatch = _expirySuffix.firstMatch(note);
  final expiry = dateMatch == null ? null : _normalizedExpiry(dateMatch[1]!);
  if (expiry != null) note = note.substring(0, dateMatch!.start);
  final lotMatch = _lotSuffix.firstMatch(note);
  if (lotMatch != null) note = note.substring(0, lotMatch.start);
  return (note: note, fields: (expiry: expiry, lot: lotMatch?[1]));
}

String _dispatchNote(String note, _DispatchFields? fields, {Map? stock}) {
  final lot = (fields?.lot ?? _stockLot(stock)).trim();
  return [
    if (note.isNotEmpty) note,
    if (lot.isNotEmpty && !lot.contains(RegExp(r'[\r\n]')))
      '[Падааны лот: $lot]',
    if (fields?.expiry != null) '[Падааны дуусах огноо: ${fields!.expiry}]',
  ].join('\n');
}

class _DispatchFieldsButton extends StatelessWidget {
  const _DispatchFieldsButton({
    super.key,
    required this.stockLot,
    required this.stockDate,
    required this.fields,
    required this.onChanged,
  });
  final String stockLot, stockDate;
  final _DispatchFields? fields;
  final ValueChanged<_DispatchFields>? onChanged;
  @override
  Widget build(BuildContext context) {
    final lot = fields?.lot ?? stockLot, date = fields?.expiry ?? stockDate;
    return TextButton.icon(
      icon: const Icon(Icons.edit_outlined, size: 16),
      label: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Лот дугаар: ${lot.isEmpty ? 'Оруулах' : lot}'),
          Text('Дуусах хугацаа: ${date.isEmpty ? 'Оруулах' : date}'),
        ],
      ),
      onPressed: onChanged == null
          ? null
          : () async {
              final result = await showDialog<_DispatchFields>(
                context: context,
                builder: (_) => _DispatchFieldsDialog(
                  stockLot: stockLot,
                  stockDate: stockDate,
                  lot: lot,
                  date: date,
                ),
              );
              if (result != null && context.mounted) onChanged?.call(result);
            },
    );
  }
}

class _DispatchFieldsDialog extends StatefulWidget {
  const _DispatchFieldsDialog({
    required this.stockLot,
    required this.stockDate,
    required this.lot,
    required this.date,
  });
  final String stockLot, stockDate, lot, date;
  @override
  State<_DispatchFieldsDialog> createState() => _DispatchFieldsDialogState();
}

class _DispatchFieldsDialogState extends State<_DispatchFieldsDialog> {
  late final lot = TextEditingController(text: widget.lot);
  late final date = TextEditingController(text: widget.date);
  String? error;
  @override
  void dispose() {
    lot.dispose();
    date.dispose();
    super.dispose();
  }

  void submit() {
    final typed = date.text.trim();
    final customDate = typed.isNotEmpty && typed != widget.stockDate;
    final normalized = customDate ? _normalizedExpiry(typed) : null;
    if (customDate && normalized == null) {
      setState(
        () => error = 'Зөв огноо оруулна уу (ЖЖЖЖ-СС эсвэл ЖЖЖЖ-СС-ӨӨ).',
      );
      return;
    }
    final label = lot.text.trim();
    final _DispatchFields result = (
      lot: label.isEmpty || label == widget.stockLot ? null : label,
      expiry: normalized == widget.stockDate ? null : normalized,
    );
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Падааны лот ба дуусах хугацаа'),
    content: SizedBox(
      width: 350,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Агуулахын лот: ${widget.stockLot.isEmpty ? '—' : widget.stockLot}   ·   Огноо: ${widget.stockDate.isEmpty ? '—' : widget.stockDate}',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: lot,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Савлагаан дээрх лот дугаар',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: date,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                labelText: 'Савлагаан дээрх огноо',
                hintText: '2028-04 эсвэл 2028-04-30',
                errorText: error,
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Болих'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _noDispatchFields),
        child: const Text('Агуулахын мэдээллийг ашиглах'),
      ),
      FilledButton(onPressed: submit, child: const Text('Хэрэглэх')),
    ],
  );
}
