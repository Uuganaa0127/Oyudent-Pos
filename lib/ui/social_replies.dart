part of '../main.dart';

// Keep larger branch searches off the cashier's UI thread.
List<SocialItem> _socialCandidates((String, List<SocialItem>) input) =>
    shortlistSocial(input.$1, input.$2);

SocialMatch _socialMatch((String, List<SocialItem>, AiSuggestion?) input) =>
    matchSocial(
      input.$1,
      input.$2,
      suggestedSku: input.$3?.sku,
      intent: input.$3?.intent,
    );

class _SocialReplies extends StatefulWidget {
  const _SocialReplies({
    super.key,
    required this.branch,
    required this.location,
    required this.mn,
    required this.loadStock,
    required this.settings,
    required this.photoFile,
    required this.account,
    required this.branchId,
    required this.branchIds,
    required this.messengerVault,
    required this.initialChat,
    required this.onLinkChanged,
    required this.onViewed,
    required this.watchStatus,
    required this.guard,
  });
  final String account, branchId;
  final List<String> branchIds;
  final MessengerVault messengerVault;
  final MessengerAlert? initialChat;
  final MessengerWatchStatus? watchStatus;
  final void Function(String branch, bool linked) onLinkChanged;
  final void Function(
    String branch,
    String page,
    MessengerThread thread,
    List<MessengerMessage> messages,
  )
  onViewed;
  final MessengerSendGuard guard;
  final String branch;
  final SalesWarehouse? location;
  final bool mn;
  final Future<List<Product>> Function()? loadStock;
  final File? settings, photoFile;

  @override
  State<_SocialReplies> createState() => _SocialRepliesState();
}

// Messages and drafts live only in this page. Changing the cashier or the
// branch replaces the page, cancels inference and drops the old stock.
class _SocialRepliesState extends State<_SocialReplies> {
  final input = TextEditingController(), draft = TextEditingController();
  bool enabled = true, busy = false, reviewed = false;
  bool modelVerified = false;
  bool modelFailed = false;

  Future<void> _setupLocalAi() async {
    if (busy) return;
    final selected = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LocalSetupDialog(preferred: model, mn: widget.mn),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _stop();
      filePath = null;
      model = selected;
      enabled = modelVerified = true;
      modelFailed = false;
    });
    _saveSettings();
    _notice(
      context,
      t(
        'AI бэлэн. Шинэ ноорог бэлдэхэд $selected ашиглана.',
        'AI ready. New drafts will use $selected.',
      ),
    );
  }

  Widget _setupAiButton() {
    final ready = enabled && modelVerified;
    return OutlinedButton.icon(
      key: const ValueKey('social-setup'),
      style: OutlinedButton.styleFrom(
        foregroundColor: ready ? green : _rail,
        backgroundColor: ready ? activeSurface : panelColor,
      ),
      onPressed: busy ? null : _setupLocalAi,
      icon: Icon(
        ready ? Icons.check_circle_outline : Icons.download_rounded,
        size: 18,
      ),
      label: Text(
        ready
            ? t('AI бэлэн · Шалгах', 'AI ready · Test')
            : t('AI татаж ажиллуулах', 'Download and run AI'),
      ),
    );
  }

  final inboxKey = GlobalKey<_FacebookInboxState>();
  MessengerAlert? pendingChat;
  bool inbox = false;
  int? sample;
  int generation = 0;
  String channel = 'Messenger';
  String? filePath, model, error, engine, visionModel;
  SocialMatch? result;
  AiSuggestion? suggestion;
  OllamaClient? client;
  SocialGguf? runner;
  String t(String mn, String en) => widget.mn ? mn : en;
  bool get demo => sample != null;
  String get warehouse => [widget.branch, ?widget.location?.label].join(' · ');
  String get modelLabel => filePath != null
      ? 'GGUF · ${File(filePath!).uri.pathSegments.last.replaceFirst(RegExp(r'\.gguf$', caseSensitive: false), '')}'
      : model ?? 'Ollama';

  @override
  void initState() {
    super.initState();
    pendingChat = widget.initialChat;
    inbox = pendingChat != null;
    // A portable installation may supply a path to an existing local model.
    // It is never a URL, executable, command or download location.
    try {
      final config = widget.settings;
      if (config != null && config.existsSync()) {
        final data = jsonDecode(config.readAsStringSync()) as Map;
        enabled = data['enabled'] != false;
        filePath = data['gguf'] as String?;
        model = data['ollama'] as String?;
        visionModel = data['vision'] as String?;
      } else if (SocialGguf.supported) {
        final file = File(
          '${File(Platform.resolvedExecutable).parent.path}/data/social-model.txt',
        );
        if (file.existsSync() && file.lengthSync() < 2048) {
          final path = file.readAsStringSync().trim();
          if (RegExp(
                r'^[A-Za-z]:[\\/].+\.gguf$',
                caseSensitive: false,
              ).hasMatch(path) &&
              File(path).existsSync())
            modelVerified = modelFailed = false;
          filePath = path;
        }
      }
    } catch (_) {
      enabled = false;
      filePath = null;
      model = null;
    }
  }

  void _saveSettings() {
    if (widget.settings == null) return;
    try {
      _writeLocal(widget.settings!, {
        'enabled': enabled,
        'gguf': filePath,
        'ollama': model,
        'vision': visionModel,
      });
    } catch (_) {
      _notice(
        context,
        t(
          'Энэ удаагийн тохиргоог хадгалж чадсангүй.',
          'Could not save the local model preference.',
        ),
        failed: true,
      );
    }
  }

  void _chooseVision(String? value) {
    setState(() => visionModel = value);
    _saveSettings();
  }

  void _stopDraft() => setState(_stop);

  Future<void> _scanProduct() async {
    final load = widget.loadStock;
    if (busy || inbox || demo || load == null) return;
    final branch = widget.branchId, location = widget.location;
    final revision = generation, previous = draft.text;
    bool current() =>
        mounted &&
        generation == revision &&
        widget.branchId == branch &&
        widget.location == location &&
        widget.loadStock != null &&
        draft.text == previous;

    final code = await _readBarcode(context, mn: widget.mn);
    if (code == null || !current()) return;
    if (_previewScan(code)) {
      await _showScanText(context, code, mn: widget.mn);
      return;
    }

    // Keep the code local. Only the existing customer message informs the draft.
    Future<List<SocialItem>> matches() async {
      final items = socialStock(await load(), DateTime.now());
      return items
          .where((item) => item.stock > 0 && item.scanLabels.contains(code))
          .toList();
    }

    setState(() => busy = true);
    try {
      final choices = await matches();
      if (!current()) return;
      setState(() => busy = false);
      if (choices.isEmpty) {
        _notice(
          context,
          t(
            'Энэ кодтой барааны үлдэгдэл олдсонгүй.',
            'No in-stock product matches this code here.',
          ),
        );
        return;
      }
      final selected = await showDialog<SocialItem>(
        context: context,
        builder: (dialog) => SimpleDialog(
          title: Text(
            t(
              'Ноорог бэлдэх бараагаа сонгоно уу',
              'Choose a product to draft a reply',
            ),
          ),
          children: [
            for (final item in choices)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, item),
                child: SizedBox(width: 420, child: _stockLine(item)),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog),
              child: Text(t('Цуцлах', 'Cancel')),
            ),
          ],
        ),
      );
      if (selected == null || !current()) return;
      setState(() => busy = true);
      final fresh = await matches();
      if (!current()) return;
      final item = fresh.singleWhere((i) => i.photoKey == selected.photoKey);
      if (item.label != selected.label ||
          item.sku != selected.sku ||
          item.stock != selected.stock ||
          item.price != selected.price) {
        throw const FormatException();
      }
      _setProductReply(
        confirmedPhotoReply(item, input.text, english: !widget.mn),
        t(
          'Ажилтан баталгаажуулсан · QR / баркод',
          'QR / barcode confirmed by staff',
        ),
      );
    } catch (_) {
      if (current()) {
        _notice(
          context,
          t(
            'Үлдэгдэл өөрчлөгдсөн эсвэл холболт тасарсан. Дахин уншуулна уу.',
            'Stock changed or unavailable. Scan again.',
          ),
          failed: true,
        );
      }
    } finally {
      if (mounted && busy && generation == revision)
        setState(() => busy = false);
    }
  }

  void _setProductReply(SocialMatch reply, String source) {
    setState(() {
      _clear();
      result = reply;
      draft.text = reply.draft;
      engine = source;
    });
  }

  void _stop() {
    generation++;
    client?.close();
    runner?.close();
    client = null;
    runner = null;
    busy = false;
  }

  @override
  void dispose() {
    _stop();
    input.dispose();
    draft.dispose();
    super.dispose();
  }

  void _clear() {
    _stop();
    reviewed = false;
    result = null;
    suggestion = null;
    error = null;
    engine = null;
    draft.clear();
  }

  void _switch(int? index, {bool facebook = false}) {
    setState(() {
      _clear();
      inbox = facebook;
      sample = index;
      input.text = index == null ? '' : sampleMessages[index].text;
    });
  }

  void _incoming(String message) {
    if (!mounted || !inbox) return;
    setState(() {
      _clear();
      input.text = message;
    });
    if (message.trim().isNotEmpty &&
        message.length <= 2000 &&
        widget.loadStock != null)
      _generate();
  }

  Future<void> _chooseFile() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['gguf'],
      );
      if (!mounted || picked == null) return;
      final path = picked.files.single.path;
      if (path == null ||
          !RegExp(
            r'^[A-Za-z]:[\\/].+\.gguf$',
            caseSensitive: false,
          ).hasMatch(path))
        throw const FormatException();
      setState(() {
        filePath = path;
        model = null;
        enabled = true;
      });
      _saveSettings();
    } catch (_) {
      if (mounted)
        _notice(
          context,
          t(
            'Энэ компьютер дээрх GGUF файл сонгоно уу.',
            'Choose a local GGUF file.',
          ),
          failed: true,
        );
    }
  }

  Future<void> _chooseOllama() async {
    final key = ++generation;
    final service = client = OllamaClient();
    setState(() => busy = true);
    try {
      final models = await service.models();
      if (!mounted || generation != key) return;
      if (models.isEmpty) throw const OllamaFailure('No local model');
      final chosen = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(t('Энэ компьютерийн загвар', 'Models on this PC')),
          children: [
            for (final name in models)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, name),
                child: Text(name),
              ),
          ],
        ),
      );
      if (!mounted || generation != key || chosen == null) return;
      setState(() {
        enabled = true;
        filePath = null;
        modelVerified = modelFailed = false;
        model = chosen;
      });
      _saveSettings();
    } catch (_) {
      if (mounted && generation == key)
        _notice(
          context,
          t(
            'Ollama-г асааж, дотоод загвар суулгасан эсэхээ шалгана уу.',
            'Start Ollama and check for an installed local model.',
          ),
          failed: true,
        );
    } finally {
      service.close();
      if (mounted && generation == key) setState(() => busy = false);
    }
  }

  Future<void> _generate() async {
    final message = input.text.trim();
    if (busy || message.isEmpty || message.length > 2000) return;
    setState(() {
      _clear();
      busy = true;
    });
    final key = generation;
    bool stale() => !mounted || key != generation;
    try {
      // A fresh read for each real inquiry. Never replace or clear the cart.
      final items = demo
          ? socialExamples(
              centech: widget.location == SalesWarehouse.riverGarden,
            )
          : socialStock(await widget.loadStock!(), DateTime.now());
      if (stale()) return;
      if (items.isEmpty) throw const FormatException();
      AiSuggestion? hint;
      String? used;
      if (enabled) {
        try {
          final shortlist = items.length < 500
              ? shortlistSocial(message, items)
              : await compute(_socialCandidates, (message, items));
          if (stale()) return;
          if (filePath != null) {
            runner = SocialGguf();
            hint = await suggestFromFile(
              runner!,
              filePath!,
              message,
              shortlist,
            );
            used = 'GGUF';
          } else {
            final ollama = client = OllamaClient();
            final name = model ?? (await ollama.models()).first;
            if (stale()) return;
            hint = await ollama.suggest(message, shortlist, name);
            used = name;
          }
        } catch (_) {
          // Stock lookup remains useful when a model is missing or invalid.
          if (stale()) return;
        }
      }
      if (stale()) return;
      final request = (message, items, hint);
      final match = items.length < 500
          ? _socialMatch(request)
          : await compute(_socialMatch, request);
      if (stale()) return;
      setState(() {
        result = match;
        suggestion = hint;
        engine = used;
        modelVerified = enabled && hint != null;
        modelFailed = enabled && hint == null;
        draft.text = match.draft;
        if (enabled && hint == null)
          error = t(
            'AI ажилласангүй. Барааны мэдээллээр ноорог бэлдлээ.',
            'Local AI unavailable. Draft prepared using catalog rules.',
          );
      });
    } catch (_) {
      if (!stale())
        setState(
          () => error = t(
            'Салбарын үлдэгдэл шалгаж чадсангүй. Холболт, агуулахаа шалгаад дахин оролдоно уу.',
            'No verified branch stock. Check the connection and warehouse, then retry.',
          ),
        );
    } finally {
      if (!stale()) setState(_stop);
    }
  }

  Future<void> _copy() async {
    if (!reviewed || demo || draft.text.trim().isEmpty || busy) return;
    try {
      await Clipboard.setData(ClipboardData(text: draft.text.trim()));
      if (mounted)
        _notice(
          context,
          t(
            'Хариуг хууллаа. Чатдаа оруулж илгээнэ үү.',
            'Copied. Paste the reply into your chat.',
          ),
        );
    } catch (_) {
      if (mounted)
        _notice(
          context,
          t('Хуулж чадсангүй.', 'Clipboard unavailable.'),
          failed: true,
        );
    }
  }

  static const _caption = TextStyle(color: muted, fontSize: 12, height: 1.45);
  static const _title = TextStyle(
    color: ink,
    fontSize: 16,
    fontWeight: FontWeight.w700,
  );

  Widget _modelControl() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Switch(
        key: const ValueKey('social-ai-switch'),
        value: enabled,
        activeTrackColor: _checkoutGreen,
        onChanged: (value) {
          setState(() {
            _stop();
            modelVerified = modelFailed = false;
            enabled = value;
          });
          _saveSettings();
        },
      ),
      const SizedBox(width: 6),
      PopupMenuButton<String>(
        enabled: enabled && !busy,
        tooltip: t('AI загвар сонгох', 'Choose AI model'),
        onSelected: (s) => s == 'gguf' ? _chooseFile() : _chooseOllama(),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'ollama',
            child: Text(t('Ollama загвар сонгох', 'Select Ollama model')),
          ),
          if (SocialGguf.supported)
            PopupMenuItem(
              value: 'gguf',
              child: Text(t('GGUF файл сонгох', 'Choose GGUF file')),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    enabled
                        ? modelFailed
                              ? t('AI ажиллахгүй байна', 'AI unavailable')
                              : t('Дотоод AI', 'Local AI')
                        : t('AI унтраалттай', 'AI off'),
                    style: const TextStyle(
                      fontSize: 13,
                      color: ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 185),
                    child: Text(
                      enabled
                          ? modelLabel
                          : t('Барааны мэдээллээр', 'Catalog rules'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _caption,
                    ),
                  ),
                ],
              ),
              if (enabled)
                const Icon(Icons.expand_more, color: muted, size: 20),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _pill(String text, {Color bg = activeSurface, Color fg = green}) =>
      Container(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: fg,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      );

  Widget _panel(List<Widget> children) => Material(
    color: panelColor,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: lineColor),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    ),
  );

  Widget _inquiry() => _panel([
    Row(
      children: [
        const Icon(Icons.chat_bubble_outline_rounded, color: green, size: 21),
        const SizedBox(width: 10),
        Expanded(
          child: Text(t('Ирсэн зурвас', 'Incoming message'), style: _title),
        ),
        if (!demo)
          IconButton(
            tooltip: t('Арилгах', 'Clear'),
            icon: const Icon(Icons.backspace_outlined, size: 18),
            onPressed: () => _switch(null),
          ),
      ],
    ),
    const SizedBox(height: 14),
    if (demo) ...[
      Text(t('Жишээ чат сонгох', 'Choose a sample chat'), style: _caption),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final (i, example) in sampleMessages.indexed)
            ChoiceChip(
              label: Text(
                example.name,
                style: TextStyle(
                  fontSize: 12,
                  color: sample == i ? green : ink,
                ),
              ),
              showCheckmark: false,
              selected: sample == i,
              onSelected: (_) => _switch(i),
            ),
        ],
      ),
    ] else
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final name in ['Messenger', 'Instagram', 'Facebook'])
            ChoiceChip(
              avatar: Icon(
                switch (name) {
                  'Messenger' => Icons.chat_rounded,
                  'Facebook' => Icons.facebook,
                  _ => Icons.camera_alt_outlined,
                },
                size: 16,
                color: channel == name ? green : muted,
              ),
              label: Text(
                name,
                style: TextStyle(
                  color: channel == name ? green : ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              selected: channel == name,
              showCheckmark: false,
              onSelected: (_) => setState(() => channel = name),
            ),
        ],
      ),
    if (!demo) ...[
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('social-scan'),
            onPressed: busy || widget.loadStock == null ? null : _scanProduct,
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: Text(t('QR / баркод уншуулах', 'Scan QR / barcode')),
          ),
          OutlinedButton.icon(
            key: const ValueKey('photo-open-file'),
            onPressed: busy || widget.loadStock == null || _photoStore == null
                ? null
                : _localPhoto,
            icon: const Icon(Icons.image_search, size: 18),
            label: Text(t('Зургаар хайх', 'Find by photo')),
          ),
        ],
      ),
    ],
    const SizedBox(height: 14),
    TextField(
      key: const ValueKey('social-input'),
      controller: input,
      readOnly: demo,
      minLines: 3,
      maxLines: 7,
      maxLength: demo ? null : 2000,
      decoration: InputDecoration(
        hintText: t(
          '$channel чатаас хэрэглэгчийн зурвасыг энд хуулж оруулна уу…',
          'Paste the customer’s $channel message here…',
        ),
        hintStyle: const TextStyle(fontSize: 14, color: muted),
      ),
      onChanged: (_) => setState(_clear),
    ),
    const SizedBox(height: 12),
    FilledButton.icon(
      key: const ValueKey('social-generate'),
      onPressed: busy
          ? () => setState(_stop)
          : input.text.trim().isEmpty || (!demo && widget.loadStock == null)
          ? null
          : _generate,
      icon: busy
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : Icon(enabled ? Icons.auto_awesome : Icons.edit_note, size: 18),
      label: Text(
        busy
            ? t('Зогсоох', 'Cancel')
            : result == null
            ? t('Хариу бэлдэх', 'Draft reply')
            : t('Дахин шалгах', 'Check again'),
      ),
    ),
    const SizedBox(height: 14),
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          demo ? Icons.science_outlined : Icons.storefront_outlined,
          size: 17,
          color: demo ? warningInk : muted,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            demo
                ? t(
                    'Зөвхөн жишээ бараа, үнэ, үлдэгдэл ашиглана.',
                    'Fictional products, prices and stock only.',
                  )
                : t(
                    '$warehouse · Үлдэгдлийг хариу бэлдэх бүрд шалгана.',
                    '$warehouse · Stock checked on each draft.',
                  ),
            style: _caption,
          ),
        ),
      ],
    ),
  ]);

  Widget _stockLine(SocialItem item) => Padding(
    padding: const EdgeInsets.only(top: 9),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                style: const TextStyle(
                  color: ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              if (item.variant.isNotEmpty || item.sku.isNotEmpty)
                Text(
                  [
                    item.variant,
                    item.sku,
                  ].where((s) => s.isNotEmpty).join(' · '),
                  style: _caption,
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${_stockText(item.stock)} ${t("ш", "pcs")}',
              style: TextStyle(
                color: item.stock > 0 ? _checkoutGreen : errorInk,
                fontWeight: FontWeight.w700,
                fontFeatures: _figures,
              ),
            ),
            if (item.price > 0)
              Text('${_money(item.price.toDouble())} ₮', style: _caption),
          ],
        ),
      ],
    ),
  );

  Widget _evidence(SocialMatch match) {
    final ok = match.status == 'available';
    final status = switch (match.status) {
      'available' => t('Бэлэн', 'Available'),
      'short' => t('Хүрэлцэхгүй', 'Insufficient'),
      'unavailable' => t('Дууссан', 'Out of stock'),
      _ => t('Тодруулах', 'Clarify'),
    };
    return _panel([
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 6,
        spacing: 8,
        children: [
          Text(
            demo
                ? t('Жишээ үлдэгдэл', 'Sample inventory')
                : t('Барааны үлдэгдэл', 'Branch stock'),
            style: _title,
          ),
          _pill(
            status,
            bg: ok ? _checkoutLight : warningSurface,
            fg: ok ? _checkoutGreen : warningInk,
          ),
        ],
      ),
      if (match.requested case final item?) ...[
        _stockLine(item),
        if (match.quantity > 1)
          Text(
            t(
              'Хүссэн тоо ${match.quantity}',
              'Requested quantity ${match.quantity}',
            ),
            style: _caption,
          ),
        if (match.alternatives.isNotEmpty) ...[
          const Divider(height: 24),
          Text(
            t('Харьцуулах боломжтой бараа', 'Options to compare'),
            style: _caption,
          ),
          for (final other in match.alternatives) _stockLine(other),
        ],
        if (!demo) ...[
          const SizedBox(height: 8),
          Text(
            t(
              'Нэгж үнэ. НӨАТ, хөнгөлөлтийг борлуулалт дээр нягтална уу.',
              'Check applicable tax and discounts at checkout.',
            ),
            style: _caption,
          ),
        ],
      ] else ...[
        const SizedBox(height: 10),
        Text(
          t(
            'Бараа эсвэл хувилбарыг баталгаажуулж чадсангүй. Үнэ оруулаагүй.',
            'The item or variant is uncertain. No price was quoted.',
          ),
          style: _caption,
        ),
      ],
    ]);
  }

  Widget _reply({Widget? sendControls}) => _panel([
    Row(
      children: [
        const Icon(Icons.edit_note_rounded, color: _checkoutGreen, size: 24),
        const SizedBox(width: 8),
        Expanded(
          child: Text(t('Хариуны ноорог', 'Reply draft'), style: _title),
        ),
        if (demo) _pill(t('ЖИШЭЭ', 'DEMO'), bg: warningSurface, fg: warningInk),
      ],
    ),
    if (error != null) ...[
      const SizedBox(height: 12),
      _pill(error!, bg: warningSurface, fg: warningInk),
    ],
    if (busy && sendControls == null) ...[
      const SizedBox(height: 28),
      const LinearProgressIndicator(),
      const SizedBox(height: 12),
      Text(t('Шалгаж байна…', 'Checking…'), style: _caption),
    ] else if (result == null && sendControls == null) ...[
      const SizedBox(height: 34),
      const Center(
        child: CircleAvatar(
          radius: 26,
          backgroundColor: _checkoutLight,
          child: Icon(
            Icons.mark_chat_read_outlined,
            size: 25,
            color: _checkoutGreen,
          ),
        ),
      ),
      const SizedBox(height: 14),
      Text(
        t('Хариугаа энд хянаж засна', 'Review and edit your reply here'),
        style: _title,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 6),
      Text(
        t(
          'Барааны нэр, хувилбар, үлдэгдэл болон үнийг шалгаад хариу бэлдэнэ.',
          'The POS checks the product, variant, stock and unit price before drafting.',
        ),
        style: _caption,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 32),
    ] else ...[
      const SizedBox(height: 12),
      Text(
        [
          if (busy)
            t(
              'Ноорог бэлдэж байна. Та шууд бичиж болно.',
              'Preparing a suggestion. Start typing to write your own reply.',
            )
          else
            engine ??
                (result == null
                    ? t('Гараар хариулах', 'Manual reply')
                    : t('Барааны мэдээлэл', 'Catalog rules')),
          if (suggestion != null)
            switch (suggestion!.intent) {
              'price' => t('Үнэ', 'Price'),
              'stock' => t('Үлдэгдэл', 'Availability'),
              'both' => t('Үнэ ба үлдэгдэл', 'Price and availability'),
              'alternative' => t('Өөр сонголт', 'Other options'),
              'details' => t('Дэлгэрэнгүй мэдээлэл', 'Details'),
              _ => t('Тодруулах', 'Clarification'),
            },
        ].join(' · '),
        style: _caption,
      ),
      const SizedBox(height: 10),
      TextField(
        key: const ValueKey('social-draft'),
        controller: draft,
        minLines: inbox ? 3 : 6,
        maxLength: inbox ? 2000 : null,
        maxLines: 12,
        style: const TextStyle(fontSize: 15, height: 1.45, color: ink),
        onChanged: (_) => setState(() {
          if (inbox && busy) _stop();
          reviewed = false;
        }),
      ),
      if (suggestion?.question case final question?)
        if (result?.status == 'available' && !draft.text.contains(question))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.add_comment_outlined, size: 16),
              label: Text(question),
              onPressed: () => setState(() {
                draft.text = '${draft.text.trim()}\n$question';
                reviewed = false;
              }),
            ),
          ),
      if (sendControls != null)
        sendControls
      else if (!demo) ...[
        CheckboxListTile(
          key: const ValueKey('social-reviewed'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
            t('Хариугаа нягталсан', 'I reviewed this draft'),
            style: const TextStyle(fontSize: 14),
          ),
          value: reviewed,
          onChanged: draft.text.trim().isEmpty
              ? null
              : (v) => setState(() => reviewed = v == true),
        ),
        FilledButton.icon(
          key: const ValueKey('social-copy'),
          onPressed: reviewed ? _copy : null,
          style: FilledButton.styleFrom(backgroundColor: _checkoutGreen),
          icon: const Icon(Icons.copy_rounded, size: 17),
          label: Text(t('Хариу хуулах', 'Copy reply')),
        ),
      ] else ...[
        const SizedBox(height: 10),
        Text(
          t(
            'Жишээ үнийг харилцагчид бүү илгээгээрэй.',
            'Sample prices are for practice only.',
          ),
          style: _caption,
        ),
      ],
    ],
    const Divider(height: 28),
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.lock_outline_rounded, color: muted, size: 16),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            t(
              'Чат руу автоматаар илгээхгүй. POS зурвас, ноорог хадгалахгүй.',
              'No automatic sending. The POS does not save messages or drafts.',
            ),
            style: _caption,
          ),
        ),
      ],
    ),
  ]);

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TopBar(
          title: t('Сошиал хариу', 'Social replies'),
          subtitle: t(
            'Facebook Messenger болон Instagram чатын туслах',
            'Facebook Messenger and Instagram chat assistant',
          ),
          trailing: _modelControl(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('messenger-open'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: inbox ? green : panelColor,
                  foregroundColor: inbox ? Colors.white : green,
                ),
                onPressed: () {
                  if (!inbox) _switch(null, facebook: true);
                },
                icon: const Icon(Icons.facebook, size: 19),
                label: Text(t('Facebook чат', 'Facebook inbox')),
              ),
              _setupAiButton(),
              OutlinedButton.icon(
                key: const ValueKey('photo-settings'),
                onPressed: _photoStore == null || busy ? null : _photoSettings,
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: Text(t('Зургийн сан ба AI', 'Photo learning & AI')),
              ),
              for (final examples in [false, true])
                OutlinedButton.icon(
                  key: ValueKey(examples ? 'social-samples' : 'social-live'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: !inbox && demo == examples
                        ? _rail
                        : panelColor,
                    foregroundColor: !inbox && demo == examples
                        ? Colors.white
                        : muted,
                  ),
                  onPressed: () => !inbox && demo == examples
                      ? null
                      : _switch(examples ? 0 : null),
                  icon: Icon(
                    examples ? Icons.science_outlined : Icons.inbox_outlined,
                    size: 17,
                  ),
                  label: Text(
                    examples
                        ? t('Жишээ чат · 6', 'Sample chats · 6')
                        : t('Шинэ зурвас', 'New message'),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(18),
          child: inbox
              ? _FacebookInbox(key: inboxKey, editor: this)
              : LayoutBuilder(
                  builder: (context, box) {
                    final left = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _inquiry(),
                        if (result case final match?) ...[
                          const SizedBox(height: 14),
                          _evidence(match),
                        ],
                      ],
                    );
                    if (box.maxWidth < 745)
                      return Column(
                        children: [left, const SizedBox(height: 14), _reply()],
                      );
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 47, child: left),
                        const SizedBox(width: 16),
                        Expanded(flex: 53, child: _reply()),
                      ],
                    );
                  },
                ),
        ),
      ],
    ),
  );
}
