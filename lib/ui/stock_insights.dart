part of '../main.dart';

extension _StockContext on _PosShellState {
  Directory? get _imageDirectory => widget.draftDirectory;
  DateTime get _stockClock => widget.reportClock();
}

class _StockPhotoView extends StatefulWidget {
  const _StockPhotoView({
    super.key,
    required this.url,
    required this.offline,
    required this.directory,
    required this.zoom,
  });
  final String url;
  final bool offline, zoom;
  final Directory? directory;

  @override
  State<_StockPhotoView> createState() => _StockPhotoViewState();
}

class _StockPhotoViewState extends State<_StockPhotoView> {
  late final load = StockPhotos.load(
    widget.url,
    offline: widget.offline,
    directory: widget.directory,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: load,
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (data == null) return _ProductImage._placeholder;
      final photo = Image.memory(
        data,
        cacheWidth: 200,
        fit: BoxFit.contain,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, _, _) => _ProductImage._placeholder,
      );
      if (!widget.zoom) return photo;
      return Stack(
        fit: StackFit.expand,
        children: [
          photo,
          Positioned(
            top: 1,
            right: 1,
            child: IconButton(
              tooltip: 'Зураг томруулах',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                backgroundColor: Colors.white.withValues(alpha: .9),
              ),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => Dialog(
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox.square(
                    dimension: 570,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        InteractiveViewer(
                          maxScale: 6,
                          child: Image.memory(
                            data,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) =>
                                _ProductImage._placeholder,
                          ),
                        ),
                        Positioned(
                          top: 6,
                          right: 6,
                          child: IconButton.filledTonal(
                            tooltip: 'Хаах',
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              icon: const Icon(Icons.zoom_in_rounded, size: 18, color: ink),
            ),
          ),
        ],
      );
    },
  );
}

/// Expiry is a printed calendar date, never an instant to shift across time
/// zones. A label specifying only a year and month covers that whole month.
class StockExpiry {
  StockExpiry(DateTime instant) : today = _date(ulaanbaatarClock(instant));
  final DateTime today;

  static DateTime _date(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);
  static final _dates = Expando<DateTime>('stock expiry');

  int? days(Product product, {String? printedDate}) {
    var date = printedDate == null ? _dates[product] : null;
    if (date == null) {
      final printed = printedDate ?? _lotExpiry(product.apiStock);
      if (printed.isEmpty || _normalizedExpiry(printed) == null) return null;
      final parts = printed.split('-').map(int.parse).toList();
      date = parts.length == 2
          ? DateTime.utc(parts[0], parts[1] + 1, 0)
          : DateTime.utc(parts[0], parts[1], parts[2]);
      if (printedDate == null) _dates[product] = date;
    }
    return date.difference(today).inDays;
  }

  static int? window(int? days) => switch (days) {
    null => null,
    < 0 => 0,
    <= 30 => 30,
    <= 60 => 60,
    <= 90 => 90,
    _ => null,
  };

  Product? nearest(Iterable<Product> rows) {
    Product? first;
    var best = 91;
    for (final p in rows) {
      if (p.quantity <= 0) continue;
      final remaining = days(p);
      if (remaining != null && remaining < best) {
        best = remaining;
        first = p;
      }
    }
    return first;
  }

  /// Compare interchangeable lots only. The returned rows are soft hints and
  /// never change order IDs, prices, or what the cashier has selected.
  Set<Product> suggestions(
    Iterable<Product> rows, {
    Map<Product, int> reserved = const {},
  }) {
    final earliest = <(String, String, String), (Product, int)>{};
    for (final p in rows) {
      final row = p.apiStock;
      if (!_hasOrderIds(row) || p.quantity - (reserved[p] ?? 0) < 1) continue;
      final remaining = days(p);
      if (remaining == null || remaining < 0) continue;
      final key = (
        row['branch_id']?.toString() ?? '',
        row['product_id'].toString(),
        row['variant_id'].toString(),
      );
      final best = earliest[key];
      if (best == null || remaining < best.$2) earliest[key] = (p, remaining);
    }
    return earliest.values.map((entry) => entry.$1).toSet();
  }
}

class _ExpiryWarning extends StatelessWidget {
  const _ExpiryWarning(
    this.expiry,
    this.product, {
    this.printedDate,
    this.mn = true,
  });
  final StockExpiry expiry;
  final Product product;
  final String? printedDate;
  final bool mn;

  @override
  Widget build(BuildContext context) {
    final days = expiry.days(product, printedDate: printedDate);
    final window = StockExpiry.window(days);
    if (days == null || window == null) return const SizedBox.shrink();
    final (color, background) = switch (window) {
      90 => (const Color(0xFF255998), const Color(0xFFEAF3FF)),
      60 => (warningInk, warningSurface),
      _ => (errorInk, errorSurface),
    };
    final text = switch (days) {
      < 0 => mn ? 'Хугацаа дууссан' : 'Expired',
      0 => mn ? 'Өнөөдөр дуусна' : 'Expires today',
      _ =>
        mn
            ? '$days хоног үлдсэн'
            : 'Expires in $days ${days == 1 ? "day" : "days"}',
    };
    return Tooltip(
      message: _productSummary([
        if (product.lotNumber.isNotEmpty) 'LOT ${product.lotNumber}',
        printedDate ?? _lotExpiry(product.apiStock),
        if (window > 0) mn ? '$window хоногийн дотор' : 'Within $window days',
      ]),
      child: Container(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(5),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Only public product images are fetched. Cache keys contain neither server
/// paths nor credentials and change when a product receives a new photo.
class StockPhotos {
  static const _maxPhoto = 8 * 1024 * 1024;
  static final _pending = <String, Future<Uint8List?>>{};
  static final _written = <String, int>{};

  static String? url(Product product) {
    final row = product.apiStock;
    // The catalogue list sends image_path. Product details and nested
    // variants send images[].imagePath and mainImage.
    String? from(Map source) {
      for (final value in [
        source['image_path'],
        source['imagePath'],
        source['image_url'],
        source['mainImage'],
        source['main_image'],
        if (source['images'] is List)
          for (final image in (source['images'] as List))
            image is Map ? image['imagePath'] ?? image : image,
      ]) {
        if (value == null) continue;
        try {
          final link = _productImageUrl(value);
          if (PhotoCatalog.allowed(link)) return link;
        } on FormatException {
          continue;
        }
      }
      return null;
    }

    final id = row['variant_id']?.toString();
    if (id != null && id.isNotEmpty) {
      for (final variant in _searchVariants(row['variants'])) {
        if ((variant['id'] ?? variant['variant_id'])?.toString() == id) {
          final link = from(variant);
          if (link != null) return link;
        }
      }
    }
    return PhotoCatalog.allowed(product.imageUrl)
        ? product.imageUrl
        : from(row);
  }

  static Future<Uint8List?> load(
    String url, {
    required bool offline,
    Directory? directory,
  }) async {
    if (!PhotoCatalog.allowed(url)) return null;
    final root = _posFile(
      'product-photos',
      const [],
      directory: directory,
    ).parent;
    final file = File('${root.path}/${photoDigest(url)}.img');
    try {
      if (await file.exists() && await file.length() <= _maxPhoto) {
        final bytes = await file.readAsBytes();
        if (_image(bytes)) return bytes;
      }
    } on FileSystemException {
      // A missing local photo never blocks the register.
    }
    if (offline) return null;
    return _pending.putIfAbsent(
      file.path,
      () => _fetch(url, file).whenComplete(() {
        _pending.remove(file.path);
      }),
    );
  }

  static bool _image(Uint8List data) =>
      data.length >= 12 &&
      ((data[0] == 0xff && data[1] == 0xd8) ||
          (data[0] == 0x89 && data[1] == 0x50) ||
          (String.fromCharCodes(data, 0, 4) == 'RIFF' &&
              String.fromCharCodes(data, 8, 12) == 'WEBP'));

  static Future<Uint8List?> _fetch(String url, File file) async {
    final client = http.Client();
    final timeout = Timer(const Duration(seconds: 10), client.close);
    try {
      final request = http.Request('GET', Uri.parse(url))
        ..followRedirects = false;
      final response = await client.send(request);
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > _maxPhoto) {
        await response.stream.listen(null).cancel();
        return null;
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (data.length + chunk.length > _maxPhoto) return null;
        data.add(chunk);
      }
      final bytes = data.takeBytes();
      if (!_image(bytes)) return null;
      try {
        final root = file.parent;
        await root.create(recursive: true);
        final temporary = File('${file.path}.$pid.tmp');
        await temporary.writeAsBytes(bytes);
        await temporary.rename(file.path);
        // Amortise directory scans rather than one per visible product.
        const batch = 16 * 1024 * 1024;
        final written = (_written[root.path] ?? batch) + bytes.length;
        _written[root.path] = written % batch;
        if (written >= batch) unawaited(_trim(root));
      } on FileSystemException {
        // Still usable online when a machine is out of disk space.
      }
      return bytes;
    } on Exception {
      return null;
    } finally {
      timeout.cancel();
      client.close();
    }
  }

  static Future<void> _trim(Directory root) async {
    try {
      final files = <(File, FileStat)>[];
      await for (final file in root.list(followLinks: false)) {
        if (file is File && file.path.endsWith('.img')) {
          files.add((file, await file.stat()));
        }
      }
      files.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      int bytes = 0;
      for (final (file, stat) in files) {
        bytes += stat.size;
        if (bytes > 192 * 1024 * 1024) await file.delete();
      }
    } on FileSystemException {
      // Best effort housekeeping in the dedicated, rebuildable photo cache.
    }
  }
}
