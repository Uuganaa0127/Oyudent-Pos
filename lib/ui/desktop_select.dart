part of '../main.dart';

/// Shared single-choice selector. Keep the value visible even when the menu
/// opens above the control on a short register display.
class _PosSelect<T extends Object> extends StatefulWidget {
  const _PosSelect({
    super.key,
    required this.icon,
    required this.options,
    required this.value,
    required this.onChanged,
    this.caption,
    this.highlight = false,
    this.expand = false,
    this.compact = false,
    this.optionKey,
    this.tooltip,
  });
  final Map<T, String> options;
  final T? value;
  final ValueChanged<T>? onChanged;
  final IconData icon;
  final String? caption, tooltip;
  final bool highlight, expand, compact;
  final Key Function(T)? optionKey;
  @override
  State<_PosSelect<T>> createState() => _PosSelectState<T>();
}

class _PosSelectState<T extends Object> extends State<_PosSelect<T>> {
  bool hover = false, open = false;
  void toggle(bool show) {
    if (mounted) setState(() => open = show);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null && widget.options.isNotEmpty;
    final active = widget.highlight || open;
    final label = widget.caption ?? widget.options[widget.value] ?? 'Сонгох';
    final tone = !enabled
        ? muted
        : active
        ? green
        : ink;
    final control = AnimatedContainer(
      duration: const Duration(milliseconds: 130),
      height: widget.compact ? 32 : 40,
      width: widget.expand ? double.infinity : null,
      constraints: const BoxConstraints(minWidth: 80),
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 8 : 12),
      decoration: BoxDecoration(
        color: !enabled
            ? canvas
            : active
            ? activeSurface
            : hover
            ? const Color(0xFFF4F8FE)
            : panelColor,
        border: Border.all(
          color: open
              ? green
              : widget.highlight
              ? const Color(0xFFA8C6F6)
              : hover
              ? const Color(0xFF9CB2CF)
              : const Color(0xFFD3DDEA),
        ),
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          if (open)
            const BoxShadow(color: Color(0x191956C8), spreadRadius: 3)
          else if (enabled)
            const BoxShadow(
              color: Color(0x080E253C),
              blurRadius: 3,
              offset: Offset(0, 1),
            ),
        ],
      ),
      child: Row(
        mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Icon(widget.icon, size: 17, color: active ? green : muted),
          const SizedBox(width: 8),
          Flexible(
            fit: widget.expand ? FlexFit.tight : FlexFit.loose,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: tone,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          AnimatedRotation(
            turns: open ? 0.5 : 0,
            duration: const Duration(milliseconds: 160),
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: active ? green : muted,
            ),
          ),
        ],
      ),
    );
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: PopupMenuButton<T>(
        enabled: enabled,
        tooltip: widget.tooltip ?? label,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 5),
        color: panelColor,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shadowColor: const Color(0x40112D58),
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: lineColor),
          borderRadius: BorderRadius.circular(13),
        ),
        menuPadding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        constraints: const BoxConstraints(
          minWidth: 212,
          maxWidth: 350,
          maxHeight: 415,
        ),
        onOpened: () => toggle(true),
        onCanceled: () => toggle(false),
        onSelected: (v) {
          toggle(false);
          widget.onChanged?.call(v);
        },
        itemBuilder: (_) => [
          for (final e in widget.options.entries)
            PopupMenuItem<T>(
              key: widget.optionKey?.call(e.key),
              value: e.key,
              height: 40,
              padding: EdgeInsets.zero,
              child: Semantics(
                selected: e.key == widget.value,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: e.key == widget.value ? activeSurface : null,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          e.value,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: e.key == widget.value ? green : ink,
                            fontSize: 13,
                            fontWeight: e.key == widget.value
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 18,
                        child: e.key == widget.value
                            ? const Icon(
                                Icons.check_rounded,
                                size: 18,
                                color: green,
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
        child: control,
      ),
    );
  }
}
