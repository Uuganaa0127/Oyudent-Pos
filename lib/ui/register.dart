part of '../main.dart';

// Commands and shortcuts are scoped to the live sales screen. Dialogs use
// their own focus route and a shortcut never triggers printing or posting.
extension _RegisterView on _PosShellState {
  Widget _branchPicker(double width) => SizedBox(
    width: width,
    child: _ReferenceDropdown(
      key: ValueKey('$selectedBranchId:$branchPickerRevision'),
      initialValue: selectedBranchId,
      hint: _t('Салбар', 'Branch'),
      style: const TextStyle(
        fontFamily: 'Segoe UI',
        color: ink,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      dropdownColor: panelColor,
      decoration: const InputDecoration(
        isDense: true,
        prefixIcon: Icon(Icons.storefront_outlined, size: 18, color: green),
        prefixIconConstraints: BoxConstraints.tightFor(width: 34, height: 32),
        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      ),
      items: apiBranches
          .map(
            (branch) => DropdownMenuItem(
              value: branch['id']?.toString(),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  [
                    _refName(branch),
                    if (SalesWarehouse.forBranch(branch) case final location?)
                      location.label,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          )
          .toList(),
      onChanged: apiBusy || checkoutBusy ? null : _selectApiBranch,
    ),
  );

  Widget _registerToolbar(double width, {bool compact = false}) {
    final stock = lowStockProducts.length;
    return Row(
      children: [
        if (width > 540)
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
        if (width <= 540) const Spacer(),
        if (stock > 0 && width > 435)
          Tooltip(
            message: _t('Үлдэгдэл багатай бараа', 'Low stock'),
            child: TextButton.icon(
              onPressed: _showLowStockDetails,
              style: TextButton.styleFrom(foregroundColor: warningInk),
              icon: const Icon(Icons.inventory_2_outlined, size: 17),
              label: Text(
                width > 760
                    ? _t('Бага үлдэгдэл · $stock', 'Low stock · $stock')
                    : '$stock',
              ),
            ),
          ),
        if (width > 635)
          _ConnectionPill(
            connected: isApiConnected,
            mongolian: _mongolian,
            loading: apiBusy,
            onTap: _showApiConnection,
          )
        else
          IconButton(
            tooltip: _t('Холболт', 'Connection'),
            onPressed: apiBusy ? null : _showApiConnection,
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
        if (apiBranches.isNotEmpty)
          _branchPicker(
            width > 850
                ? 225
                : width > 765
                ? 191
                : (width * .32).clamp(105, 180).toDouble(),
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
            onPressed: apiBusy ? null : _showAddCompanyDialog,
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
