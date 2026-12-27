part of '../main.dart';

/// Count the same product cards that checkout displays, never lots or variants.
/// A category remains accessible when the current barcode search has no hits.
class _SaleCatalog {
  static const all = 'Бүх бараа';
  final String selected;
  final visible = <_ProductGroup>[];
  final counts = <String, int>{all: 0};
  final Map<String, String> labels;

  _SaleCatalog({
    required List<MapEntry<String, String>> options,
    required List<_ProductGroup> groups,
    required String query,
    required this.selected,
  }) : labels = {all: all, ...Map.fromEntries(options)} {
    final byName = {
      for (final entry in labels.entries)
        entry.value.trim().toLowerCase(): entry.key,
    };
    final search = query.trim().toLowerCase();
    for (final group in groups) {
      final p = group.product;
      final name = p.categoryName.trim();
      final code = p.categoryCode;
      // Some stock responses carry only the category name, even when the
      // directory supplies codes. Retain new categories missing there too.
      final id = code.isNotEmpty ? code : byName[name.toLowerCase()] ?? name;
      if (id != all) {
        labels.putIfAbsent(id, () => name.isEmpty ? id : name);
        counts.putIfAbsent(id, () => 0);
      }
      if (search.isNotEmpty && !group.matches(search)) continue;
      counts[all] = counts[all]! + 1;
      if (id != all) counts[id] = counts[id]! + 1;
      if (selected == all || selected == id) visible.add(group);
    }
    labels.removeWhere((id, _) => !counts.containsKey(id));
    // Show "Uncategorized" only when it narrows down the branch inventory.
    if (labels.length == 2) labels.remove('');
  }
}

class _SaleCategories extends StatelessWidget {
  const _SaleCategories({
    required this.catalog,
    required this.translate,
    required this.onChanged,
  });

  final _SaleCatalog catalog;
  final String Function(String, String) translate;
  final ValueChanged<String> onChanged;

  String label(String id) => switch (id) {
    _SaleCatalog.all => translate('Бүх бараа', 'All items'),
    '' => translate('Ангилалгүй', 'Uncategorized'),
    _ => catalog.labels[id] ?? id,
  };

  String count(String id) {
    final n = catalog.counts[id] ?? 0;
    return translate('$n бараа', n == 1 ? '1 product' : '$n products');
  }

  Widget _option(BuildContext context, String id) {
    final active = id == catalog.selected;
    final showCode = id.isNotEmpty && id != _SaleCatalog.all && id != label(id);
    return ListTile(
      selected: active,
      selectedTileColor: activeSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Text(label(id)),
      subtitle: showCode ? Text(id) : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(count(id)),
          if (active) const Icon(Icons.check_rounded, color: green),
        ],
      ),
      onTap: () => Navigator.pop(context, id),
    );
  }

  Future<void> browse(BuildContext context) async {
    var query = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final ids = catalog.labels.keys
              .where(
                (id) =>
                    label(id).toLowerCase().contains(query) ||
                    id.toLowerCase().contains(query),
              )
              .toList();
          return AlertDialog(
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    translate('Барааны ангилал', 'Product categories'),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: translate('Хаах', 'Close'),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            insetPadding: const EdgeInsets.all(16),
            content: SizedBox(
              width: 460,
              height: 410,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: translate(
                        'Ангиллын нэр эсвэл код',
                        'Category name or code',
                      ),
                      prefixIcon: const Icon(Icons.search),
                    ),
                    onChanged: (s) =>
                        update(() => query = s.trim().toLowerCase()),
                    onSubmitted: (s) {
                      if (ids.isEmpty) return;
                      final match = ids.firstWhere(
                        (id) =>
                            id.toLowerCase() == query ||
                            label(id).toLowerCase() == query,
                        orElse: () => ids.first,
                      );
                      Navigator.pop(context, match);
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ids.isEmpty
                        ? Center(
                            child: Text(
                              translate(
                                'Ангилал олдсонгүй',
                                'No matching category',
                              ),
                            ),
                          )
                        : ListView.builder(
                            key: ValueKey(query),
                            itemCount: ids.length,
                            itemBuilder: (context, i) =>
                                _option(context, ids[i]),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (context.mounted && result != null) onChanged(result);
  }

  Widget _badge(String id, bool active) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    constraints: BoxConstraints(maxWidth: active ? 100 : 48),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(5),
      color: active ? Colors.white.withValues(alpha: .18) : deepSpaceMid,
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        active ? count(id) : '${catalog.counts[id]}',
        style: TextStyle(
          color: active ? Colors.white : muted,
          fontSize: 12,
          fontFeatures: _figures,
        ),
      ),
    ),
  );

  Widget _tab(String id) {
    final active = id == catalog.selected;
    final clear = active && id != _SaleCatalog.all;
    final radius = BorderRadius.circular(9);
    return Flexible(
      flex: active ? 14 : 10,
      child: Semantics(
        selected: active,
        button: true,
        child: Tooltip(
          message: clear
              ? translate(
                  '${label(id)} · Шүүлтүүр арилгах',
                  '${label(id)} · Clear filter',
                )
              : label(id),
          child: Material(
            color: active ? green : panelColor,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: active ? green : lineColor),
            ),
            child: InkWell(
              borderRadius: radius,
              onTap: () => onChanged(clear ? _SaleCatalog.all : id),
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (active) ...[
                      Icon(
                        clear ? Icons.close_rounded : Icons.apps_rounded,
                        size: 17,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        label(id),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? Colors.white : ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    _badge(id, active),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Keep the selection and a one-tap reset in view at any register width.
      final wide = constraints.maxWidth >= 620;
      final room = constraints.maxWidth - (wide ? 124 : 52);
      final slots = math.max<int>(1, 1 + ((room - 197) / 145).floor());
      final quick = catalog.labels.keys.take(slots).toList();
      if (!quick.contains(catalog.selected)) quick.last = catalog.selected;
      final title = translate('Ангилал сонгох', 'Select category');
      return Row(
        children: [
          Expanded(
            child: Row(
              children: [
                for (final id in quick) ...[
                  if (id != quick.first) const SizedBox(width: 6),
                  _tab(id),
                ],
              ],
            ),
          ),
          if (catalog.labels.length > 1)
            if (wide)
              Tooltip(
                message: title,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () => browse(context),
                  icon: const Icon(Icons.manage_search_rounded, size: 20),
                  label: Text(translate('Ангилал', 'Browse')),
                ),
              )
            else
              IconButton(
                onPressed: () => browse(context),
                tooltip: title,
                icon: const Icon(Icons.manage_search_rounded, color: green),
              ),
        ],
      );
    },
  );
}
