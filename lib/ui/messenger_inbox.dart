part of '../main.dart';

class _FacebookInbox extends StatefulWidget {
  const _FacebookInbox({super.key, required this.editor});
  final _SocialRepliesState editor;
  @override
  State<_FacebookInbox> createState() => _FacebookInboxState();
}

class _FacebookInboxState extends State<_FacebookInbox> {
  _SocialRepliesState get editor => widget.editor;
  String t(String mn, String en) => editor.t(mn, en);
  MessengerSendGuard get guard => editor.widget.guard;
  late final session = MessengerSession(
    vault: editor.widget.messengerVault,
    account: editor.widget.account,
    branch: editor.widget.branchId,
    branchIds: editor.widget.branchIds,
  );
  Timer? _timer;
  bool followUp = false;
  bool _retryRead = false;
  MessengerMessage? get _lastCustomer => messages
      .where(
        (m) => m.senderId == selected?.customerId && m.recipientId == page?.id,
      )
      .firstOrNull;

  bool loading = false, sending = false;
  List<MessengerThread> threads = [];
  List<MessengerMessage> messages = [];
  MessengerThread? selected;
  String? after, issue, notice;
  bool get active => mounted && editor.mounted && editor.inbox;
  bool get locked => loading || sending;
  MessengerPage? get page => session.page;

  @override
  void initState() {
    super.initState();
    if (editor.widget.location != null &&
        editor.widget.account.isNotEmpty &&
        editor.widget.branchId.isNotEmpty) {
      final destination = editor.pendingChat;
      editor.pendingChat = null;
      _readInbox(open: destination);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    session.close();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    if (!active || page == null || (issue != null && !_retryRead)) return;
    _timer = Timer(const Duration(seconds: 45), () {
      if (!active) return;
      if (locked || ModalRoute.of(context)?.isCurrent != true) {
        _schedule();
      } else {
        _readInbox();
      }
    });
  }

  String _explain(Object error) {
    if (error is MessengerVaultException) {
      final status = error.status;
      final storage = Platform.isMacOS
          ? 'Keychain'
          : 'Windows Credential Manager';
      final stage = switch (error.operation) {
        'save' => t('хадгалах', 'save'),
        'remove' => t('устгах', 'remove'),
        _ => t('унших', 'read'),
      };
      final details = status == null ? '' : ' ($status)';
      return t(
        '$storage · $stage үйлдэл амжилтгүй$details. Төхөөрөмжийн зөвшөөрлөө шалгах эсвэл «Зөвхөн энэ удаа ашиглах» сонголтоор холбоно уу.',
        '$storage could not $stage the Page key$details. Check device permissions or select “Use until sign-out only”.',
      );
    }
    if (error is! MessengerException) {
      return t(
        'Messenger холболтыг дуусгаж чадсангүй. Дахин шалгана уу.',
        'Messenger could not finish this action. Refresh and try again.',
      );
    }
    final code = error.code;
    final details = error.graphCode == null
        ? ''
        : ' (Meta ${error.graphCode}${error.subcode == null ? '' : '/${error.subcode}'} · ${error.stage})';
    return switch (code) {
      'auth' => t(
        'Page access token хүчингүй эсвэл хугацаа нь дууссан. Шинэ токен оруулна уу.',
        'Page access token is invalid or expired. Link again with a new token.',
      ),
      'permission' => t(
        'Messenger эрх хүрэлцэхгүй байна. Meta аппын зөвшөөрөл, хуудасны эрхээ шалгана уу.',
        'Check the app permissions and your Page messaging access in Meta.',
      ),
      'rate' => t(
        'Meta түр хязгаарлалт тавьсан. Түр хүлээгээд шинэчилнэ үү.',
        'Meta rate limit reached. Wait before refreshing.',
      ),
      'wrongPage' => t(
        'Хуудас энэ салбартай тохирохгүй байна. Токен болон салбарыг шалгана уу.',
        'Page mismatch. Check the branch and Page token.',
      ),
      'otherBranch' => t(
        'Энэ хуудсыг өөр салбарт холбосон байна.',
        'This Page is already linked to another branch.',
      ),
      'changed' => t(
        'Чат шинэчлэгдсэн тул илгээгээгүй. Сүүлийн зурвасыг шалгаад дахин зөвшөөрнө үү.',
        'Conversation changed. Nothing sent. Review the latest message again.',
      ),
      'uncertain' => t(
        'Илгээсэн эсэх тодорхойгүй. Давтан илгээхгүй. Messenger дээр шалгана уу.',
        'Delivery unconfirmed. No retry. Check Messenger before taking further action.',
      ),
      'duplicate' => t(
        'Илгээх хүсэлт өмнө нь гарсан. Messenger дээр шалгана уу.',
        'Already attempted. Check Messenger.',
      ),
      'expired' => t(
        '24 цагийн хариулах хугацаа дууссан.',
        'The 24-hour reply window has closed.',
      ),
      'offline' => t(
        'Meta-тай холбогдож чадсангүй. Холболтоо шалгаад шинэчилнэ үү.',
        'Cannot reach Meta. Check the connection and refresh.',
      ),
      'rejected' => t(
        'Meta хүсэлтийг хүлээж авсангүй$details. Хуудасны зөвшөөрлөө шалгана уу.',
        'Meta rejected the request$details. Check the Page permissions.',
      ),
      'invalid' => t(
        'Чат эсвэл хүлээн авагчийг баталгаажуулж чадсангүй.',
        'Unable to verify this conversation or recipient.',
      ),
      _ => t(
        'Messenger үйлдэл амжилтгүй. Шинэчилж шалгана уу.',
        'Messenger action failed. Refresh to check the connection.',
      ),
    };
  }

  void _resetThread() {
    followUp = false;
    selected = null;
    messages = [];
    notice = null;
    editor._incoming('');
  }

  Future<void> _disconnect() async {
    _timer?.cancel();
    setState(() => loading = true);
    try {
      await session.disconnect();
      if (!active) return;
      editor.widget.onLinkChanged(editor.widget.branchId, false);
      _resetThread();
      threads = [];
      after = null;
      issue = null;
    } catch (e) {
      if (active) issue = _explain(e);
    } finally {
      if (active) setState(() => loading = false);
    }
  }

  Future<void> _readInbox({
    String? token,
    bool sessionOnly = false,
    bool more = false,
    MessengerAlert? open,
  }) async {
    if (!active || locked) return;
    final replacing = token != null && page != null;
    final previousIssue = issue;
    var linkVerified = false;
    _timer?.cancel();
    setState(() {
      loading = true;
      issue = null;
    });
    try {
      final MessengerInbox? incoming;
      if (token != null) {
        incoming = await session.connect(token, (verified) {
          if (sessionOnly &&
              SalesWarehouse.forBranch({'name': verified.name}) !=
                  editor.widget.location) {
            throw const MessengerException('wrongPage');
          }
          return _confirmPage(verified);
        }, sessionOnly: sessionOnly);
        if (incoming == null) {
          issue = previousIssue;
          return;
        }
        linkVerified = true;
        notice = null;
      } else if (page == null) {
        incoming = await session.restore();
      } else {
        incoming = await session.api.inbox(
          page!.id,
          after: more ? after : null,
        );
      }
      if (!active || incoming == null) return;
      if (token != null ||
          editor.widget.watchStatus == MessengerWatchStatus.reconnect ||
          editor.widget.watchStatus == MessengerWatchStatus.disconnected) {
        editor.widget.onLinkChanged(editor.widget.branchId, true);
      }
      _retryRead = false;
      final previous = selected;
      final fresh = {for (final thread in incoming.threads) thread.id: thread};
      if (more) {
        threads = {
          for (final thread in threads) thread.id: thread,
          ...fresh,
        }.values.toList();
      } else {
        threads = fresh.values.toList();
      }
      after = incoming.after;
      if (open != null) {
        final target = fresh[open.threadId];
        if (open.branch != editor.widget.branchId ||
            open.pageId != page!.id ||
            target == null ||
            target.customerId != open.customerId) {
          throw const MessengerException('invalid');
        }
        selected = target;
        await _loadMessages(target);
      } else if (previous != null && !more) {
        final current = fresh[previous.id];
        if (current != null && current.customerId != previous.customerId) {
          _resetThread();
          throw MessengerException('invalid');
        }
        if (current == null) threads.add(previous);
        selected = current ?? previous;
        await _loadMessages(selected!);
      }
    } catch (e) {
      if (active) {
        if (replacing && !linkVerified) {
          issue = previousIssue;
          notice = _explain(e);
        } else {
          _retryRead = e is MessengerException && e.code == 'offline';
          issue = _explain(e);
        }
      }
    } finally {
      if (active) {
        setState(() => loading = false);
        _schedule();
      }
    }
  }

  Future<void> _select(MessengerThread thread) async {
    if (locked || !active) return;
    _timer?.cancel();
    _retryRead = false;
    if (selected?.id != thread.id) _resetThread();
    setState(() {
      issue = null;
      loading = true;
      selected = thread;
    });
    try {
      await _loadMessages(thread);
    } catch (e) {
      if (active) {
        _retryRead = e is MessengerException && e.code == 'offline';
        issue = _explain(e);
      }
    } finally {
      if (active) {
        setState(() => loading = false);
        _schedule();
      }
    }
  }

  Future<void> _loadMessages(MessengerThread thread) async {
    final list = await session.api.messages(thread.id);
    if (!active || selected?.id != thread.id) return;
    final pageId = page!.id;
    final customer = thread.customerId;
    if (list.any(
      (m) =>
          !(m.senderId == pageId && m.recipientId == customer ||
              m.senderId == customer && m.recipientId == pageId),
    )) {
      _resetThread();
      throw MessengerException('invalid');
    }
    editor.widget.onViewed(editor.widget.branchId, pageId, thread, list);
    final prior = messages.firstOrNull;
    final newest = list.firstOrNull;
    messages = list;
    if (prior?.id == newest?.id &&
        prior?.text == newest?.text &&
        prior?.senderId == newest?.senderId &&
        prior?.created == newest?.created)
      return;
    followUp = false;
    if (prior != null && newest?.senderId == customer)
      notice = t(
        'Шинэ зурвас ирлээ. Өмнөх нооргийг цэвэрлэлээ.',
        'New message. Previous draft cleared.',
      );
    if (newest != null &&
        guard.eligible(pageId: pageId, thread: thread, latest: newest)) {
      // A caption by itself must never result in a price for an unconfirmed photo.
      if (newest.photos.isEmpty) {
        editor._incoming(newest.text);
      } else {
        editor._incoming('');
        editor.input.text = newest.text;
      }
    } else {
      editor._incoming('');
    }
  }

  Future<bool> _approve(
    MessengerPage from,
    MessengerThread to,
    String text,
  ) async {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: Text(t('Хариу илгээх үү?', 'Send this reply?')),
            scrollable: true,
            content: SizedBox(
              width: 480,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(editor.warehouse, style: _SocialRepliesState._caption),
                  const SizedBox(height: 6),
                  Text(
                    '${from.name}  →  ${to.name}',
                    style: _SocialRepliesState._title,
                  ),
                  Text(
                    'Page ${from.id} · Messenger ${to.customerId}',
                    style: _SocialRepliesState._caption,
                  ),
                  const Divider(height: 24),
                  SelectableText(
                    text,
                    style: const TextStyle(fontSize: 16, height: 1.4),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                key: const ValueKey('messenger-cancel'),
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(t('Буцах', 'Go back')),
              ),
              FilledButton.icon(
                key: const ValueKey('messenger-approve'),
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.send_rounded, size: 18),
                label: Text(t('Зөвшөөрч илгээх', 'Approve and send')),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _review() async {
    if (locked || !active || issue != null || editor.draft.text.trim().isEmpty)
      return;
    final from = page!;
    final thread = selected!;
    final latest = messages.first;
    final text = editor.draft.text.trim();
    final revision = editor.generation;
    _timer?.cancel();
    setState(() {
      sending = true;
      notice = null;
    });
    bool reload = false;
    try {
      final sent = await guard.reviewAndSend(
        api: session.api,
        pageId: from.id,
        thread: thread,
        latest: latest,
        lastCustomer: followUp ? _lastCustomer : null,
        text: text,
        approve: () => _approve(from, thread, text),
        stillCurrent: () =>
            active &&
            page == from &&
            selected == thread &&
            messages.firstOrNull == latest &&
            editor.generation == revision &&
            editor.draft.text.trim() == text,
      );
      if (sent == null || !active) return;
      editor._incoming('');
      notice = t('Хариу илгээлээ.', 'Reply sent.');
      reload = true;
    } catch (e) {
      if (!active) return;
      if (e is MessengerException && e.code == 'changed') {
        notice = _explain(e);
        editor._incoming('');
        messages = [];
        reload = true;
      } else {
        issue = _explain(e);
      }
    } finally {
      if (active) {
        setState(() => sending = false);
        if (reload) {
          await _readInbox();
        } else {
          _schedule();
        }
      }
    }
  }

  String _time(DateTime instant) {
    final local = instant.toUtc().add(const Duration(hours: 8));
    return _formatInvoiceDate(local).substring(5);
  }

  Widget _pageBar() => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 4,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.facebook, color: green, size: 28),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(page!.name, style: _SocialRepliesState._title),
                Text(
                  '${editor.warehouse}  ·  Page ${page!.id}',
                  style: _SocialRepliesState._caption,
                ),
              ],
            ),
          ),
        ],
      ),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!loading && issue == null)
            Text(
              t('Чат · 45 сек', 'Inbox · 45 s'),
              style: _SocialRepliesState._caption,
            ),
          IconButton(
            key: const ValueKey('messenger-refresh'),
            tooltip: t('Шинэчлэх', 'Refresh'),
            onPressed: locked ? null : () => _readInbox(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            key: const ValueKey('messenger-update-key'),
            tooltip: t('Токен шинэчлэх', 'Update Page token'),
            onPressed: locked ? null : _linkPage,
            icon: const Icon(Icons.key_rounded),
          ),
          IconButton(
            tooltip: t('Холболт салгах', 'Disconnect Page'),
            onPressed: locked ? null : _forgetPage,
            icon: const Icon(Icons.link_off_rounded),
          ),
        ],
      ),
    ],
  );

  Widget _watchIndicator() {
    final status = editor.widget.watchStatus;
    final active = status == MessengerWatchStatus.active;
    final caption = switch (status) {
      MessengerWatchStatus.active => t(
        'Мэдэгдэл асаалттай · 20 сек тутам шалгана',
        'Alerts on · checks every 20 seconds',
      ),
      MessengerWatchStatus.retrying => t(
        'Мэдэгдэл түр саатлаа. Дахин шалгана.',
        'Alerts delayed. Retrying automatically.',
      ),
      MessengerWatchStatus.reconnect || MessengerWatchStatus.disconnected => t(
        'Мэдэгдэл зогссон. Холболтоо шалгаад шинэчилнэ үү.',
        'Alerts paused. Check Page access and refresh.',
      ),
      null => t('Мэдэгдлийг идэвхжүүлж байна…', 'Starting message alerts…'),
    };
    return Row(
      children: [
        Icon(
          active
              ? Icons.notifications_active_outlined
              : Icons.notifications_none_outlined,
          size: 16,
          color: active ? _checkoutGreen : warningInk,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            session.temporary
                ? '$caption · ${t("Түр холболт", "Until sign-out")}'
                : caption,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: active ? _checkoutGreen : warningInk,
            ),
          ),
        ),
      ],
    );
  }

  Widget _list() => editor._panel([
    Text(
      t('Харилцан яриа', 'Conversations'),
      style: _SocialRepliesState._title,
    ),
    const SizedBox(height: 10),
    if (threads.isEmpty)
      Text(
        t(
          'Чат олдсонгүй. Meta аппын хандах эрх болон туршилтын хэрэглэгчээ шалгана уу.',
          'No conversations found. Check Meta permissions and app roles.',
        ),
        style: _SocialRepliesState._caption,
      )
    else
      ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(190, MediaQuery.sizeOf(context).height * .50),
        ),
        child: ListView.separated(
          primary: false,
          shrinkWrap: true,
          itemCount: threads.length,
          separatorBuilder: (_, _) => const Divider(height: 8),
          itemBuilder: (_, i) {
            final thread = threads[i];
            final picked = selected?.id == thread.id;
            return Material(
              color: picked ? activeSurface : panelColor,
              borderRadius: BorderRadius.circular(9),
              child: InkWell(
                key: ValueKey('messenger-thread-${thread.id}'),
                borderRadius: BorderRadius.circular(9),
                onTap: locked ? null : () => _select(thread),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 11,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              thread.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: picked ? green : ink,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _time(thread.updated),
                            style: const TextStyle(
                              fontSize: 11,
                              color: muted,
                              fontFeatures: _figures,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        thread.snippet.isEmpty
                            ? t('Зурвас', 'Message')
                            : thread.snippet,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _SocialRepliesState._caption,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    if (after != null)
      TextButton(
        onPressed: locked ? null : () => _readInbox(more: true),
        child: Text(t('Өмнөх чатууд', 'Load older chats')),
      ),
  ]);

  Widget _history(MessengerThread thread) => editor._panel([
    Text(thread.name, style: _SocialRepliesState._title),
    const SizedBox(height: 8),
    if (messages.isEmpty)
      Text(
        loading
            ? t('Зурвас уншиж байна…', 'Loading messages…')
            : t('Зурвас олдсонгүй.', 'No messages.'),
        style: _SocialRepliesState._caption,
      )
    else
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 240),
        child: ListView.builder(
          key: ValueKey((thread.id, messages.first.id)),
          reverse: true,
          primary: false,
          shrinkWrap: true,
          itemCount: messages.length,
          itemBuilder: (context, i) {
            final message = messages[i];
            final ours = message.senderId == page!.id;
            return Align(
              alignment: ours ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: ours ? activeSurface : deepSpaceMid,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${ours ? page!.name : thread.name}  ·  ${_time(message.created)}',
                      style: const TextStyle(color: muted, fontSize: 11),
                    ),
                    const SizedBox(height: 4),
                    if (message.text.trim().isNotEmpty ||
                        ours ||
                        message.photos.isEmpty)
                      Text(
                        message.text.trim().isEmpty
                            ? t(
                                'Хавсралт эсвэл текстгүй зурвас',
                                'Attachment or non-text message',
                              )
                            : message.text,
                        style: const TextStyle(
                          fontSize: 14,
                          color: ink,
                          height: 1.4,
                        ),
                      ),
                    if (!ours)
                      for (final (index, uri) in message.photos.indexed)
                        OutlinedButton.icon(
                          key: ValueKey('photo-match-${message.id}-$index'),
                          onPressed:
                              locked ||
                                  issue != null ||
                                  editor.widget.loadStock == null ||
                                  editor._photoStore == null
                              ? null
                              : () => _openPhoto(thread, message, uri),
                          icon: const Icon(Icons.image_search, size: 18),
                          label: Text(
                            '${t("Зургаар хайх", "Find by photo")}${message.photos.length > 1 ? " · ${index + 1}" : ""}',
                          ),
                        ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
  ]);

  Future<void> _openPhoto(
    MessengerThread thread,
    MessengerMessage message,
    Uri uri,
  ) async {
    final latest = messages.firstOrNull;
    if (latest == null || !active || locked) return;
    final from = page!;
    final outgoing = latest.senderId == from.id;
    final canReply = guard.eligible(
      pageId: from.id,
      thread: thread,
      latest: latest,
      lastCustomer: outgoing ? _lastCustomer : null,
    );
    bool current() =>
        active &&
        selected == thread &&
        page == from &&
        messages.firstOrNull == latest &&
        issue == null;
    await editor._reviewPhoto(
      fetch: () => session.api.photo(uri),
      caption: message.text,
      current: current,
      canReply: canReply,
    );
    if (current() && outgoing && editor.draft.text.isNotEmpty) {
      setState(() => followUp = true);
    }
  }

  Widget _conversation() {
    final thread = selected;
    final latest = messages.firstOrNull;
    if (thread == null)
      return editor._panel([
        const SizedBox(height: 30),
        const Icon(Icons.forum_outlined, color: green, size: 38),
        const SizedBox(height: 14),
        Text(
          t('Хариулах чатаа сонгоно уу', 'Choose a conversation'),
          textAlign: TextAlign.center,
          style: _SocialRepliesState._title,
        ),
        const SizedBox(height: 8),
        Text(
          t(
            'Сүүлийн зурвасыг салбарын үлдэгдэлтэй тулгаж, хариу санал болгоно. Таны зөвшөөрөлгүйгээр илгээхгүй.',
            'The POS drafts a reply to the latest customer message using this branch’s stock. Only you can approve a send.',
          ),
          textAlign: TextAlign.center,
          style: _SocialRepliesState._caption,
        ),
        const SizedBox(height: 30),
      ]);
    final outgoing = latest?.senderId == page!.id;
    final allowed =
        latest != null &&
        guard.eligible(
          pageId: page!.id,
          thread: thread,
          latest: latest,
          lastCustomer: outgoing ? _lastCustomer : null,
        );
    final value = editor.draft.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _history(thread),
        if (latest != null) ...[
          const SizedBox(height: 12),
          if (allowed && outgoing && !followUp)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('messenger-follow-up'),
                onPressed: locked || issue != null
                    ? null
                    : () {
                        editor._incoming('');
                        setState(() {
                          followUp = true;
                          notice = null;
                        });
                      },
                icon: const Icon(Icons.reply_rounded),
                label: Text(t('Нэмж хариулах', 'Write a follow-up')),
              ),
            )
          else if (allowed) ...[
            AbsorbPointer(
              absorbing: sending,
              child: editor._reply(
                sendControls: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (!outgoing &&
                        latest.photos.isEmpty &&
                        latest.text.trim().isNotEmpty &&
                        latest.text.length <= 2000 &&
                        editor.widget.loadStock != null)
                      OutlinedButton.icon(
                        onPressed: locked || editor.busy
                            ? null
                            : editor._generate,
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: Text(t('Дахин бэлдэх', 'Regenerate')),
                      ),
                    if (!sending &&
                        !loading &&
                        issue == null &&
                        (value.isEmpty || value.runes.length > 2000))
                      Text(
                        value.isEmpty
                            ? t(
                                'Хариугаа бичээд хянана уу.',
                                'Type a reply to review it.',
                              )
                            : t(
                                'Хариугаа 2000 тэмдэгтэд багтаана уу.',
                                'Shorten your reply to 2,000 characters.',
                              ),
                        style: _SocialRepliesState._caption,
                      ),
                    FilledButton.icon(
                      key: const ValueKey('messenger-review'),
                      onPressed:
                          locked ||
                              issue != null ||
                              value.isEmpty ||
                              value.runes.length > 2000
                          ? null
                          : _review,
                      icon: const Icon(Icons.fact_check_outlined, size: 17),
                      label: Text(
                        sending
                            ? t('Шалгаж байна…', 'Checking…')
                            : t('Хянаж илгээх', 'Review reply'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (editor.result case final match?) ...[
              const SizedBox(height: 12),
              editor._evidence(match),
            ],
          ] else if (notice == null)
            editor._panel([
              Text(
                t(
                  'Хариулахын тулд сүүлийн 24 цагт ирсэн шинэ зурвас шаардлагатай. Өмнөх илгээлтээ Messenger дээр шалгаарай.',
                  'Check previous sends in Messenger. A verified customer message from the last 24 hours is required.',
                ),
                style: _SocialRepliesState._caption,
              ),
            ]),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page != null) ...[
          _pageBar(),
          _watchIndicator(),
          const SizedBox(height: 10),
        ],
        if (locked) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
        ],
        if (issue != null) ...[
          editor._pill(issue!, bg: warningSurface, fg: warningInk),
          if (page == null && !locked)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: session.hasSavedLink
                    ? () => _readInbox()
                    : _linkPage,
                child: Text(
                  session.hasSavedLink
                      ? t('Дахин шалгах', 'Retry')
                      : t('Токен шалгах', 'Check Page token'),
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
        if (notice != null) ...[
          editor._pill(
            notice!,
            bg: notice == t('Хариу илгээлээ.', 'Reply sent.')
                ? _checkoutLight
                : warningSurface,
            fg: notice == t('Хариу илгээлээ.', 'Reply sent.')
                ? _checkoutGreen
                : warningInk,
          ),
          const SizedBox(height: 8),
        ],
        if (page == null)
          _setup()
        else
          LayoutBuilder(
            builder: (ctx, box) {
              if (box.maxWidth < 750)
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _list(),
                    const SizedBox(height: 14),
                    _conversation(),
                  ],
                );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: (box.maxWidth * .32).clamp(260.0, 385.0),
                    child: _list(),
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: _conversation()),
                ],
              );
            },
          ),
      ],
    );
  }
}
