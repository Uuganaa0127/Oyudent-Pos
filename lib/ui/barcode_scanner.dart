part of '../main.dart';

Future<String?> _readBarcode(
  BuildContext context, {
  bool mn = true,
  bool serial = false,
}) => showDialog<String>(
  context: context,
  builder: (_) => _ScannerDialog(mn: mn, serial: serial),
);

/// All barcode fields go through one native capture path. File imports and
/// social photo recognition remain separate operations.
class _ScanButton extends StatelessWidget {
  const _ScanButton({
    super.key,
    required this.onCode,
    this.serial = false,
    this.mn = true,
  });
  final ValueChanged<String>? onCode;
  final bool serial, mn;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: serial
        ? 'Серийн дугаар уншуулах'
        : mn
        ? 'QR, баркод уншуулах'
        : 'Scan QR or barcode',
    icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
    color: green,
    onPressed: onCode == null
        ? null
        : () async {
            final code = await _readBarcode(context, mn: mn, serial: serial);
            if (code == null || !context.mounted) return;
            if (_previewScan(code)) {
              await _showScanText(context, code, mn: mn);
              return;
            }
            onCode!(code);
          },
  );
}

// Shelf labels identify a storage location, never a product. Show non-item
// codes locally, without following a URL or inserting it in a serial field.
bool _shelfScan(String code) => code.toUpperCase().startsWith('OYSH1-');

bool _previewScan(String code) =>
    _shelfScan(code) ||
    code.length > 256 ||
    RegExp(r'[\x00-\x1f\x7f]').hasMatch(code) ||
    RegExp(
      r'^(?:[a-z][a-z0-9+.-]*://|www\.|WIFI:|mailto:|tel:|data:|BEGIN:|\{|\[)',
      caseSensitive: false,
    ).hasMatch(code);

Future<void> _showScanText(
  BuildContext context,
  String code, {
  required bool mn,
}) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    key: const ValueKey('scan-text'),
    title: Text(mn ? 'QR код уншигдлаа' : 'QR code read'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _shelfScan(code)
                ? (mn
                      ? 'Энэ нь тавиурын QR код байна. Барааны шошгыг уншуулна уу.'
                      : 'This is a shelf QR. Scan the product label instead.')
                : (mn
                      ? 'Доорх мэдээллийг зөвхөн энэ төхөөрөмж дээр харуулж байна.'
                      : 'The contents are shown only on this device.'),
          ),
          const SizedBox(height: 12),
          SelectableText(code, style: const TextStyle(color: ink)),
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(ctx),
        child: Text(mn ? 'Хаах' : 'Close'),
      ),
    ],
  ),
);

class _ScannerDialog extends StatefulWidget {
  const _ScannerDialog({required this.mn, required this.serial});
  final bool mn, serial;

  @override
  State<_ScannerDialog> createState() => _ScannerDialogState();
}

class _ScannerDialogState extends State<_ScannerDialog>
    with WidgetsBindingObserver {
  final _input = TextEditingController();
  late final _focus = FocusNode(
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          (event.logicalKey == LogicalKeyboardKey.tab ||
              event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
          _input.text.trim().isNotEmpty) {
        _submit(_input.text);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
  );
  ScanDevices _devices = const ScanDevices({}, []);
  ScanCamera? _camera;
  ui.Image? _image;
  String? _warning, _fieldError;
  int _generation = 0;
  bool _checking = true, _done = false, _qrOnly = false;
  int _modeRevision = 0;

  void _changeMode(Set<bool> selection) {
    final next = selection.single;
    if (_qrOnly == next) return;
    setState(() {
      _qrOnly = next;
      _modeRevision++;
      _fieldError = null;
    });
    // A named reader can be a 1D laser. QR mode makes the camera
    // immediately usable even when that reader is still plugged in.
    if (_qrOnly && _camera == null && _devices.cameras.isNotEmpty) {
      _start(_devices.cameras.keys.first);
    }
    _focus.requestFocus();
  }

  String t(String mn, String en) => widget.mn ? mn : en;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _discover();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Permission prompts can temporarily take focus during startup.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        (state == AppLifecycleState.inactive && _image != null)) {
      _stop();
      if (mounted) setState(() => _checking = false);
    }
  }

  void _stop() {
    _generation++;
    final camera = _camera;
    _camera = null;
    if (camera != null) unawaited(camera.stop());
    _image?.dispose();
    _image = null;
  }

  @override
  void dispose() {
    _done = true;
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _discover({bool useCamera = false}) async {
    _stop();
    final generation = _generation;
    setState(() {
      _checking = true;
      _warning = null;
    });
    try {
      final devices = await ScanDevices.discover();
      if (generation != _generation) return;
      setState(() {
        _devices = devices;
        _checking = false;
      });
      if (devices.cameras.isNotEmpty &&
          (useCamera ||
              ((_qrOnly || devices.readers.isEmpty) && _input.text.isEmpty))) {
        _start(devices.cameras.keys.first);
      }
    } catch (error) {
      if (generation == _generation) _fail(error);
    }
  }

  void _fail(Object error) {
    _stop();
    setState(() {
      _checking = false;
      _warning = switch (error) {
        PlatformException(code: 'permission') => t(
          'Камерын эрх хаалттай. Төхөөрөмжийн нууцлалын тохиргооноос камерт хандах эрхийг зөвшөөрнө үү.',
          'Allow camera access in your computer’s privacy settings, then retry.',
        ),
        PlatformException(code: 'busy') => t(
          'Камерыг өөр программ ашиглаж байна.',
          'The camera is busy. Close the other camera app.',
        ),
        PlatformException(code: 'disconnected') => t(
          'Камерын холболт тасарлаа.',
          'The camera disconnected.',
        ),
        _ => t(
          'Камерыг нээж чадсангүй. Холболт болон камерын эрхийг шалгана уу.',
          'Camera unavailable. Check the connection and camera permissions.',
        ),
      };
    });
    _focus.requestFocus();
  }

  Future<void> _start(String id) async {
    _stop();
    final camera = ScanCamera(id);
    setState(() {
      _warning = null;
      _camera = camera;
    });
    _focus.requestFocus();
    try {
      await camera.start();
      String? last;
      int? lastMode;
      final sinceMatch = Stopwatch()..start();
      final waiting = Stopwatch()..start();
      while (_camera == camera) {
        final frame = await camera.frame();
        if (_camera != camera) return;
        if (frame == null) {
          if (waiting.elapsed > const Duration(seconds: 6)) {
            throw PlatformException(code: 'disconnected');
          }
        } else {
          waiting.reset();
          final image = await frame.preview();
          if (_camera != camera) {
            image.dispose();
            return;
          }
          setState(() {
            _image?.dispose();
            _image = image;
          });
          // At most one decode in flight. Require agreement on two distinct
          // frames, then stop capture before handing a single result to POS.
          final mode = _modeRevision;
          final code = await frame.decode(qrOnly: _qrOnly);
          if (_camera != camera) return;
          if (mode != _modeRevision) continue;
          // A moving QR may briefly fall out of focus between good frames.
          if (code != null &&
              code == last &&
              lastMode == mode &&
              sinceMatch.elapsedMilliseconds < 1400 &&
              _input.text.isEmpty &&
              ModalRoute.isCurrentOf(context) == true) {
            _submit(code);
            return;
          }
          if (code != null) {
            last = code;
            lastMode = mode;
            sinceMatch.reset();
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    } catch (error) {
      if (_camera == camera) _fail(error);
    }
  }

  void _submit(String text) {
    final code = text.trim();
    if (_done || code.isEmpty || ModalRoute.isCurrentOf(context) != true)
      return;
    if (code.length > 8192) {
      _stop();
      setState(
        () => _fieldError = t('Код хэт урт байна.', 'This code is too long.'),
      );
      return;
    }
    _done = true;
    _stop();
    Navigator.of(context).pop(code);
  }

  Widget _preview() {
    final h = MediaQuery.sizeOf(context).height;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: ColoredBox(
        color: const Color(0xff101e31),
        child: SizedBox(
          height: (h * .36).clamp(128.0, 300.0),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_image != null) ...[
                RawImage(image: _image, fit: BoxFit.contain),
                if (_qrOnly)
                  Center(
                    child: FractionallySizedBox(
                      heightFactor: .82,
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: DecoratedBox(
                          key: const ValueKey('scan-qr-guide'),
                          decoration: BoxDecoration(
                            border: Border.all(color: _mint, width: 2),
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Center(
                    child: FractionallySizedBox(
                      widthFactor: .78,
                      child: Container(height: 2, color: _mint),
                    ),
                  ),
              ] else
                const Center(child: CircularProgressIndicator(color: _mint)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cameras = _devices.cameras;
    final readers = _devices.readers;
    final active = _camera?.id;
    return PopScope<String>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _done = true;
          _stop();
        }
      },
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        scrollable: true,
        title: Row(
          children: [
            const Icon(Icons.qr_code_scanner_rounded, color: green),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.serial
                    ? t('Серийн дугаар уншуулах', 'Scan serial number')
                    : t('QR, баркод уншуулах', 'Scan QR or barcode'),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 19,
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('scan-cancel'),
              tooltip: t('Хаах', 'Close'),
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        content: SizedBox(
          width: 530,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _checking
                          ? t('Төхөөрөмж шалгаж байна…', 'Checking devices…')
                          : active != null
                          ? cameras[active]!
                          : readers.isNotEmpty
                          ? readers.join(' · ')
                          : cameras.isEmpty
                          ? t(
                              'USB эсвэл Bluetooth уншигч',
                              'USB or Bluetooth reader',
                            )
                          : t('QR / баркод уншигч', 'QR / barcode reader'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                  if (active != null && cameras.length > 1)
                    IconButton(
                      key: const ValueKey('scan-switch'),
                      tooltip: t('Камер солих', 'Switch camera'),
                      icon: const Icon(Icons.cameraswitch_outlined),
                      onPressed: () {
                        final ids = cameras.keys.toList();
                        _start(ids[(ids.indexOf(active) + 1) % ids.length]);
                      },
                    ),
                  IconButton(
                    key: const ValueKey('scan-refresh'),
                    tooltip: t('Төхөөрөмж дахин шалгах', 'Check devices again'),
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: _checking
                        ? null
                        : () {
                            _focus.requestFocus();
                            _discover();
                          },
                  ),
                ],
              ),
              if (!_checking) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (active == null)
                      OutlinedButton.icon(
                        key: const ValueKey('scan-use-camera'),
                        icon: const Icon(Icons.videocam_outlined, color: green),
                        label: Text(t('Камер ашиглах', 'Use camera')),
                        onPressed: () {
                          _focus.requestFocus();
                          if (cameras.isEmpty) {
                            _discover(useCamera: true);
                          } else {
                            _start(cameras.keys.first);
                          }
                        },
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('scan-stop-camera'),
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: Text(
                        t('USB / Bluetooth уншигч', 'USB / Bluetooth'),
                      ),
                      onPressed: () {
                        setState(() {
                          _stop();
                          _warning = null;
                        });
                        _focus.requestFocus();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              if (cameras.isNotEmpty && !_checking) ...[
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      icon: const Icon(
                        Icons.center_focus_strong_rounded,
                        size: 17,
                      ),
                      label: Text(t('Авто', 'Auto')),
                    ),
                    const ButtonSegment(
                      value: true,
                      icon: Icon(Icons.qr_code_2_rounded, size: 18),
                      label: Text('QR', key: ValueKey('scan-qr-mode')),
                    ),
                  ],
                  selected: {_qrOnly},
                  onSelectionChanged: _changeMode,
                ),
                const SizedBox(height: 10),
              ],
              if (_checking) const LinearProgressIndicator(),
              if (active != null) ...[_preview(), const SizedBox(height: 10)],
              Text(
                _warning ??
                    (active != null
                        ? _qrOnly
                              ? t(
                                  'QR кодыг хүрээ дотор бүтнээр нь багтааж, хөдөлгөөнгүй барина уу.',
                                  'Fit the entire QR code inside the square and hold it still.',
                                )
                              : t(
                                  'QR эсвэл баркодыг голд нь тогтоож барина уу.',
                                  'Hold the QR code or barcode still in the center.',
                                )
                        : cameras.isEmpty
                        ? t(
                            'Камер олдсонгүй. Уншигчаар уншуулах эсвэл кодыг гараар оруулна уу.',
                            'No camera found. Scan with a reader or enter a code.',
                          )
                        : t(
                            'Уншигчаа гарын горимд тохируулаад Enter эсвэл Tab төгсгөл сонгоно уу.',
                            'Use keyboard mode with an Enter or Tab suffix, or choose the camera.',
                          )),
                style: TextStyle(
                  color: _warning == null ? muted : warningInk,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 18),
              TextField(
                key: const ValueKey('scan-input'),
                controller: _input,
                focusNode: _focus,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                onEditingComplete: () {},
                onSubmitted: _submit,
                onChanged: (text) {
                  if (_fieldError != null) setState(() => _fieldError = null);
                },
                decoration: InputDecoration(
                  labelText: widget.serial
                      ? t('Серийн дугаар', 'Serial number')
                      : t('QR, баркод эсвэл REF', 'QR, barcode or REF'),
                  errorText: _fieldError,
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.keyboard_outlined),
                  suffixIcon: IconButton(
                    key: const ValueKey('scan-submit'),
                    tooltip: t('Код ашиглах', 'Use code'),
                    icon: const Icon(Icons.arrow_forward_rounded, color: green),
                    onPressed: () => _submit(_input.text),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
