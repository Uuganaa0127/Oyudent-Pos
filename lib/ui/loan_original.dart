part of '../main.dart';

extension _LoanOriginals on _PosLoans {
  LoanBook retainWord(
    LoanBook next,
    LoanImportItem item, {
    LoanBook? held,
    bool forTracker = false,
  }) {
    if (item.wordBytes == null) return next;
    final file = settingsFile;
    if (file == null)
      throw const FormatException(
        'Эх Word файлыг хадгалахын тулд нэвтэрнэ үү.',
      );
    return LoanOriginalStore(file)
        .attach(next, item, held: held, forTracker: forTracker);
  }

  Widget originalActions(LoanWordRef ref, {bool showName = true}) =>
      settingsFile == null
      ? const SizedBox.shrink()
      : _OriginalWordActions(ref, LoanOriginalStore(settingsFile!), showName);
}

class _OriginalWordActions extends StatefulWidget {
  const _OriginalWordActions(this.ref, this.store, this.showName);

  final LoanWordRef ref;
  final LoanOriginalStore store;
  final bool showName;

  @override
  State<_OriginalWordActions> createState() => _OriginalWordActionsState();
}

class _OriginalWordActionsState extends State<_OriginalWordActions> {
  bool working = false;

  Future<void> output({required bool print}) async {
    if (working) return;
    setState(() => working = true);
    final ref = widget.ref;
    final store = widget.store;
    try {
      if (print) {
        final status = await store.showPrintDialog(ref);
        if (!mounted) return;
        _notice(context, switch (status) {
          WordPrintStatus.sent => 'Word дээр хэвлэхийг зөвшөөрлөө.',
          WordPrintStatus.cancelled => 'Хэвлэхийг цуцаллаа.',
          WordPrintStatus.opened =>
            Platform.isMacOS
                ? 'Эх гэрээний хуулбарыг нээлээ. Хэвлэхдээ ⌘ + P дарна уу.'
                : 'Эх гэрээний хуулбарыг нээлээ. Хэвлэхдээ Ctrl + P дарна уу.',
        });
      } else {
        final bytes = store.read(ref);
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'Эх гэрээг Word хэлбэрээр хадгалах',
          fileName: LoanOriginalStore.filename(ref.filename),
          type: FileType.custom,
          allowedExtensions: ['docx'],
          bytes: bytes,
          lockParentWindow: true,
        );
        if (mounted && path != null)
          _notice(context, 'Эх гэрээний хуулбарыг хадгаллаа.');
      }
    } catch (error) {
      if (mounted)
        _notice(
          context,
          error is FormatException
              ? error.message
              : print
              ? 'Эх гэрээг Word дээр нээж чадсангүй.'
              : 'Эх гэрээг хадгалж чадсангүй.',
          failed: true,
        );
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (widget.showName)
          Tooltip(
            message:
                'Оруулсан эх файл. Дараа нь хийсэн засвар, төлөлт ороогүй.',
            child: Text(
              LoanOriginalStore.filename(widget.ref.filename),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        OutlinedButton.icon(
          key: ValueKey('loan-word-save-${widget.ref.digest}'),
          onPressed: working ? null : () => output(print: false),
          icon: const Icon(Icons.save_alt_outlined),
          label: const Text('Эх Word хадгалах'),
        ),
        FilledButton.tonalIcon(
          key: ValueKey('loan-word-print-${widget.ref.digest}'),
          onPressed: working ? null : () => output(print: true),
          icon: const Icon(Icons.print_outlined),
          label: const Text('Эх гэрээ хэвлэх'),
        ),
      ],
    ),
  );
}
