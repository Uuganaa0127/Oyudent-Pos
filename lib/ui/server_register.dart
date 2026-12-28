part of '../main.dart';

// Discovery already reads the server ledger. Return that snapshot with the
// selected source for first display only. Writes and polls still call read().
typedef _OpenedRegister = ({PaymentRegister source, RegisterSnapshot? initial});

/// Chooses the register for this cashier. The admin system is used as soon as
/// it offers one and older entries are uploaded. A till that has used it never
/// falls back to a file, because two registers would both accept a payment.
Future<_OpenedRegister?> _findRegister(
  String actor,
  Directory? dir,
  OyudentApi api,
) async {
  final config = _registerConfig(actor, dir);
  final marker = _posFile('register-server', [actor], directory: dir);
  final local = Directory('${config.path}.local');
  PaymentRegister? legacy;
  if (config.existsSync()) {
    final saved = jsonDecode(await config.readAsString());
    legacy = PaymentRegister(Directory(saved['path']), actor, shared: true)
      ..identity = saved['identity'] as String;
  } else if (local.existsSync()) {
    legacy = PaymentRegister(local, actor, shared: false);
  }
  final RegisterSnapshot initial;
  try {
    initial = await ServerRegister(api, actor).read();
  } on OyudentApiException catch (e) {
    if (e.status == 404 && !marker.existsSync()) {
      return legacy == null ? null : (source: legacy, initial: null);
    }
    throw FormatException(
      e.status == 404
          ? 'Серверийн төлбөрийн бүртгэл олдсонгүй. Админд мэдэгдэнэ үү.'
          : e.message,
    );
  }
  var pending = 0;
  if (legacy != null) {
    try {
      final done = await uploadedEntries(legacy);
      final previous = await legacy.read();
      final entries = previous.entries.length;
      if (done == null && entries > 0 && !marker.existsSync()) {
        legacy.uploadable = true;
        return (source: legacy, initial: previous);
      }
      pending = math.max(0, entries - (done ?? 0));
    } catch (_) {
      // Once on the server, an unreachable old folder must not stop sales.
      if (!marker.existsSync()) rethrow;
    }
  }
  if (!marker.existsSync()) _writeLocal(marker, {'version': 1});
  return (
    source: ServerRegister(api, actor, legacy: legacy, pending: pending),
    initial: initial,
  );
}

Future<_OpenedRegister> _openRegister(
  String actor,
  Directory? dir,
  OyudentApi api,
) async {
  final found = await _findRegister(actor, dir, api);
  if (found != null) return found;
  final local = PaymentRegister(
    Directory('${_registerConfig(actor, dir).path}.local'),
    actor,
    shared: false,
  );
  await local.initialize();
  return (source: local, initial: null);
}

class _UploadBanner extends StatelessWidget {
  const _UploadBanner({required this.pending, required this.onUpload});
  final int? pending;
  final VoidCallback? onUpload;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(20, 10, 20, 0),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: BoxDecoration(
      color: warningSurface,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        const Icon(Icons.cloud_upload_outlined, color: warningInk),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            pending == null
                ? 'Төлбөрийн бүртгэл зөвхөн файлд байна. Админ системд нэг удаа шилжүүлнэ үү.'
                : 'Хуучин ПОС-оор файлд нэмсэн $pending бүртгэл админ системд ороогүй байна.',
            style: const TextStyle(color: warningInk),
          ),
        ),
        const SizedBox(width: 10),
        FilledButton(
          onPressed: onUpload,
          child: const Text('Серверт шилжүүлэх'),
        ),
      ],
    ),
  );
}

Future<void> _showUpload(
  BuildContext context,
  RegisterUpload result,
) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: const Text('Бүртгэл шилжлээ'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Шинээр ${result.added} · Өмнө орсон ${result.existing} · Ороогүй ${result.issues.length}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text('Хуучин файл хэвээр үлдсэн.'),
            if (result.issues.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Дараах бүртгэлийг шалгаж, шаардлагатай бол гараар оруулна уу:',
                style: TextStyle(color: warningInk),
              ),
              for (final e in result.issues)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    "${e['number'] == '' ? '—' : e['number']} · ${e['day']} · ${_mnt(e['amount'] as int)}\n${e['reason']}",
                  ),
                ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Ойлголоо'),
      ),
    ],
  ),
);
