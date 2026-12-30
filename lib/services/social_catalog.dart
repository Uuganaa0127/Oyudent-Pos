/// The caller supplies only sellable inventory from the selected branch.
/// Aliases are separated by pipes. A comparison group is an explicit,
/// narrow set of products suitable for comparison, never a whole category.
class SocialItem {
  const SocialItem({
    required this.name,
    required this.sku,
    required this.stock,
    required this.price,
    this.photoKey = '',
    this.imageUrl,
    this.barcodes = const [],
    this.scanLabels = const [],
    this.variant = '',
    this.barcode = '',
    this.category = '',
    this.aliases = '',
    this.comparisonGroup = '',
  });

  final String name, sku, variant, barcode, category, aliases, comparisonGroup;
  // For local photo matching only. Never include these in AI prompts.
  final String photoKey;
  final String? imageUrl;
  final List<String> barcodes;
  // Exact scanner lookup in the manual photo review only. Lot codes are
  // private inventory data and must stay out of aliases and replies.
  final List<String> scanLabels;
  final num stock;
  final int price;

  String get label => variant.trim().isEmpty ? name : '$name ($variant)';
}

class SocialMatch {
  const SocialMatch({
    required this.status,
    required this.draft,
    required this.quantity,
    this.requested,
    this.alternatives = const [],
  });

  final SocialItem? requested;
  final List<SocialItem> alternatives;
  final String draft, status;
  final int quantity;
}

const _synonyms = {
  'нитрил': 'nitrile',
  'nitril': 'nitrile',
  'beelii': 'gloves',
  'бээлий': 'gloves',
  'glove': 'gloves',
  'латекс': 'latex',
  'винил': 'vinyl',
  'урсамтгай': 'flowable',
  'ursamtgai': 'flowable',
  'композит': 'composite',
  'дээд': 'upper',
  'доод': 'lower',
  'новафлоу': 'novaflow',
  'филтек': 'filtek',
  'филтэк': 'filtek',
  'эстелайт': 'estelite',
  'эстелит': 'estelite',
  'тропикалгин': 'tropicalgin',
  'тропикальгин': 'tropicalgin',
  'м': 'm',
  'л': 'l',
  'хл': 'xl',
  'small': 's',
  'medium': 'm',
  'large': 'l',
  'улаан': 'red',
  'цэнхэр': 'blue',
  'ногоон': 'green',
  'шар': 'yellow',
  'цагаан': 'white',
  'хар': 'black',
};

const _specs = {
  'xxs',
  'xs',
  's',
  'm',
  'l',
  'xl',
  'xxl',
  'xxxl',
  'upper',
  'lower',
  'nitrile',
  'latex',
  'vinyl',
  'flowable',
  'red',
  'blue',
  'green',
  'yellow',
  'white',
  'black',
};

final _shade = RegExp(r'(?<![a-zа-яёөү0-9])([авсд])\s*(?=\d)');
final _separators = RegExp(r'(?<!\d)\.|\.(?!\d)|[^a-zа-яёөү0-9.]+');
final _measurement = RegExp(
  r'(?<!\S)(\d+(?:\.\d+)?)\s*(грамм|гр|г|мг|кг|мм|см|мл|mg|kg|g|mm|cm|ml|pcs)(?= |$)',
);

String _clean(String value) {
  final cleaned = value
      .toLowerCase()
      .replaceAll(',', '.')
      .replaceAllMapped(
        _shade,
        (m) => const {'а': 'a', 'в': 'b', 'с': 'c', 'д': 'd'}[m[1]]!,
      )
      .replaceAll(_separators, ' ')
      .trim()
      .replaceAllMapped(_measurement, (m) {
        final unit =
            const {
              'грамм': 'g',
              'гр': 'g',
              'г': 'g',
              'мг': 'mg',
              'кг': 'kg',
              'мм': 'mm',
              'см': 'cm',
              'мл': 'ml',
            }[m[2]] ??
            m[2];
        return '${m[1]}$unit';
      });
  return cleaned
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) => _synonyms[w] ?? w)
      .join(' ');
}

final _quantity = RegExp(
  r'(?<!\S)(\d+(?:\.\d+)?)\s*(?:хайрцаг|ширхэг|сав|уут|багц|ш|hairtsag|khairtsag|shirhe[gk]|sh|boxes|box|packs?|units?|pieces?|bags?|tubes?|syringes?)(?= |$)',
);
final _digits = RegExp(r'\d');
final _variantTag = RegExp(
  r'^(?:[abcd]\d+(?:\.\d+)?|\d+(?:\.\d+)?(?:mg|kg|g|mm|cm|ml|pcs))$',
);
bool _isVariant(String word) =>
    _specs.contains(word) || _variantTag.hasMatch(word);

String _withoutCount(String raw) =>
    raw.replaceAll(_quantity, '').replaceAll(RegExp(' +'), ' ').trim();

bool _english(String text) {
  final lower = text.toLowerCase();
  return !RegExp(r'[а-яёөү]|\b(bnu|baina|bga|beelii|une|hed|uu|bna|ymar)\b')
          .hasMatch(lower) &&
      RegExp(
        r'\b(hi|hello|have|need|want|stock|available|price|prices|much|how|any|please|can|cost|is|could|do|looking)\b',
      ).hasMatch(lower);
}

bool _typo(String name, String word) {
  if (name.length < 6 ||
      word.length != name.length ||
      _digits.hasMatch(name) ||
      _digits.hasMatch(word))
    return false;
  var differences = 0;
  for (var i = 0; i < name.length; i++) {
    if (word[i] != name[i] && ++differences > 1) return false;
  }
  return differences == 1;
}

typedef _Hit = ({SocialItem item, int rank, bool fits});

// Partial matches can help the model read a question. They never authorize
// a price. A hint can resolve a unique one-letter typo, never a variant.
Iterable<_Hit> _search(String query, List<SocialItem> items) sync* {
  if (query.isEmpty) return;
  final words = query.split(' ').toSet()..remove('');
  final specs = words
      .where((s) => _specs.contains(s) || _digits.hasMatch(s))
      .toSet();
  bool phrase(String text) => text.isNotEmpty && ' $query '.contains(' $text ');
  for (final item in items) {
    final name = _clean(item.name);
    if (name.isEmpty) continue;
    final code = [
      _clean(item.sku),
      _clean(item.barcode),
    ].where((s) => (s.length >= 3 || s == query) && phrase(s)).firstOrNull;
    final terms = [
      name,
      if (item.aliases.isNotEmpty) ...item.aliases.split('|').map(_clean),
    ];
    final labelWords = terms
        .expand((s) => s.split(' '))
        .where((w) => w.length >= 3);
    final rank = code != null
        ? 4
        : terms.any((s) => (s.length >= 3 || s == query) && phrase(s))
        ? 3
        : labelWords.any(words.contains)
        ? 2
        : terms.any((s) => words.any((word) => _typo(s, word)))
        ? 1
        : 0;
    if (rank == 0) continue;
    // A translated name or reference code can include a model number.
    // Its shade, pack size and material still need independent confirmation.
    final features = {
      ...name.split(' '),
      ..._clean(item.variant).split(' '),
      ...?code?.split(' '),
      for (final alias in terms.skip(1).where(phrase))
        ...alias.split(' ').where((s) => !_isVariant(s)),
    };
    yield (item: item, rank: rank, fits: features.containsAll(specs));
  }
}

List<SocialItem> shortlistSocial(
  String message,
  List<SocialItem> items, {
  int limit = 12,
}) {
  if (limit <= 0) return const [];
  final query = _withoutCount(_clean(message));
  final hits = _search(query, items).toList()
    ..sort((a, b) {
      if (a.fits != b.fits) return a.fits ? -1 : 1;
      return b.rank.compareTo(a.rank);
    });
  return hits.take(limit).map((hit) => hit.item).toList();
}

String _unitPrice(int price, bool en) {
  if (price <= 0) return '';
  final money = price.toString().replaceAllMapped(
    RegExp(r'\d(?=(?:\d{3})+$)'),
    (m) => '${m[0]},',
  );
  return en ? ' $money ₮ each.' : ' Нэг бүрийн үнэ $money ₮.';
}

SocialMatch matchSocial(
  String message,
  List<SocialItem> items, {
  String? suggestedSku,
  String? intent,
}) => _draftSocial(message, items, suggestedSku: suggestedSku, intent: intent);

SocialMatch confirmedPhotoReply(
  SocialItem item,
  String caption, {
  required bool english,
}) => _draftSocial(caption, [item], selected: item, defaultEnglish: english);

SocialMatch _draftSocial(
  String message,
  List<SocialItem> items, {
  String? suggestedSku,
  String? intent,
  SocialItem? selected,
  bool defaultEnglish = false,
}) {
  final en = message.trim().isEmpty ? defaultEnglish : _english(message);
  final raw = _clean(message);
  final counts = _quantity.allMatches(raw).toList();
  final count = counts.isEmpty ? 1 : int.tryParse(counts.first[1]!) ?? 0;
  if (counts.length > 1 ||
      count < 1 ||
      count > 999999 ||
      RegExp(r'(?:^|\s)[-−]\s*\d').hasMatch(message)) {
    return SocialMatch(
      status: 'clarify',
      quantity: 1,
      draft: en
          ? 'Hello! How many units of each product do you need?'
          : 'Сайн байна уу? Бараа тус бүрээс хэдэн ширхэг хэрэгтэй вэ?',
    );
  }

  if (RegExp(
    r'%|discount|хямдрал|хөнгөлөлт|hongololt|hyamdral',
    caseSensitive: false,
  ).hasMatch(message)) {
    return SocialMatch(
      status: 'clarify',
      quantity: count,
      draft: en
          ? 'Hello! We can check whether a discount applies. Could you confirm the product code and quantity?'
          : 'Сайн байна уу? Хөнгөлөлт үзүүлэх боломжтой эсэхийг шалгая. Барааны код, тоо ширхгийг баталгаажуулж өгнө үү.',
    );
  }
  if (selected != null) return _stockReply(selected, items, count, en, intent);
  final query = _withoutCount(raw);
  final hits = _search(query, items).toList();
  final coded = hits.any((h) => h.rank == 4);
  final exact = hits.where((h) => h.rank >= (coded ? 4 : 3)).toList();
  final matches = exact.where((h) => h.fits).toList();
  if (exact.isEmpty &&
      hits.length == 1 &&
      hits.single.rank == 1 &&
      hits.single.fits &&
      hits.single.item.sku.trim().isNotEmpty &&
      hits.single.item.sku == suggestedSku &&
      items.where((p) => p.sku == suggestedSku).length == 1) {
    matches.add(hits.single);
  }
  final names = hits
      .where((h) => h.rank >= 3)
      .map(
        (h) =>
            _clean(h.item.name)
                .split(' ')
                .where((word) => !_isVariant(word))
                .join(' '),
      )
      .toSet();
  if (matches.length != 1 || names.length > 1) {
    final variant = hits.isNotEmpty;
    return SocialMatch(
      status: 'clarify',
      quantity: count,
      draft: variant
          ? (en
                ? 'Hello! Could you confirm the product code, shade or size?'
                : 'Сайн байна уу? Барааны код, өнгө эсвэл хэмжээг тодруулж өгнө үү.')
          : (en
                ? 'Hello! Could you send the product name, model or a photo of the label so we can check availability?'
                : 'Сайн байна уу? Барааны нэр, загвар эсвэл шошгоны зургийг явуулна уу. Үлдэгдлийг шалгаад хариу өгье.'),
    );
  }
  return _stockReply(matches.single.item, items, count, en, intent);
}

SocialMatch _stockReply(
  SocialItem item,
  List<SocialItem> items,
  int count,
  bool en,
  String? intent,
) {
  final stock = item.stock.isFinite && item.stock > 0 ? item.stock : 0;
  final status = stock >= count
      ? 'available'
      : stock > 0
      ? 'short'
      : 'unavailable';
  final label = item.label;
  final price = _unitPrice(item.price, en);
  final intro = switch (status) {
    'available' =>
      en
          ? 'Hello! $label is available. We have $stock in stock.$price'
          : 'Сайн байна уу? $label бэлэн байна. Үлдэгдэл $stock ширхэг.$price',
    'short' =>
      en
          ? 'Hello! We only have $stock of the $count requested for $label.$price'
          : 'Сайн байна уу? $label бүтээгдэхүүнээс одоогоор $stock ширхэг байна. Таны хүссэн $count ширхэгт хүрэлцэхгүй байна.$price',
    _ =>
      en
          ? 'Hello! $label is currently out of stock.'
          : 'Сайн байна уу? $label одоогоор дууссан байна.',
  };
  final showOptions = status != 'available' || intent == 'alternative';
  final options = <SocialItem>[];
  if (showOptions &&
      item.comparisonGroup.trim().isNotEmpty &&
      item.variant.trim().isNotEmpty) {
    final variant = _clean(item.variant);
    Set<String> tags(SocialItem p) =>
        _clean(p.label)
            .split(' ')
            .where((s) => _isVariant(s) && s != 'flowable' && s != 'nitrile')
            .toSet();
    final requiredTags = tags(item);
    for (final option in items) {
      if (option.sku.trim().isEmpty ||
          option.sku == item.sku ||
          option.comparisonGroup != item.comparisonGroup ||
          !option.stock.isFinite ||
          option.stock < count ||
          _clean(option.variant) != variant ||
          _clean(option.name) == _clean(item.name) ||
          options.any((p) => p.sku == option.sku))
        continue;
      final alternativeTags = tags(option);
      if (alternativeTags.length != requiredTags.length ||
          !alternativeTags.containsAll(requiredTags))
        continue;
      options.add(option);
      if (options.length == 3) break;
    }
  }
  final draft = StringBuffer(intro);
  if (options.isNotEmpty) {
    draft.write(
      en
          ? '\nOther options in stock for comparison'
          : '\nХарьцуулж үзэх боломжтой бусад сонголтууд',
    );
    for (final option in options) {
      draft.write('\n• ${option.label}${_unitPrice(option.price, en)}');
    }
    draft.write(
      en
          ? '\nWould you like to compare their specifications?'
          : '\nДэлгэрэнгүй мэдээллийг нь явуулах уу?',
    );
  } else if (status != 'available') {
    draft.write(
      en
          ? ' Would you like us to check when more will arrive?'
          : ' Дараагийн бараа хэзээ ирэхийг шалгаад хэлэх үү?',
    );
  } else if (intent == 'details') {
    draft.write(
      en
          ? ' Which details would you like us to check?'
          : ' Ямар мэдээлэл шалгаж өгөх вэ?',
    );
  }
  return SocialMatch(
    requested: item,
    status: status,
    draft: draft.toString(),
    quantity: count,
    alternatives: options,
  );
}
