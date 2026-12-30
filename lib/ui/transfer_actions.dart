part of '../main.dart';

extension _TransferActions on _BranchTransfersPageState {
  String get actor =>
      widget.operatorName.trim().isNotEmpty &&
          widget.operatorName != 'Офлайн касс'
      ? widget.operatorName.trim()
      : widget.accountId ?? '—';
  _TransferJournal? get journal {
    final account = widget.accountId;
    return account == null || account.trim().isEmpty
        ? null
        : _TransferJournal(account, widget.directory);
  }

  void restoreJournal() {
    try {
      journal?.attach(docs);
    } on Exception {
      problem = t(
        'Шалгалтын түүх уншигдсангүй.',
        'Could not read local checks.',
      );
    }
  }

  void record(_BranchMove d, StockRow entry) {
    final log = journal;
    if (log == null) throw const FormatException('Бүртгэл дутуу байна.');
    log.append(d, {...entry, 'actor': actor});
    repaint();
  }

  void keepTransfer(_BranchMove doc, Object? data) {
    if (data is! StockRow ||
        data['to_branch_id'] != doc.target ||
        data['state'] is! String ||
        _asMapList(data['lines'], requiredList: true).isEmpty)
      throw const FormatException();
    doc.header['transfer'] = data;
    doc.header['transfer_state'] = data['state'];
    doc.header['sender'] = _field(data, ['shipped_by_name']);
    doc.header['receiver'] = _field(data, ['receiver', 'received_by_name']);
    doc.header['confirmer'] = _field(data, ['received_by_name']);
    for (final key in ['shipped_at', 'received_at']) {
      doc.header[key] = data[key];
    }
  }

  // The server posts the receipt while it holds the order, so a repeat after a
  // lost reply is answered without adding stock again.
  Future<void> receive(
    _BranchMove doc,
    String receiver,
    List<StockRow> rows,
  ) async {
    final api = widget.api;
    if (api == null || busy) return;
    final scope = revision;
    busy = true;
    repaint();
    String? notice;
    var failed = true;
    try {
      final reply = await api.post(
        '/order/${Uri.encodeComponent(doc.id)}/receive',
        {
          'requestId': receiptIds[doc.id] ??= _loanRequestId(),
          'receiver': receiver,
          'lines': [
            for (final row in rows)
              {
                'id': row['id'],
                'quantity': '${row['quantity']}',
                'batchNumber': row['lot_number'],
              },
          ],
        },
      );
      if (!mounted || scope != revision) return;
      keepTransfer(doc, reply['data']);
      if (doc.inTransit) throw const FormatException();
      receiptIds.remove(doc.id);
      failed = false;
      notice = doc.hasIssue
          ? t(
              'Хүлээн авсан тоо үлдэгдэлд орлоо. Зөрүү бүртгэгдлээ.',
              'Received units added to stock. The difference is recorded.',
            )
          : t(
              'Хүлээн авлаа. Бараа үлдэгдэлд орлоо.',
              'Received. Stock updated.',
            );
    } on OyudentApiException catch (e) {
      notice = e.status == 403
          ? t(
              'Шилжүүлэг хүлээн авах эрхгүй байна.',
              'You cannot receive transfers.',
            )
          : e.message;
    } catch (_) {
      notice = t(
        'Үр дүн тодорхойгүй. Төлөвийг шинэчилж шалгана уу. Дахин илгээхэд орлого давхардахгүй.',
        'Result unconfirmed. Refresh the status. Sending again cannot add stock twice.',
      );
    } finally {
      if (mounted) {
        busy = false;
        repaint();
        if (scope == revision) {
          if (notice != null) _notice(context, notice, failed: failed);
          await reload();
        }
      }
    }
  }

  bool canChange(_BranchMove d) =>
      d.mutable &&
      widget.api != null &&
      !saved &&
      widget.branchId == d.source &&
      journal != null &&
      !loading &&
      !denied;

  Future<bool> confirmChange(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(text)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('Болих', 'Cancel')),
            ),
            FilledButton(
              key: const ValueKey('transfer-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('Баталгаажуулах', 'Confirm')),
            ),
          ],
        ),
      ) ??
      false;

  File checkFile(_BranchMove doc) =>
      _posFile('shipment-check', [doc.id], directory: widget.directory);

  // A disconnected till may have posted the outgoing stock successfully.
  // Never clear that guard or retry based only on a stale order list.
  Future<void> recheck(_BranchMove doc) async {
    if (busy || !canChange(doc)) return;
    final scope = revision;
    busy = true;
    repaint();
    try {
      final marker = checkFile(doc);
      final current = await widget.api!.orderDetails(doc.id);
      if (!mounted ||
          scope != revision ||
          current['id'] != doc.id ||
          current['branch_id'] != doc.source ||
          current['invoice_number'] != doc.number ||
          _transferTarget(current, widget.branches) != doc.target)
        return;
      if (current['status_code'] == 'ORDER_STATUS_PROCESSING') {
        final confirmed = await confirmChange(
          t('Илгээлтийг шалгах', 'Check shipment'),
          t(
            'Серверт бэлтгэж байна. Хүлээн авах салбарт орлого, илгээх салбарт зарлага үүсээгүйг шалгасан уу? Дахин илгээх эрхийг нээнэ. Автоматаар илгээхгүй.',
            'Still preparing. Have you verified that neither the stock out nor the destination receipt was created? This enables a manual retry without sending anything.',
          ),
        );
        if (!confirmed || !mounted || scope != revision) return;
        record(doc, {'action': 'review'});
      } else if (!const {
        'ORDER_STATUS_SHIPPING',
        'ORDER_STATUS_DELIVERED',
      }.contains(current['status_code'])) {
        throw const FormatException();
      }
      _writeLocal(marker, null);
      await reload();
    } catch (_) {
      if (mounted && scope == revision)
        _notice(
          context,
          t('Илгээлтийг шалгаж чадсангүй.', 'Could not verify the shipment.'),
          failed: true,
        );
    } finally {
      if (mounted) {
        busy = false;
        repaint();
      }
    }
  }

  Future<StockRow> verify(_BranchMove doc) async {
    final data = await widget.api!.orderDetails(doc.id);
    if (!mounted ||
        !canChange(doc) ||
        !docs.contains(doc) ||
        data['id'] != doc.id ||
        data['branch_id'] != doc.source ||
        data['status_code'] != doc.status ||
        data['invoice_number'] != doc.number ||
        doc.header['company_id'] != null &&
            doc.header['company_id'] != data['company_id'] ||
        _transferTarget(data, widget.branches) != doc.target ||
        data['is_loan'] == true ||
        data['is_paid'] == true ||
        data['payment_source'] == 'ledger' ||
        _asMapList(data['items']).isEmpty ||
        checkFile(doc).existsSync()) {
      throw const FormatException(
        'Шилжүүлгийн мэдээлэл эсвэл төлөв өөрчлөгдсөн. Зарлагаас шалгана уу.',
      );
    }
    return data;
  }

  Future<void> change(_BranchMove doc, String action) async {
    if (!canChange(doc) || busy) return;
    busy = true;
    repaint();
    final scope = revision;
    final api = widget.api!;
    bool wrote = false;
    try {
      final before = await verify(doc);
      if (!mounted || scope != revision) return;
      Future<bool> submit(StockRow? payload) async {
        final ship = action == 'ORDER_STATUS_SHIPPING';
        final edit = payload != null;
        final next = edit ? 'ORDER_STATUS_PENDING' : action;
        if (!edit &&
            _ZarlagaInvoicePageState.transitions[doc.status]?.contains(next) !=
                true)
          return false;
        if (edit &&
            (_field(payload, ['companyId']) == null ||
                _orderNumber(payload['total']) < 0 ||
                _asMapList(payload['items']).any(
                  (i) =>
                      _issuedKey(i) == null ||
                      (_amount1000(i['quantity']) ?? 0) <= 0 ||
                      '${i['note']}'.length > 512,
                ))) {
          throw const FormatException(
            'Барааны мэдээлэл, дүн, тоо хэмжээ, тэмдэглэлээ шалгана уу.',
          );
        }
        final items = _asMapList(edit ? payload['items'] : before['items']);
        if (ship &&
            items.any(
              (i) =>
                  _issuedKey(i) == null ||
                  (_amount1000(i['quantity']) ?? 0) <= 0,
            )) {
          throw const FormatException(
            'Барааны мэдээлэл болон илгээх тоог шалгана уу.',
          );
        }
        final question = edit
            ? t('Шилжүүлгийн өөрчлөлт хадгалах уу?', 'Save transfer changes?')
            : ship
            ? t('Шилжүүлэг илгээх үү?', 'Ship transfer?')
            : t('Төлөв өөрчлөх үү?', 'Update status?');
        final message = [
          '${doc.number} · ${doc.route}',
          '${label(doc.status)} → ${label(next)}',
          '${items.length} ${t("мөр", "lines")} · ${_stockText(items.fold<num>(0, (s, i) => s + _orderNumber(i["quantity"])))} ${t("нэгж", "units")}',
          if (ship)
            for (final item in items)
              '${item["product_name"] ?? item["product_id"]} × ${item["quantity"]} · ${item["warehouse_name"] ?? item["warehouse_id"]}',
          if (edit)
            t(
              'Сервер дээр мөрүүд солигдож, төлөв хүлээгдэж буй болно.',
              'The server will replace the lines and return this transfer to pending.',
            ),
          if (ship)
            t(
              '${before['transfer_lots_supported'] == true ? 'Сонгосон лотоос хасна. Лот сонгоогүй мөрийг эхэлж орсноос нь хасна.' : 'Агуулахаас FIFO дарааллаар хасна.'} ${before['transfer_receive_supported'] == true ? 'Нөгөө салбар тоолж хүлээн авах хүртэл замд яваа төлөвтэй байна.' : 'Нөгөө салбарт автоматаар орлого үүсгэнэ.'} Илгээсний дараа засах боломжгүй.',
              '${before['transfer_lots_supported'] == true ? 'Stock leaves the chosen lots. Lines without a lot use FIFO.' : 'Stock leaves in FIFO order.'} ${before['transfer_receive_supported'] == true ? 'Goods stay in transit until the destination counts them.' : 'A destination receipt is created automatically.'} The transfer then locks.',
            ),
        ].join('\n');
        if (!await confirmChange(question, message) ||
            !mounted ||
            scope != revision)
          return false;
        final current = await verify(doc);
        if (!mounted ||
            scope != revision ||
            jsonEncode(current) != jsonEncode(before)) {
          throw const FormatException('Өөрчлөлт орсон тул дахин шалгана уу.');
        }
        final marker = checkFile(doc);
        if (ship) _writeLocal(marker, {'pending': true});
        wrote = true;
        try {
          if (edit) {
            await api.post('/order/', payload);
          } else if (ship) {
            await api.post('/order/${Uri.encodeComponent(doc.id)}/ship', {
              'invoiceDate': DateTime.now().toUtc().toIso8601String(),
            });
          } else {
            await api.post('/order/change-status', {
              'id': doc.id,
              'statusCode': action,
            });
          }
          final after = await api.orderDetails(doc.id);
          if (after['id'] != doc.id ||
              after['branch_id'] != doc.source ||
              after['invoice_number'] != doc.number ||
              after['status_code'] != next) {
            throw const FormatException();
          }
          if (ship) _writeLocal(marker, null);
          if (!mounted || scope != revision) return true;
          record(doc, {
            'action': edit
                ? 'edit'
                : ship
                ? 'ship'
                : 'status',
            'status': next,
            'from': doc.status,
          });
          return true;
        } catch (e) {
          if (e is OyudentApiException && e.refused) {
            // Nothing moved, so the uncertain-shipment guard must not stay.
            if (ship) _writeLocal(marker, null);
            if (mounted && scope == revision)
              _notice(context, e.message, failed: true);
            return !edit; // Keep the editor open to choose another lot.
          }
          // The network may have failed after the server committed. Close the
          // editor and fetch the current state instead of blindly retrying.
          if (mounted && scope == revision)
            _notice(
              context,
              t(
                'Үр дүнг баталгаажуулж чадсангүй. Дахин илгээхийн өмнө шилжүүлгээ шалгана уу.',
                'Result unconfirmed. Check this transfer before another submission.',
              ),
              failed: true,
            );
          return true;
        }
      }

      if (action == 'edit') {
        await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _OrderDetails(
            api: api,
            id: doc.id,
            order: before,
            branches: widget.branches,
            startEditing: true,
            transferSubmit: submit,
          ),
        );
      } else {
        await submit(null);
      }
    } catch (e) {
      if (mounted && scope == revision) {
        if (e is OyudentApiException && (e.status == 401 || e.status == 403))
          hideRestricted();
        _notice(
          context,
          e is FormatException
              ? e.message
              : t('Шилжүүлэг өөрчлөгдсөнгүй.', 'Transfer not changed.'),
          failed: true,
        );
      }
    } finally {
      if (mounted) {
        busy = false;
        repaint();
        if (wrote && scope == revision) await reload();
      }
    }
  }

  Future<void> setDeadline(_BranchMove d) async {
    final day = await showDatePicker(
      context: context,
      initialDate: d.deadline ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2200),
      helpText: t(
        'Хүргэх хугацаа · Энэ компьютер',
        'Delivery deadline · This PC',
      ),
    );
    if (day == null || !mounted || !docs.contains(d)) return;
    try {
      record(d, {
        'action': 'deadline',
        'date': day.toIso8601String().split('T').first,
      });
    } catch (_) {
      _notice(
        context,
        t('Хугацаа хадгалагдсангүй.', 'Deadline not saved.'),
        failed: true,
      );
    }
  }

  Future<void> count(_BranchMove d) async {
    final form = GlobalKey<FormState>();
    final sent = d.sentLines;
    final server = d.inTransit;
    final rows = [
      for (final item in sent)
        {...item, 'quantity': '', 'lot_number': ''}..remove('issued_parts'),
    ];
    var receiver = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Хүлээн авалтыг шалгах', 'Check delivery')),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${d.number} · ${d.route}'),
                  Text(
                    server
                        ? t(
                            'Бодитоор авсан тоог оруулна уу. Ирээгүй бараанд 0 гэж бичнэ. Энэ тоо үлдэгдэлд орно. Өөр лот ирсэн бол дугаарыг нь бичнэ үү.',
                            'Enter the units that arrived. Enter 0 for missing products. These units are added to stock. Enter a lot only if another one arrived.',
                          )
                        : t(
                            'Бодитоор авсан нийт тоог оруулна уу. Дутуу бараанд 0 гэж бичнэ. Зөвхөн энэ компьютерт хадгалагдана.',
                            'Enter cumulative physical quantities. Enter 0 for missing products. Saved only on this PC.',
                          ),
                    style: const TextStyle(color: warningInk),
                  ),
                  TextFormField(
                    decoration: InputDecoration(
                      labelText: t('Хүлээн авсан ажилтан', 'Received by'),
                    ),
                    key: const ValueKey('transfer-receiver'),
                    maxLength: 90,
                    validator: (v) => v == null || v.trim().isEmpty
                        ? t('Нэрээ оруулна уу.', 'Enter a name.')
                        : null,
                    onChanged: (v) => receiver = v.trim(),
                  ),
                  for (final (index, item) in sent.indexed) ...[
                    line(item),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: ValueKey('transfer-count-$index'),
                            decoration: InputDecoration(
                              labelText: t('Авсан тоо', 'Received'),
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            validator: (v) {
                              final n = _amount1000(v);
                              if (n == null)
                                return t(
                                  'Тоо оруулна уу.',
                                  'Enter a quantity.',
                                );
                              return server &&
                                      n > (_amount1000(item['quantity']) ?? 0)
                                  ? t('Илгээснээс их.', 'More than sent.')
                                  : null;
                            },
                            onChanged: (v) =>
                                rows[index]['quantity'] = v.trim(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            key: ValueKey('transfer-lot-$index'),
                            decoration: InputDecoration(
                              labelText: t('Авсан лот', 'Received lot'),
                            ),
                            onChanged: (v) =>
                                rows[index]['lot_number'] = v.trim(),
                          ),
                        ),
                      ],
                    ),
                  ],
                  Text('${t("Шалгасан", "Checked by")} · $actor'),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('Болих', 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('transfer-save-count'),
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: Text(t('Тоо хадгалах', 'Save count')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || !docs.contains(d)) return;
    if (server) {
      final counted = [
        for (final (i, row) in rows.indexed)
          {
            ...row,
            if ('${row['lot_number']}'.isEmpty)
              'lot_number': sent[i]['lot_number'],
          },
      ];
      final short = (_compareTransfer(sent, counted) ?? []).where(
        (c) => c.issue,
      );
      if (rows.every((r) => _amount1000(r['quantity']) == 0)) {
        _notice(
          context,
          t(
            'Нэг ч бараа ирээгүй бол хүлээн авахгүй. Замд яваа хэвээр үлдэнэ.',
            'Nothing arrived, so the transfer stays in transit.',
          ),
          failed: true,
        );
        return;
      }
      if (!await confirmChange(
            t('Хүлээн авах уу?', 'Receive transfer?'),
            [
              '${d.number} · $receiver',
              if (short.isEmpty)
                t('Бүгд таарсан.', 'Everything matches.')
              else
                for (final c in short)
                  '${c.name} · ${t("Илгээсэн", "Sent")} ${_moveQty(c.sent)} → ${t("Авсан", "Received")} ${_moveQty(c.received)}${c.mismatch ? " · ${t("Лот зөрсөн", "Lot mismatch")}" : ""}',
              t(
                'Авсан тоо үлдэгдэлд орно. Дараа нь засах боломжгүй.',
                'Received units are added to stock. This cannot be edited later.',
              ),
            ].join('\n'),
          ) ||
          !mounted ||
          !docs.contains(d))
        return;
      await receive(d, receiver, rows);
      return;
    }
    final results = _compareTransfer(sent, rows);
    final exact =
        results != null && results.every((c) => !c.issue && !c.unlabelled);
    if (!await confirmChange(
          t('Шалгалтыг бүртгэх үү?', 'Record check?'),
          '${d.number} · $receiver\n${exact ? t("Тоо, лот таарсан. Хүлээн авсныг баталгаажуулна.", "Counts and lots match. Confirm delivery.") : t("Зөрүүтэй эсвэл лот тодорхойгүй. Хүлээн авалтыг батлахгүй.", "Discrepancy or unknown lot. Delivery remains unconfirmed.")}\n${t("Зөвхөн энэ компьютер. Агуулахын үлдэгдэл өөрчлөгдөхгүй.", "This PC only. Stock will not change.")}',
        ) ||
        !mounted ||
        !docs.contains(d))
      return;
    try {
      record(d, {
        'action': 'count',
        'receiver': receiver,
        'revision': d.shipmentRevision,
        'items': rows,
        'confirmed': exact,
      });
    } catch (_) {
      _notice(
        context,
        t('Шалгалт хадгалагдсангүй.', 'Check not saved.'),
        failed: true,
      );
    }
  }
}

extension _TransferPanel on _BranchTransfersPageState {
  Widget transferPanel(_BranchMove doc) {
    final h = doc.header;
    final pending = doc.status == 'ORDER_STATUS_PENDING';
    final receive =
        doc.target == widget.branchId &&
        (doc.state.isEmpty ||
            doc.inTransit &&
                doc.serverLines != null &&
                widget.api != null &&
                !saved) &&
        const {
          'ORDER_STATUS_SHIPPING',
          'ORDER_STATUS_DELIVERED',
        }.contains(doc.status);
    final open =
        doc.mutable ||
        doc.status == 'ORDER_STATUS_SHIPPING' ||
        doc.status == 'ORDER_STATUS_FAILED_DELIVERY';
    final check = doc.physical;
    final ship = doc.lastEvent('ship');
    final local = t('Энэ компьютер', 'This PC');
    final deadline = doc.deadline;
    final changed = canChange(doc);
    final posting = doc.posting;
    final comparison = doc.comparison;
    const caption = TextStyle(color: muted, fontSize: 12);
    const section = TextStyle(color: ink, fontWeight: FontWeight.bold);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 22),
        if (_DeliveryProgress.codes.contains(doc.status) && widget.mongolian)
          _DeliveryProgress(doc.status)
        else
          Text(label(doc.status), style: section),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (changed && checkFile(doc).existsSync())
              OutlinedButton.icon(
                key: const ValueKey('transfer-recheck'),
                onPressed: busy ? null : () => recheck(doc),
                icon: const Icon(Icons.sync_problem, color: warningInk),
                label: Text(t('Илгээлтийг шалгах', 'Check shipment')),
              )
            else if (changed) ...[
              OutlinedButton.icon(
                key: const ValueKey('transfer-edit'),
                onPressed: busy ? null : () => change(doc, 'edit'),
                icon: const Icon(Icons.edit_outlined),
                label: Text(t('Засах', 'Edit')),
              ),
              FilledButton.icon(
                key: const ValueKey('transfer-advance'),
                onPressed: busy
                    ? null
                    : () => change(
                        doc,
                        pending
                            ? 'ORDER_STATUS_PROCESSING'
                            : 'ORDER_STATUS_SHIPPING',
                      ),
                icon: Icon(
                  pending
                      ? Icons.inventory_2_outlined
                      : Icons.local_shipping_outlined,
                ),
                label: Text(
                  pending ? t('Бэлтгэх', 'Prepare') : t('Илгээх', 'Ship'),
                ),
              ),
              TextButton(
                key: const ValueKey('transfer-cancel'),
                onPressed: busy
                    ? null
                    : () => change(doc, 'ORDER_STATUS_CANCELLED'),
                child: Text(
                  t('Цуцлах', 'Cancel transfer'),
                  style: const TextStyle(color: errorInk),
                ),
              ),
            ],
            if (receive && doc.items.isNotEmpty && journal != null)
              FilledButton.icon(
                key: const ValueKey('transfer-count'),
                onPressed: busy || loading ? null : () => count(doc),
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(
                  doc.inTransit
                      ? t('Тоолж хүлээн авах', 'Count and receive')
                      : t('Хүлээн авалт шалгах', 'Check delivery'),
                ),
              ),
            if (open &&
                !doc.checked &&
                h['deadline'] == null &&
                journal != null)
              OutlinedButton.icon(
                key: const ValueKey('transfer-deadline'),
                onPressed: busy || loading ? null : () => setDeadline(doc),
                icon: const Icon(Icons.event_outlined),
                label: Text(t('Хүргэх хугацаа', 'Set deadline')),
              ),
          ],
        ),
        if (busy) const LinearProgressIndicator(),
        if (doc.shipped)
          Text(
            t(
              'Илгээсний дараа серверийн баримтыг засах боломжгүй.',
              'The server locks the transfer after shipment.',
            ),
            style: caption,
          ),
        if (doc.mutable &&
            doc.source == widget.branchId &&
            (saved || widget.api == null))
          Text(
            t(
              'Засахын тулд серверт холбогдоно уу.',
              'Connect to edit the order.',
            ),
            style: caption,
          ),
        if (open || deadline != null)
          Text(
            '${t("Хүргэх хугацаа", "Delivery deadline")} · ${deadline == null ? "—" : _displayApiDate(deadline).split(" ").first}${deadline != null && h['deadline'] == null ? " · $local" : ""}',
            style: TextStyle(
              color: doc.overdue ? errorInk : muted,
              fontSize: 13,
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 18,
          runSpacing: 4,
          children: [
            Text(
              '${t("Илгээсэн", "Transferred by")} · ${h["sender"] ?? ship?["actor"] ?? h["receipt"]?["actor"] ?? "—"}',
            ),
            Text(
              '${t("Хүлээн авсан", "Received by")} · ${h["receiver"] ?? check?["receiver"] ?? "—"}',
            ),
            Text(
              '${t("Баталсан", "Confirmed by")} · ${h["confirmer"] ?? (doc.checked ? (check?["actor"]) : null) ?? "—"}',
            ),
          ],
        ),
        if (doc.shipped) ...[
          const SizedBox(height: 12),
          if (doc.dispatchMismatch)
            Text(
              t(
                'Падааны лот агуулахын зарлагатай зөрсөн. Зарлагын лотоор тулгав.',
                'Printed lot differs from stock out. Counts use the issued lots.',
              ),
              style: const TextStyle(
                color: errorInk,
                fontWeight: FontWeight.bold,
              ),
            ),
          if (comparison != null) ...[
            Text(
              '${t("Бодит тооллого", "Physical count")} · $local',
              style: section,
            ),
            for (final c in comparison) quantities(c),
          ],
          if (doc.inTransit)
            Text(
              t(
                'Замд яваа · Хүлээн авах салбар тоолж баталгаажуулсны дараа үлдэгдэлд орно.',
                'In transit · Stock is added after the destination counts it.',
              ),
              style: section,
            )
          else if (doc.state.isNotEmpty)
            Text(
              '${t("Хүлээн авсан", "Received")} · ${_displayApiDate(h["received_at"])}',
              style: section,
            )
          else ...[
            Text(
              '${t("Автомат орлого", "Automatic posting")} · ${_displayApiDate(h["checkedAt"])}',
              style: section,
            ),
            Text(
              t(
                'Автомат орлого нь барааг биечлэн хүлээн авсныг батлахгүй.',
                'Automatic posting does not confirm physical delivery.',
              ),
              style: caption,
            ),
          ],
          if (posting != null)
            for (final c in posting) quantities(c)
          else if (!doc.inTransit)
            Text(
              t(
                'Орлогын анхны тоо тодорхойгүй.',
                'Original receipt quantities unavailable.',
              ),
              style: const TextStyle(color: warningInk),
            ),
        ],
        const Divider(height: 22),
        Text(t('Хөдөлгөөний түүх', 'Movement history'), style: section),
        ...timeline(doc),
      ],
    );
  }

  Widget quantities(_TransferComparison c) {
    final difference = c.sent - c.received;
    String lots(Map<String, int> values) => values.isEmpty
        ? '—'
        : values.entries
              .map((e) => '${e.key} × ${_moveQty(e.value)}')
              .join(', ');
    final flags = [
      if (difference > 0)
        '${c.received == 0 ? t("Бараа ирээгүй", "Missing product") : t("Дутуу", "Short")} ${_moveQty(difference)}',
      if (difference < 0) '${t("Илүү", "Extra")} ${_moveQty(-difference)}',
      if (c.mismatch) t('Лот зөрсөн', 'Lot mismatch'),
      if (c.unlabelled) t('Лот тодорхойгүй', 'Lot unknown'),
    ];
    final color = c.issue
        ? errorInk
        : c.unlabelled
        ? warningInk
        : green;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${c.name} · ${t("Илгээсэн", "Sent")} ${_moveQty(c.sent)} → ${t("Авсан", "Received")} ${_moveQty(c.received)}',
            style: TextStyle(fontWeight: FontWeight.w600, color: color),
          ),
          Text(
            '${t("Лот", "Lots")} · ${lots(c.sourceLots)} → ${lots(c.targetLots)}',
            style: const TextStyle(fontSize: 13),
          ),
          if (flags.isNotEmpty)
            Text(
              flags.join(' · '),
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
            ),
        ],
      ),
    );
  }

  List<Widget> timeline(_BranchMove d) {
    final h = d.header;
    final entries = <(String, String)>[];
    void add(Object? date, String what, [Object? who]) {
      final text = [what, if (who != null) who].join(' · ');
      entries.add((date?.toString() ?? '', text));
    }

    if (h['created_at'] != null ||
        h['created_by'] != null ||
        h['created_by_name'] != null)
      add(
        h['created_at'],
        t('Үүсгэсэн', 'Created'),
        h['created_by_name'] ?? h['created_by'],
      );
    for (final (stamp, what, who) in [
      ('shipped_at', t('Илгээсэн', 'Shipped'), 'sender'),
      ('received_at', t('Хүлээн авсан', 'Received'), 'receiver'),
      ('confirmed_at', t('Баталсан', 'Confirmed'), 'confirmer'),
    ]) {
      if (h[stamp] != null || h[who] != null) add(h[stamp], what, h[who]);
    }
    for (final row in _asMapList(h['movements'])) {
      final text = [
        row['outbound'] == true
            ? t('Агуулахаас гарсан', 'Stock out')
            : row['direction'] ?? t('Хөдөлгөөн', 'Movement'),
        row['origin'],
        row['product_name'] ?? row['product_id'],
        row['quantity'],
        if (_issuedLot(row).isNotEmpty) _issuedLot(row),
      ].where((v) => v != null).join(' · ');
      add(row['at'], text, row['actor']);
    }
    final opening = h['receipt'];
    if (opening is Map)
      add(
        opening['at'],
        '${t("Автомат орлого", "Automatic posting")} · ${opening["number"]}',
        opening['actor'],
      );
    for (final row in d.history) {
      add(
        row['at'],
        '${t("Серверээс харсан төлөв", "Status observed")} · ${label(row["status"])}',
      );
    }
    for (final row in d.events) {
      final event = switch (row['action']) {
        'review' => t('Илгээлтийг шалгасан', 'Shipment checked before retry'),
        'edit' => t('Зассан', 'Edited'),
        'status' => '${label(row["from"])} → ${label(row["status"])}',
        'ship' => t('Илгээсэн', 'Shipped'),
        'deadline' => '${t("Хүргэх хугацаа", "Deadline")} · ${row["date"]}',
        'count' => [
          row['confirmed'] == true
              ? t('Хүлээн авалтыг баталсан', 'Receipt confirmed')
              : t('Тоолсон, батлаагүй', 'Counted, unconfirmed'),
          row['receiver'],
          for (final i in _asMapList(row['items']))
            '${i["product_name"] ?? i["product_id"]} × ${i["quantity"]} (${_issuedLot(i)})',
        ].join(' · '),
        _ => '—',
      };
      add(row['at'], '${t("Энэ компьютер", "This PC")} · $event', row['actor']);
    }
    int order(String value) =>
        DateTime.tryParse(value)?.millisecondsSinceEpoch ?? 0;
    entries.sort((a, b) => order(b.$1).compareTo(order(a.$1)));
    return [
      for (final (stamp, what) in entries)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text(
            '${_displayApiDate(stamp)} · $what',
            style: const TextStyle(color: muted, fontSize: 13),
          ),
        ),
    ];
  }
}
