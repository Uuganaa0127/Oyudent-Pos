part of '../main.dart';

extension _SocialPhotos on _SocialRepliesState {
  PhotoStore? get _photoStore {
    final file = widget.photoFile, location = widget.location;
    if (file == null || location == null || widget.branchId.isEmpty)
      return null;
    return PhotoStore(file, jsonEncode([widget.branchId, location.name]));
  }

  Future<void> _localPhoto() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpeg', 'jpg', 'png', 'webp'],
      );
      if (picked == null || !mounted || inbox || demo) return;
      final file = File(picked.files.single.path!);
      await _reviewPhoto(
        fetch: () async {
          if (await file.length() > 8 * 1024 * 1024)
            throw const FormatException();
          return file.readAsBytes();
        },
        caption: input.text,
        current: () => mounted && !inbox && !demo,
      );
    } catch (_) {
      if (mounted)
        _notice(
          context,
          t('Зураг нээж чадсангүй.', 'Could not open this photo.'),
          failed: true,
        );
    }
  }

  Future<void> _reviewPhoto({
    required Future<Uint8List> Function() fetch,
    required String caption,
    required bool Function() current,
    bool canReply = true,
  }) async {
    final store = _photoStore;
    if (store == null || !current() || widget.loadStock == null) return;
    if (busy) _stopDraft();
    final revision = generation;
    bool valid() =>
        mounted &&
        current() &&
        revision == generation &&
        widget.photoFile?.path == store.file.path;
    final reply = await showDialog<SocialMatch>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PhotoReview(
        editor: this,
        store: store,
        fetch: fetch,
        caption: caption,
        current: valid,
        canReply: canReply,
      ),
    );
    if (reply == null || !valid() || !canReply) return;
    _setProductReply(
      reply,
      reply.requested == null
          ? t('Шошго тодруулах', 'Request a clearer label')
          : t(
              'Ажилтан баталгаажуулсан · Зургаар хайх',
              'Photo match confirmed by staff',
            ),
    );
  }
}

class _PhotoReview extends StatefulWidget {
  const _PhotoReview({
    required this.editor,
    required this.store,
    required this.fetch,
    required this.caption,
    required this.current,
    required this.canReply,
  });
  final _SocialRepliesState editor;
  final PhotoStore store;
  final Future<Uint8List> Function() fetch;
  final String caption;
  final bool Function() current;
  final bool canReply;

  @override
  State<_PhotoReview> createState() => _PhotoReviewState();
}

class _PhotoReviewState extends State<_PhotoReview> {
  final ai = OllamaClient();
  final search = TextEditingController();
  late final catalog = PhotoCatalog(File('${widget.store.file.path}.catalog'));
  _SocialRepliesState get editor => widget.editor;
  String t(String mn, String en) => editor.t(mn, en);
  bool get active => mounted && widget.current();
  MemoryImage? preview;
  PhotoQuery? query;
  List<SocialItem> items = [];
  List<PhotoCandidate> matches = [];
  SocialItem? selected;
  String? problem, model;
  bool scanning = true, saving = false;
  static const caption = _SocialRepliesState._caption;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void dispose() {
    ai.close();
    catalog.close();
    search.dispose();
    if (preview != null) unawaited(preview!.evict());
    super.dispose();
  }

  Future<void> _scan() async {
    var message = t(
      'Зургийг нээж чадсангүй. 8 МБ хүртэлх JPG, PNG эсвэл WebP зураг ашиглана уу.',
      'Photo unavailable. Refresh the chat or use a still JPG, PNG or WebP up to 8 MB.',
    );
    try {
      final image = await ProductImage.prepare(await widget.fetch());
      if (!active) return;
      setState(() => preview = MemoryImage(image.jpeg));
      var label = const ProductLabel();
      if (editor.enabled) {
        try {
          final name = editor.visionModel ?? (await ai.visionModels()).first;
          if (!active) return;
          label = await ai.readProductLabel(image.jpeg, name);
          model = name;
        } catch (_) {
          if (!active) return;
          problem = t(
            'Зургийн AI ажилласангүй. Баркод, зургийн сан эсвэл нэрээр хайна уу.',
            'Vision unavailable. Barcode, saved examples and manual search still work.',
          );
        }
      }
      if (!active) return;
      message = t(
        'Салбарын үлдэгдэл олдсонгүй. Холболтоо шалгана уу.',
        'No verified stock. Check this branch and connection.',
      );
      items = socialStock(await editor.widget.loadStock!(), DateTime.now());
      if (!active) return;
      if (items.isEmpty) throw const FormatException();
      final request = PhotoQuery(image, label, caption: widget.caption);
      message = t(
        'Зургийн санг уншиж чадсангүй.',
        'Could not read the local photo library.',
      );
      final memory = await widget.store.load();
      if (!active) return;
      matches = await request.rank(items, memory, catalog.load(items));
      query = request;
    } catch (_) {
      problem = message;
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  Future<void> _confirm() async {
    final product = selected;
    if (saving || !active || query == null || product == null) return;
    setState(() {
      saving = true;
      problem = null;
    });
    var message = t(
      'Үлдэгдэл өөрчлөгдсөн эсвэл холболт тасарсан. Зургийг дахин нээнэ үү.',
      'Stock changed or unavailable. Reopen the photo and check again.',
    );
    try {
      // Never use a model, transferred file or an old screen for commercial facts.
      final fresh = socialStock(
        await editor.widget.loadStock!(),
        DateTime.now(),
      );
      if (!active) return;
      final item = fresh.singleWhere((p) => p.photoKey == product.photoKey);
      if (item.label != product.label ||
          item.price != product.price ||
          item.stock != product.stock ||
          item.sku != product.sku) {
        throw const FormatException();
      }
      message = t(
        'Баталгаажуулалтыг хадгалж чадсангүй. Зургийн санг шалгана уу.',
        'Could not save this confirmation. Check the photo library.',
      );
      await widget.store.confirm(query!.example(item));
      if (!active) return;
      Navigator.pop(
        context,
        confirmedPhotoReply(item, widget.caption, english: !editor.widget.mn),
      );
    } catch (_) {
      if (mounted)
        setState(() {
          problem = message;
          saving = false;
        });
    }
  }

  void _clarify() {
    Navigator.pop(
      context,
      SocialMatch(
        status: 'clarify',
        quantity: 1,
        draft: t(
          'Сайн байна уу? Савлагаан дээрх REF код эсвэл баркод, өнгө, хэмжээ харагдахуйц ойрын зураг явуулж болох уу?',
          'Hello! Could you send a close-up of the label showing the REF or barcode, shade and size?',
        ),
      ),
    );
  }

  Widget _tile(PhotoCandidate match) {
    final item = match.item;
    final chosen = item.photoKey == selected?.photoKey;
    final why = [
      if (match.barcode) t('Баркод', 'Barcode'),
      if (match.ref) 'REF',
      if (match.words) t('Нэр', 'Label'),
      if (match.learned) t('Сурсан жишээ', 'Learned example'),
      if (match.catalog) t('Каталогийн зураг', 'Catalog photo'),
      if (match.checkVariant) t('Хувилбар шалгах', 'Check variant'),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: chosen ? activeSurface : panelColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: chosen ? green : lineColor),
        ),
        child: InkWell(
          key: ValueKey('photo-item-${item.photoKey}'),
          borderRadius: BorderRadius.circular(10),
          onTap: saving ? null : () => setState(() => selected = item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 12, 10),
            child: Row(
              children: [
                Icon(
                  chosen ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: chosen ? green : muted,
                  size: 20,
                ),
                const SizedBox(width: 10),
                if (PhotoCatalog.allowed(item.imageUrl)) ...[
                  SizedBox.square(
                    dimension: 52,
                    child: _ProductImage(imageUrl: item.imageUrl),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      editor._stockLine(item),
                      if (why.isNotEmpty)
                        Text(
                          why.join(' · '),
                          style: caption.copyWith(
                            color: match.checkVariant ? warningInk : green,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _details() {
    final label = query?.label;
    final clues = [
      if (label != null) ...[
        label.brand,
        label.name,
        label.shade,
        label.size,
        if (label.ref.isNotEmpty) 'REF ${label.ref}',
      ],
      if (query?.barcode.isNotEmpty == true) query!.barcode,
    ].where((s) => s.isNotEmpty).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(editor.warehouse, style: _SocialRepliesState._title),
        const SizedBox(height: 5),
        Text(model ?? t('Дотоод хайлт', 'Local lookup'), style: caption),
        if (clues.isNotEmpty)
          SelectableText(
            clues,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        if (scanning) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          const SizedBox(height: 6),
          Text(
            t(
              'Зураг, үлдэгдлийг шалгаж байна…',
              'Checking photo and branch stock…',
            ),
            style: caption,
          ),
        ],
        if (problem != null)
          Text(problem!, style: caption.copyWith(color: warningInk)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final searching = search.text.trim().isNotEmpty;
    final rows = searching
        ? searchPhotoItems(items, search.text).toList()
        : matches;
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        key: const ValueKey('photo-review'),
        title: Text(t('Зурагтай барааг тулгах', 'Check the product photo')),
        scrollable: true,
        content: SizedBox(
          width: 665,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (preview != null) ...[
                    SizedBox(
                      width: 170,
                      height: 145,
                      child: InteractiveViewer(
                        maxScale: 6,
                        child: Image(image: preview!, fit: BoxFit.contain),
                      ),
                    ),
                    const SizedBox(width: 16),
                  ],
                  Expanded(child: _details()),
                ],
              ),
              if (query != null) ...[
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('photo-search'),
                  controller: search,
                  enabled: !saving,
                  decoration: InputDecoration(
                    prefixIcon: _ScanButton(
                      key: const ValueKey('scan-photo-product'),
                      mn: editor.widget.mn,
                      onCode: saving
                          ? null
                          : (code) => setState(() {
                              search.text = code;
                              selected = null;
                            }),
                    ),
                    hintText: t(
                      'Бусад бараа · нэр, REF, баркод',
                      'Search all items by name, REF or barcode',
                    ),
                  ),
                  onChanged: (_) => setState(() => selected = null),
                ),
                const SizedBox(height: 10),
                Text(
                  rows.isEmpty
                      ? t(
                          'Тохирох бараа олдсонгүй. Нэрээр хайх эсвэл шошгоны зураг авна уу.',
                          'No match. Search manually or ask for a label photo.',
                        )
                      : searching
                      ? t(
                          'Хайлтын үр дүн · ${rows.length}',
                          'Results · ${rows.length}',
                        )
                      : t(
                          'Боломжит бараа · Өнгө, хэмжээг шалгаад сонгоно уу',
                          'Suggestions · Check shade and size before selecting',
                        ),
                  style: caption,
                ),
                const SizedBox(height: 6),
                if (rows.length <= 3)
                  for (final row in rows) _tile(row)
                else
                  SizedBox(
                    height: 240,
                    child: ListView.builder(
                      primary: false,
                      itemCount: rows.length,
                      itemBuilder: (_, i) => _tile(rows[i]),
                    ),
                  ),
                const SizedBox(height: 6),
                Text(
                  t(
                    'Батлахад тухайн барааны хувилбар болон зургийн шинжийг энэ салбарт хадгална. Зураг, чат хадгалахгүй.',
                    'Confirming teaches this branch the selected variant using image and label features. Photos and chats stay out of storage.',
                  ),
                  style: caption,
                ),
                if (selected != null)
                  Text(
                    selected!.label,
                    style: const TextStyle(
                      color: green,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: Text(t('Буцах', 'Cancel')),
          ),
          if (widget.canReply)
            OutlinedButton(
              key: const ValueKey('photo-clarify'),
              onPressed: saving ? null : _clarify,
              child: Text(t('Шошгоны зураг хүсэх', 'Ask for label')),
            ),
          FilledButton.icon(
            key: const ValueKey('photo-confirm'),
            onPressed: saving || selected == null || !active ? null : _confirm,
            icon: const Icon(Icons.check, size: 18),
            label: Text(
              saving
                  ? t('Хадгалж байна…', 'Saving…')
                  : t('Баталж сургах', 'Confirm & learn'),
            ),
          ),
        ],
      ),
    );
  }
}
