part of '../main.dart';

extension _VisionSettings on _SocialRepliesState {
  Future<void> _photoSettings() async {
    final store = _photoStore;
    if (store == null) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PhotoSettings(editor: this, store: store),
    );
  }
}

class _PhotoSettings extends StatefulWidget {
  const _PhotoSettings({required this.editor, required this.store});
  final _SocialRepliesState editor;
  final PhotoStore store;
  @override
  State<_PhotoSettings> createState() => _PhotoSettingsState();
}

class _PhotoSettingsState extends State<_PhotoSettings> {
  final client = OllamaClient();
  OllamaPull? pull;
  PhotoCatalog? catalog;
  _SocialRepliesState get editor => widget.editor;
  String t(String mn, String en) => editor.t(mn, en);
  PhotoMemory? memory;
  List<String> models = [];
  bool busy = false;
  String? status;
  double? progress;
  static const caption = _SocialRepliesState._caption;

  @override
  void initState() {
    super.initState();
    _run(() async {
      memory = await widget.store.load();
      if (mounted && editor.enabled) await _detect();
    });
  }

  @override
  void dispose() {
    pull?.close();
    catalog?.close();
    client.close();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      status = null;
      progress = null;
    });
    try {
      await task();
    } on FormatException catch (e) {
      status = switch (e.message) {
        'branch' => t(
          'Өөр салбарын файл байна. Зөв салбараа сонгоно уу.',
          'This file belongs to a different branch.',
        ),
        'full' => t(
          '10,000 жишээний хязгаар хүрлээ.',
          'The 10,000 example limit was reached.',
        ),
        _ => t(
          'Зургийн сангийн файл эсвэл хувилбар буруу байна.',
          'Invalid or incompatible photo learning file.',
        ),
      };
    } catch (_) {
      status = t(
        'Үйлдэл дууссангүй. Файл эсвэл холболтоо шалгана уу.',
        'Could not complete this action. Check file access or connection.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _detect() async {
    try {
      models = await client.visionModels();
      if (models.isEmpty)
        status = t(
          'Зураг унших загвар олдсонгүй.',
          'No local vision model found.',
        );
    } catch (_) {
      status = t(
        'Ollama-г нээнэ үү. Суулгаагүй бол «AI татаж ажиллуулах» сонголтыг ашиглана уу.',
        'Open Ollama. If missing, use “Download and run AI” to set it up first.',
      );
    }
  }

  Future<void> _download() async {
    final job = pull = OllamaPull();
    try {
      await job.download((value) {
        if (mounted) setState(() => progress = value);
      }, vision: true);
      if (!mounted) return;
      await _detect();
      if (!mounted || !editor.mounted) return;
      if (!models.contains(OllamaPull.visionModel))
        throw const FormatException();
      editor._chooseVision(OllamaPull.visionModel);
      status = t('Зураг таних загвар бэлэн.', 'Local vision model ready.');
    } catch (_) {
      status = t(
        'Загварыг татаж чадсангүй. Ollama, интернэт болон дискээ шалгана уу.',
        'Model download failed. Check Ollama, internet and disk space.',
      );
    } finally {
      job.close();
      pull = null;
    }
  }

  Future<void> _index() async {
    final items = socialStock(await editor.widget.loadStock!(), DateTime.now());
    if (!mounted) return;
    final job = catalog = PhotoCatalog(
      File('${widget.store.file.path}.catalog'),
    );
    int total = 0;
    try {
      final count = await job.update(items, (done, all) {
        total = all;
        if (mounted)
          setState(() {
            progress = all == 0 ? 1 : done / all;
            status = t(
              'Каталогийн зураг · $done / $all',
              'Catalog photos · $done / $all',
            );
          });
      });
      status = t(
        '$total зургаас $count зургийг хайлтад бэлдлээ.',
        '$count of $total available catalog photos indexed.',
      );
    } finally {
      job.close();
      catalog = null;
    }
  }

  Future<void> _export() async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: t('Сурсан жишээ хадгалах', 'Export photo learning'),
      fileName:
          'Oyudent-Photo-${editor.widget.location!.name}-${DateTime.now().millisecondsSinceEpoch}.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (path == null || !mounted) return;
    await widget.store.exportFile(File(path));
    status = t(
      'Сурсан жишээг файлд хадгаллаа.',
      'Export saved. Import it on another PC in this branch.',
    );
  }

  Future<void> _import() async {
    final file = await FilePicker.platform.pickFiles(
      dialogTitle: t('Сурсан жишээ нэгтгэх', 'Merge photo learning'),
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (file == null || !mounted) return;
    final counts = await widget.store.importFile(File(file.files.single.path!));
    memory = await widget.store.load();
    status = t(
      'Нэмсэн ${counts.added} · Давхардсан ${counts.duplicates} · Зөрсөн ${counts.conflicts}. Зөрсөн үед энэ компьютерийн сонголтыг үлдээлээ.',
      'Added ${counts.added} · Duplicates ${counts.duplicates} · Conflicts ${counts.conflicts}. Local choices kept for conflicts.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final chosen = editor.visionModel;
    return AlertDialog(
      key: const ValueKey('photo-settings-dialog'),
      title: Text(t('Зургийн сан ба AI', 'Photo learning & AI')),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(editor.warehouse, style: _SocialRepliesState._title),
            if (memory != null) ...[
              const SizedBox(height: 6),
              Text(
                t(
                  '${memory!.count} жишээ · ${memory!.products} хувилбар',
                  '${memory!.count} examples · ${memory!.products} variants',
                ),
                key: const ValueKey('photo-count'),
                style: const TextStyle(
                  color: green,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                t(
                  'Ижил салбарын өөр компьютерээс авсан жишээг нэгтгэнэ. Зураг, чат, үнэ, үлдэгдэл, AI загвар файлд орохгүй.',
                  'Merge examples from trusted PCs in this branch. Exports exclude photos, chats, prices, stock and model weights.',
                ),
                style: caption,
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('photo-export'),
                    onPressed: busy || memory!.count == 0
                        ? null
                        : () => _run(_export),
                    icon: const Icon(Icons.file_upload_outlined, size: 18),
                    label: Text(t('Экспорт', 'Export')),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('photo-import'),
                    onPressed: busy ? null : () => _run(_import),
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: Text(t('Импорт · Нэгтгэх', 'Import & merge')),
                  ),
                ],
              ),
              const Divider(height: 24),
            ],
            Text(
              t('Каталогийн зураг', 'Catalog photos'),
              style: _SocialRepliesState._title,
            ),
            Text(
              t(
                'Энэ салбарын барааны зургийг Oyudent сайтаас уншиж хайлтад бэлдэнэ. Шинэ бараа нэмсний дараа дахин ажиллуулна уу.',
                'Index available branch photos from Oyudent for visual search. Update after adding products.',
              ),
              style: caption,
            ),
            OutlinedButton.icon(
              key: const ValueKey('photo-index'),
              onPressed: busy || editor.widget.loadStock == null
                  ? null
                  : () => _run(_index),
              icon: const Icon(Icons.sync, size: 18),
              label: Text(t('Зураг бэлдэх', 'Index catalog photos')),
            ),
            const Divider(height: 24),
            Text(
              t('Шошго унших · Ollama', 'Label reading · Ollama'),
              style: _SocialRepliesState._title,
            ),
            if (!editor.enabled)
              Text(
                t(
                  'Шошго уншихын тулд «Дотоод AI»-г асаана уу.',
                  'Turn on local AI to read labels.',
                ),
                style: caption,
              )
            else ...[
              Wrap(
                spacing: 6,
                children: [
                  for (final name in <String?>{null, ?chosen, ...models})
                    ChoiceChip(
                      selected: chosen == name,
                      onSelected: busy
                          ? null
                          : (_) => setState(() => editor._chooseVision(name)),
                      label: Text(name ?? t('Автомат', 'Auto')),
                    ),
                ],
              ),
              Wrap(
                spacing: 6,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('photo-pull'),
                    onPressed: busy ? null : () => _run(_download),
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(
                      t(
                        'Qwen3-VL 2B татах · 1.9 ГБ',
                        'Download Qwen3-VL 2B · 1.9 GB',
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _run(_detect),
                    child: Text(t('Шалгах', 'Detect models')),
                  ),
                ],
              ),
            ],
            if (busy) LinearProgressIndicator(value: progress),
            if (status != null) ...[const SizedBox(height: 10), Text(status!)],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('photo-close-settings'),
          onPressed: () => Navigator.pop(context),
          child: Text(
            busy ? t('Зогсоож хаах', 'Stop and close') : t('Хаах', 'Close'),
          ),
        ),
      ],
    );
  }
}
