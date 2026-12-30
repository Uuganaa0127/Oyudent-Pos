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
        ? 'Баркод уншуулах'
        : 'Scan barcode',
    icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
    color: green,
    onPressed: onCode == null
        ? null
        : () async {
            final code = await _readBarcode(context, mn: mn, serial: serial);
            if (code != null && context.mounted) onCode!(code);
          },
  );
}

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
          event.logicalKey == LogicalKeyboardKey.tab &&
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
  bool _checking = true, _done = false;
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

  Future<void> _discover() async {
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
      if (devices.readers.isEmpty &&
          devices.cameras.isNotEmpty &&
          _input.text.isEmpty) {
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
          final code = await frame.decode();
          if (_camera != camera) return;
          if (code != null &&
              code == last &&
              _input.text.isEmpty &&
              ModalRoute.isCurrentOf(context) == true) {
            _submit(code);
            return;
          }
          last = code;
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
    if (code.length > 256 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(code)) {
      _stop();
      setState(
        () => _fieldError = t(
          'Кодын хэлбэр буруу байна.',
          'Invalid code format.',
        ),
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
                    : t('Баркод уншуулах', 'Scan barcode'),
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
                          : t('Баркод уншигч', 'Barcode reader'),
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
                  if (active == null && cameras.isNotEmpty)
                    IconButton(
                      key: const ValueKey('scan-use-camera'),
                      tooltip: t('Камер ашиглах', 'Use camera'),
                      icon: const Icon(Icons.videocam_outlined, color: green),
                      onPressed: () => _start(cameras.keys.first),
                    ),
                  if (active != null)
                    IconButton(
                      key: const ValueKey('scan-stop-camera'),
                      tooltip: t('Камер унтраах', 'Stop camera'),
                      icon: const Icon(Icons.videocam_off_outlined),
                      onPressed: () {
                        setState(_stop);
                        _focus.requestFocus();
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
              if (_checking) const LinearProgressIndicator(),
              if (active != null) ...[_preview(), const SizedBox(height: 10)],
              Text(
                _warning ??
                    (active != null
                        ? t(
                            'Кодыг зураасны голд хөдөлгөөнгүй барина уу.',
                            'Hold the code still at the center of the line.',
                          )
                        : cameras.isEmpty && readers.isEmpty
                        ? t(
                            'Камер олдсонгүй. Уншигчаар уншуулах эсвэл кодыг гараар оруулна уу.',
                            'No camera found. Scan with a reader or enter a code.',
                          )
                        : t(
                            'Уншигчаар уншуулах эсвэл кодыг гараар оруулна уу.',
                            'Scan with a reader or enter a code.',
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
                      : t('Баркод', 'Barcode'),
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
