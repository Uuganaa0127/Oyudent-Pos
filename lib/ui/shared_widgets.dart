part of '../main.dart';

class _GlobalStockWarning extends StatelessWidget {
  final String company, warehouse;
  final int count;
  final VoidCallback onTap;
  const _GlobalStockWarning({
    required this.company,
    required this.warehouse,
    required this.count,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: warningSurface,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
        child: Row(
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              color: warningInk,
              size: 19,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '$company · $warehouse: $count нэр төрлийн барааны үлдэгдэл 5 буюу түүнээс бага байна',
                style: const TextStyle(
                  color: warningInk,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const Text(
              'Харах',
              style: TextStyle(
                color: warningInk,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 5),
            const Icon(Icons.chevron_right, color: warningInk, size: 17),
          ],
        ),
      ),
    ),
  );
}

class _Brand extends StatelessWidget {
  const _Brand({this.label = "POS", this.onDark = false});
  final String label;
  final bool onDark;
  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 37,
          height: 37,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: _mint,
            borderRadius: BorderRadius.circular(11),
          ),
          child: const CustomPaint(painter: _MolarMark()),
        ),
        const SizedBox(width: 9),
        Text(
          'Oyudent',
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -.5,
            color: onDark ? Colors.white : ink,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            color: onDark ? _mint : green,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      color: ink,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    ),
  );
}

class _NavSection extends StatelessWidget {
  const _NavSection(this.label, this.tint);
  final String label;
  final Color tint;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 13, 16, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 1, color: Color(0xFF324664)),
        const SizedBox(height: 11),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: tint,
            letterSpacing: 1.1,
          ),
        ),
      ],
    ),
  );
}

class _NavItem extends StatelessWidget {
  final Color tint;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _NavItem({
    this.tint = _salesTint,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(9, 2, 9, 2),
    child: Material(
      color: selected ? tint.withValues(alpha: .19) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 46,
          child: Row(
            children: [
              Container(
                height: 23,
                width: 3,
                decoration: BoxDecoration(
                  color: selected ? tint : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 10),
              Icon(icon, size: 20, color: tint),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : const Color(0xFFE0E8F0),
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _TopBar extends StatelessWidget {
  final String title, subtitle;
  final Widget? trailing;
  const _TopBar({required this.title, required this.subtitle, this.trailing});
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: panelColor,
      border: Border(bottom: BorderSide(color: lineColor)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final heading = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: ink,
                  fontSize: 23,
                  height: 1.12,
                  letterSpacing: -.7,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                subtitle,
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ],
          );
          if (bounds.maxWidth < 630 && trailing != null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading,
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: trailing!,
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: heading),
              if (trailing != null) trailing!,
            ],
          );
        },
      ),
    ),
  );
}

class _ConnectionPill extends StatelessWidget {
  final bool connected;
  final bool loading;
  final VoidCallback onTap;
  final bool mongolian;
  const _ConnectionPill({
    this.mongolian = true,
    required this.connected,
    required this.loading,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: loading ? null : onTap,
    borderRadius: BorderRadius.circular(20),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: connected ? activeSurface : warningSurface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          if (loading)
            const SizedBox(
              width: 8,
              height: 8,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            )
          else
            Icon(
              Icons.circle,
              size: 7,
              color: connected ? aquaGlow : warningInk,
            ),
          const SizedBox(width: 6),
          Text(
            loading
                ? (mongolian ? 'Холбогдож байна…' : 'Connecting…')
                : connected
                ? (mongolian ? 'Оюудент API' : 'Oyudent API')
                : (mongolian ? 'Дахин холбогдох' : 'Reconnect'),
            style: TextStyle(
              color: connected ? aquaGlow : warningInk,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );
}

class _CategoryChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback? onTap;
  const _CategoryChip({required this.label, this.active = false, this.onTap});
  @override
  Widget build(BuildContext context) => Material(
    color: active ? green : panelColor,
    borderRadius: BorderRadius.circular(7),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        child: Text(
          label,
          style: TextStyle(
            color: active ? deepSpace : muted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
  );
}

class _VatChoice extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _VatChoice({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: selected ? _checkoutGreen : Colors.transparent,
    borderRadius: BorderRadius.circular(7),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : muted,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    ),
  );
}

// API lists may repeat IDs or change while a picker is on screen.
class _ReferenceDropdown extends StatelessWidget {
  final String? initialValue, hint;
  final List<DropdownMenuItem<String>> items;
  final ValueChanged<String?>? onChanged;
  final InputDecoration decoration;
  final Color? dropdownColor;
  final TextStyle? style;

  const _ReferenceDropdown({
    super.key,
    required this.initialValue,
    required this.items,
    required this.onChanged,
    required this.decoration,
    this.hint,
    this.dropdownColor,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final ids = <String>{};
    final choices = items.where((item) {
      final id = item.value;
      return id != null && id.trim().isNotEmpty && ids.add(id);
    }).toList();
    final selected = ids.contains(initialValue) ? initialValue : null;
    return InputDecorator(
      decoration: decoration,
      isEmpty: selected == null,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: selected,
          hint: hint == null
              ? null
              : Text(hint!, overflow: TextOverflow.ellipsis),
          items: choices,
          onChanged: onChanged,
          isExpanded: true,
          isDense: true,
          dropdownColor: dropdownColor,
          style: style,
        ),
      ),
    );
  }
}

void _notice(BuildContext context, String message, {bool failed = false}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: failed ? errorSurface : activeSurface,
      content: Row(
        children: [
          Icon(
            failed ? Icons.error_outline : Icons.check_circle_outline,
            color: failed ? errorInk : green,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
    ),
  );
}

class _BusyBar extends StatelessWidget {
  final String label;
  const _BusyBar(this.label);
  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            const SizedBox(height: 8),
            LinearProgressIndicator(semanticsLabel: label),
          ],
        ),
      ),
    ),
  );
}

String _money(double n) {
  final parts = n.toStringAsFixed(2).split('.');
  final whole = parts.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return parts.length == 2 && parts.last != '00'
      ? '$whole.${parts.last}'
      : whole;
}
