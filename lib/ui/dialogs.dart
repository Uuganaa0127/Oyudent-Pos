part of '../main.dart';

class _ProductBulkImportDialog extends StatefulWidget {
  final String apiToken;
  final Future<void> Function() reload;
  const _ProductBulkImportDialog({
    required this.apiToken,
    required this.reload,
  });

  @override
  State<_ProductBulkImportDialog> createState() =>
      _ProductBulkImportDialogState();
}

class _ProductBulkImportDialogState extends State<_ProductBulkImportDialog> {
  PlatformFile? workbook;
  PlatformFile? images;

  bool importing = false;
  bool upsert = false;
  bool dryRun = false;
  String? result;
  bool? succeeded;

  Future<void> _template(bool zip) async {
    setState(() => importing = true);
    try {
      final bytes = await OyudentApi(widget.apiToken)
          .productTemplate(images: zip);
      if (!mounted) return;
      await FilePicker.platform.saveFile(
        fileName: zip ? 'product.zip' : 'product_bulk_template.xlsx',
        bytes: bytes,
      );
    } catch (e) {
      if (mounted) _notice(context, '$e', failed: true);
    } finally {
      if (mounted) setState(() => importing = false);
    }
  }

  Future<PlatformFile?> _pickFile(List<String> extensions) async {
    final selection = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
      withData: true,
    );
    return selection?.files.single;
  }

  Future<void> _import() async {
    final excel = workbook;
    if (excel == null || excel.bytes == null) return;
    final token = widget.apiToken;
    if (token.isEmpty) {
      setState(() {
        result = 'Эхлээд нэвтэрнэ үү.';
        succeeded = false;
      });
      return;
    }
    setState(() {
      importing = true;
      result = null;
      succeeded = null;
    });
    try {
      final response = await OyudentApi(token).upload(
        '/product/excel',
        fields: {'upsert': '$upsert', 'dry_run': '$dryRun'},
        files: {'file': excel, if (images != null) 'images_zip': images!},
      );
      if (response['status'] != 'success')
        throw const FormatException('Импорт баталгаажаагүй байна.');
      if (!dryRun && mounted) await widget.reload();
      if (!mounted) return;
      setState(() {
        succeeded = true;
        result =
            '${dryRun ? "Шалгалт" : "Импорт"} дууслаа. ${response["data"] ?? ""}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        succeeded = false;
        result = 'Оюудентийн системтэй холбогдож чадсангүй: $error';
      });
    } finally {
      if (mounted) setState(() => importing = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Бараа импортлох'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Оюудентийн загвар файлаас бараа оруулна.'),
            const SizedBox(height: 6),
            const Text(
              'Excel файл Products болон Variants хуудастай байна. Бараа, хувилбарын зургийг ZIP файлаар хавсаргаж болно.',
              style: TextStyle(color: muted, fontSize: 11, height: 1.4),
            ),
            const SizedBox(height: 20),
            Wrap(
              children: [
                TextButton(
                  onPressed: importing ? null : () => _template(false),
                  child: const Text('Excel загвар татах'),
                ),
                TextButton(
                  onPressed: importing ? null : () => _template(true),
                  child: const Text('ZIP жишээ татах'),
                ),
              ],
            ),
            _SaveConverterButton(enabled: !importing),
            const SizedBox(height: 12),
            const _FieldLabel('1. Excel файл (.xlsx)'),
            const SizedBox(height: 7),
            _FilePickerRow(
              buttonText: 'Excel файл сонгох',
              filename: workbook?.name ?? 'Excel файл сонгоогүй',
              onPressed: importing
                  ? null
                  : () async {
                      final file = await _pickFile(['xlsx']);
                      if (file != null) setState(() => workbook = file);
                    },
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Бүртгэлтэй барааг шинэчлэх',
                style: TextStyle(fontSize: 12),
              ),
              subtitle: const Text(
                'upsert',
                style: TextStyle(color: muted, fontSize: 10),
              ),
              value: upsert,
              onChanged: importing
                  ? null
                  : (value) => setState(() => upsert = value),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Урьдчилан шалгах',
                style: TextStyle(fontSize: 12),
              ),
              subtitle: const Text(
                'Барааны бүртгэлд өөрчлөлт оруулахгүй',
                style: TextStyle(color: muted, fontSize: 10),
              ),
              value: dryRun,
              onChanged: importing
                  ? null
                  : (value) => setState(() => dryRun = value),
            ),
            const SizedBox(height: 16),
            const _FieldLabel('2. Барааны зураг (.zip, заавал биш)'),
            const SizedBox(height: 7),
            _FilePickerRow(
              buttonText: 'ZIP файл сонгох',
              filename: images?.name ?? 'Зургийн файл сонгоогүй',
              onPressed: importing
                  ? null
                  : () async {
                      final file = await _pickFile(['zip']);
                      if (file != null) setState(() => images = file);
                    },
            ),
            const SizedBox(height: 16),
            if (result != null) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: succeeded == true ? activeSurface : errorSurface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  result!,
                  style: TextStyle(
                    color: succeeded == true ? green : errorInk,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: importing ? null : () => Navigator.pop(context),
        child: const Text('Хаах'),
      ),
      FilledButton.icon(
        onPressed: importing || workbook == null ? null : _import,
        icon: importing
            ? const SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.cloud_upload_outlined, size: 17),
        label: Text(importing ? 'Импортолж байна…' : 'Импортлох'),
        style: FilledButton.styleFrom(backgroundColor: green),
      ),
    ],
  );
}

class _FilePickerRow extends StatelessWidget {
  final String buttonText;
  final String filename;
  final VoidCallback? onPressed;
  const _FilePickerRow({
    required this.buttonText,
    required this.filename,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      OutlinedButton(onPressed: onPressed, child: Text(buttonText)),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          filename,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: muted, fontSize: 12),
        ),
      ),
    ],
  );
}

class _NewExpenseDialog extends StatefulWidget {
  const _NewExpenseDialog();
  @override
  State<_NewExpenseDialog> createState() => _NewExpenseDialogState();
}

class _NewExpenseDialogState extends State<_NewExpenseDialog> {
  String category = 'Хангамж';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Зардал бүртгэх'),
    content: SizedBox(
      width: 350,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _FieldLabel('Тайлбар'),
          const SizedBox(height: 6),
          const TextField(
            decoration: InputDecoration(hintText: 'Жишээ нь: кофены үр'),
          ),
          const SizedBox(height: 14),
          const _FieldLabel('Дүн (₮)'),
          const SizedBox(height: 6),
          const TextField(
            keyboardType: TextInputType.number,
            decoration: InputDecoration(hintText: '0'),
          ),
          const SizedBox(height: 14),
          const _FieldLabel('Ангилал'),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: category,
            items: [
              'Хангамж',
              'Түрээс',
              'Ашиглалтын зардал',
              'Бусад',
            ].map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
            onChanged: (v) => setState(() => category = v ?? category),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Болих'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        style: FilledButton.styleFrom(backgroundColor: green),
        child: const Text('Зардал хадгалах'),
      ),
    ],
  );
}
