part of '../main.dart';

// Commands and shortcuts are scoped to the live sales screen. Dialogs use
// their own focus route and a shortcut never triggers printing or posting.
extension _RegisterView on _PosShellState {
  Widget _branchPicker({bool drawer = false, bool compact = false}) {
    final location = _salesLocation?.label;
    final enabled =
        !apiBusy &&
        !checkoutBusy &&
        printedOrder == null &&
        apiBranches.isNotEmpty;
    final name = currentBranch == null
        ? _t('Салбар', 'Branch')
        : currentWarehouse;
    final caption = printedOrder != null
        ? _t(
            'Хэвлэсэн баримтын төлөв шалгана уу.',
            'Check printed receipt status first.',
          )
        : _t('Салбар солих', 'Switch branch');
    final accent = compact ? _checkoutGreen : _mint;
    return Semantics(
      button: true,
      enabled: enabled,
      label: caption,
      child: Tooltip(
        excludeFromSemantics: true,
        message: [caption, name, ?location].join(' · '),
        child: Material(
          color: compact ? inputSurface : _salesTint.withValues(alpha: .10),
          shape: RoundedRectangleBorder(
            side: BorderSide(
              color: compact ? lineColor : _salesTint.withValues(alpha: .32),
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey(compact ? 'toolbar-branch' : 'menu-branch'),
            onTap: !enabled
                ? null
                : () {
                    if (drawer) Navigator.pop(context);
                    _chooseBranch();
                  },
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 9,
                vertical: compact ? 5 : 11,
              ),
              child: Row(
                children: [
                  if (apiBusy)
                    SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: accent,
                      ),
                    )
                  else
                    Icon(
                      currentBranch == null
                          ? Icons.storefront_outlined
                          : Icons.check_circle_rounded,
                      size: 17,
                      color: currentBranch == null ? muted : accent,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: compact ? ink : Colors.white,
                            fontSize: 14,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (location != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            location,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: compact ? muted : _railMuted,
                              fontSize: 12,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    Icons.expand_more_rounded,
                    color: compact ? muted : _salesTint,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _chooseBranch() async {
    final target = await showDialog<StockRow>(
      context: context,
      builder: (dialog) => SimpleDialog(
        backgroundColor: panelColor,
        insetPadding: const EdgeInsets.all(16),
        titlePadding: const EdgeInsets.fromLTRB(22, 14, 12, 4),
        contentPadding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
        title: Row(
          children: [
            Expanded(child: Text(_t('Салбар сонгох', 'Select branch'))),
            IconButton(
              tooltip: _t('Хаах', 'Close'),
              onPressed: () => Navigator.pop(dialog),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        children: [
          for (final branch in apiBranches) _branchOption(dialog, branch),
        ],
      ),
    );
    if (mounted && target != null) await _selectApiBranch(target);
  }

  Widget _branchOption(BuildContext dialog, StockRow branch) {
    final id = branch['id'].toString();
    final active = id == selectedBranchId;
    final location = SalesWarehouse.forBranch(branch)?.label;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: active ? green : lineColor),
    );
    return Container(
      width: 380,
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Material(
        shape: shape,
        color: active ? activeSurface : panelColor,
        child: ListTile(
          key: ValueKey('branch-option-$id'),
          selected: active,
          autofocus: active,
          selectedColor: green,
          shape: shape,
          leading: const Icon(Icons.storefront_outlined),
          title: Text(
            _refName(branch),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: location == null
              ? null
              : Text(_t('Агуулах · $location', 'Warehouse · $location')),
          trailing: Icon(
            active ? Icons.check_circle_rounded : Icons.chevron_right,
          ),
          onTap: () => Navigator.pop(dialog, branch),
        ),
      ),
    );
  }

  Widget _registerToolbar(double width, {bool compact = false}) {
    final stock = lowStockProducts.length;
    return Row(
      children: [
        if (compact)
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: _branchPicker(compact: true),
              ),
            ),
          )
        else
          Expanded(
            child: Text(
              _t('Борлуулалт', 'Point of sale'),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: ink,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        if (localSession)
          TextButton.icon(
            onPressed: _lockRegister,
            icon: const Icon(Icons.lock_outline),
            label: const Text('Офлайн'),
          )
        else if (width > 760)
          OutlinedButton.icon(
            key: const ValueKey('sales-download'),
            icon: const Icon(Icons.cloud_download_outlined, size: 18),
            label: Text(_t('Серверээс авах', 'Get from backend')),
            onPressed: apiBusy || checkoutBusy ? null : _downloadSales,
          )
        else
          IconButton(
            key: const ValueKey('sales-download'),
            icon: const Icon(Icons.cloud_download_outlined),
            tooltip: _t('Серверээс авах', 'Get from backend'),
            onPressed: apiBusy || checkoutBusy ? null : _downloadSales,
          ),
        if (!localSession &&
            Platform.isWindows &&
            widget.verifiedProfile &&
            activeDraftUser == widget.accountId &&
            snapshot != null &&
            width > 460)
          IconButton(
            tooltip: 'Windows Hello · Кассын офлайн эрх (24 цаг)',
            onPressed: apiBusy ? null : _enableOfflineRegister,
            icon: const Icon(Icons.fingerprint),
          ),
        if (stock > 0 && width > 545)
          Tooltip(
            message: _t('Үлдэгдэл багатай бараа', 'Low stock'),
            child: TextButton.icon(
              onPressed: _showLowStockDetails,
              style: TextButton.styleFrom(foregroundColor: warningInk),
              icon: const Icon(Icons.inventory_2_outlined, size: 17),
              label: Text(
                width > 940
                    ? _t('Бага үлдэгдэл · $stock', 'Low stock · $stock')
                    : '$stock',
              ),
            ),
          ),
        if (localSession)
          const SizedBox.shrink()
        else if (width > 695)
          _ConnectionPill(
            connected: isApiConnected,
            mongolian: _mongolian,
            loading: apiBusy,
            onTap: usingCache ? _downloadSales : _showApiConnection,
          )
        else
          IconButton(
            tooltip: _t('Холболт', 'Connection'),
            onPressed: apiBusy
                ? null
                : usingCache
                ? _downloadSales
                : _showApiConnection,
            icon: Icon(
              isApiConnected
                  ? Icons.cloud_done_outlined
                  : Icons.cloud_off_outlined,
              color: isApiConnected ? green : warningInk,
              size: 19,
            ),
          ),
        TextButton(
          onPressed: _switchLanguage,
          child: Text(
            _t('English', 'Монгол'),
            style: const TextStyle(fontSize: 12),
          ),
        ),
        if (availableUpdate != null && width > 720)
          IconButton(
            icon: const Icon(Icons.download),
            tooltip: 'Шинэ хувилбар татах',
            onPressed: () => _showPosUpdate(context, release: availableUpdate),
          ),
        if (compact && width > 470) ...[
          const SizedBox(width: 12),
          _profileMenu(
            child: const CircleAvatar(
              radius: 16,
              backgroundColor: _rail,
              child: Icon(Icons.person_outline, color: Colors.white, size: 19),
            ),
          ),
        ],
      ],
    );
  }

  Widget _customerBar() {
    final name = apiCompanies
        .where((row) => row['id']?.toString() == selectedApiCompanyId)
        .map(_refName)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                backgroundColor: inputSurface,
                foregroundColor: ink,
              ),
              onPressed: apiBusy || apiCompanies.isEmpty ? null : _pickCompany,
              child: Row(
                children: [
                  const Icon(
                    Icons.person_outline_rounded,
                    size: 19,
                    color: green,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      name ?? _t('Байгууллага сонгох', 'Select customer'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const _KeyHint('F4'),
                  const SizedBox(width: 6),
                  const Icon(Icons.unfold_more, size: 16, color: muted),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: _t('Байгууллага нэмэх', 'Add company'),
            onPressed: apiBusy || _offline ? null : _showAddCompanyDialog,
            icon: const Icon(
              Icons.person_add_alt_1_outlined,
              size: 20,
              color: green,
            ),
          ),
        ],
      ),
    );
  }

  Widget _registerFooter() {
    final short = MediaQuery.sizeOf(context).height < 590;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, short ? 6 : 12, 14, short ? 8 : 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!short) ...[
            Row(
              children: [
                Text(
                  _t('Завсрын дүн', 'Subtotal'),
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
                const Spacer(),
                Text(
                  '₮${_receiptMoney(total)}',
                  style: const TextStyle(
                    fontFeatures: _figures,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
          ],
          Row(
            children: [
              _VatChoice(
                label: _t('НӨАТ-тай', 'With VAT'),
                selected: _ticketVat,
                onTap: () {
                  if (_allExempt) {
                    _notice(
                      context,
                      _t(
                        'Сагсанд зөвхөн НӨАТ-гүй бараа байна.',
                        'All items in this order are VAT exempt.',
                      ),
                    );
                    return;
                  }
                  _editCart(() => withVat = true);
                },
              ),
              _VatChoice(
                label: _t('НӨАТ-гүй', 'Without VAT'),
                selected: !_ticketVat,
                onTap: () => _editCart(() => withVat = false),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    '${_ticketVat ? "10%  " : ""}₮${_receiptMoney(vat)}',
                    style: const TextStyle(
                      color: muted,
                      fontSize: 13,
                      fontFeatures: _figures,
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: short ? 4 : 10),
          Row(
            children: [
              Text(
                _t('Нийт төлөх', 'Total due'),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  color: ink,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    '₮${_receiptMoney(total + vat)}',
                    style: const TextStyle(
                      color: _checkoutGreen,
                      fontSize: 29,
                      fontWeight: FontWeight.w800,
                      fontFeatures: _figures,
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: short ? 4 : 12),
          SizedBox(
            width: double.infinity,
            height: short ? 42 : 52,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _checkoutGreen,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFE3EBEF),
                disabledForegroundColor: const Color(0xFF657988),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              onPressed: _canReview ? _reviewTicket : null,
              child: Row(
                children: [
                  if (checkoutBusy)
                    const SizedBox.square(
                      dimension: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    const Icon(Icons.receipt_long_outlined, size: 21),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _t('Баримт шалгах', 'Review order'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const _KeyHint('F9', inverse: true),
                  const SizedBox(width: 8),
                  const Icon(Icons.arrow_forward_rounded, size: 20),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyHint extends StatelessWidget {
  const _KeyHint(this.label, {this.inverse = false});
  final String label;
  final bool inverse;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(4),
      color: inverse ? Colors.white.withValues(alpha: .12) : panelColor,
      border: Border.all(color: inverse ? Colors.white54 : lineColor),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: inverse ? null : muted,
        height: 1.2,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
