part of '../main.dart';

/// This field is deliberately separate from the inquiry and draft controllers.
/// Never log the response, Graph URLs, or token. Let the operator enter it.
class _PageTokenDialog extends StatefulWidget {
  const _PageTokenDialog(this.branch, this.t);
  final String branch;
  final String Function(String, String) t;
  @override
  State<_PageTokenDialog> createState() => _PageTokenState();
}

class _PageTokenState extends State<_PageTokenDialog> {
  final token = TextEditingController();
  bool sessionOnly = false;
  @override
  void dispose() {
    token.clear();
    token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final vault = Platform.isMacOS
        ? 'macOS Keychain'
        : 'Windows Credential Manager';
    return AlertDialog(
      title: Text(t('Facebook хуудас холбох', 'Connect a Facebook Page')),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.branch, style: _SocialRepliesState._title),
            const SizedBox(height: 12),
            Text(
              t(
                'Энэ салбарын Page access token-ийг оруулна уу. Facebook нууц үг, App Secret эсвэл хувийн токен бүү ашиглаарай.',
                'Enter the Page access token for this branch. Keep your password, App Secret and personal token out of this field.',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('messenger-token'),
              controller: token,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              enableIMEPersonalizedLearning: false,
              autofillHints: null,
              decoration: const InputDecoration(
                labelText: 'Page access token',
                prefixIcon: Icon(Icons.key_outlined),
              ),
              onChanged: (_) => setState(() {}),
            ),
            CheckboxListTile(
              key: const ValueKey('messenger-session-only'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                t('Зөвхөн энэ удаа ашиглах', 'Use until sign-out only'),
              ),
              value: sessionOnly,
              onChanged: (v) => setState(() => sessionOnly = v == true),
            ),
            if (sessionOnly)
              Text(
                t(
                  'Токеныг дискэнд хадгалахгүй. Гарах эсвэл POS хаахад түр холболт дуусна.',
                  'The token stays in memory. This temporary connection ends when you sign out or close POS.',
                ),
                style: _SocialRepliesState._caption,
              )
            else
              Text(
                t(
                  'Хуудасны нэр, ID-г шалгаж зөвшөөрсний дараа токеныг энэ төхөөрөмж дээр $vault ашиглан хадгална.',
                  'Confirm the Page name and ID. After the inbox check, the token is saved locally in $vault for this user.',
                ),
                style: _SocialRepliesState._caption,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('Болих', 'Cancel')),
        ),
        FilledButton(
          key: const ValueKey('messenger-verify'),
          onPressed: token.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, (token.text.trim(), sessionOnly)),
          child: Text(t('Хуудас шалгах', 'Verify Page')),
        ),
      ],
    );
  }
}

extension _PageSetup on _FacebookInboxState {
  static const _dashboard = 'https://developers.facebook.com/apps/';

  Future<void> _openMeta() async {
    try {
      await Process.run(Platform.isMacOS ? '/usr/bin/open' : 'explorer.exe', [
        _dashboard,
      ]);
    } catch (_) {
      if (mounted) _notice(context, _dashboard, failed: true);
    }
  }

  Future<bool> _confirmPage(MessengerPage verified) async {
    if (!mounted) return false;
    final declared = SalesWarehouse.forBranch({'name': verified.name});
    if (declared != null && declared != editor.widget.location)
      throw MessengerException('wrongPage');
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              t('Хуудас, салбараа нягтална уу', 'Check the Page and branch'),
            ),
            scrollable: true,
            content: SizedBox(
              width: 420,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(verified.name, style: _SocialRepliesState._title),
                  Text('Page ID · ${verified.id}'),
                  const Divider(height: 26),
                  Text(editor.warehouse, style: _SocialRepliesState._title),
                  const SizedBox(height: 10),
                  Text(
                    t(
                      'Энэ хуудасны Messenger чатыг зөвхөн сонгосон салбар дээр нээнэ. Хариу бүрийг та шалгаж зөвшөөрнө.',
                      'This Page’s inbox will open for the selected branch. You approve each reply before sending.',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(t('Болих', 'Cancel')),
              ),
              FilledButton(
                key: const ValueKey('messenger-confirm-page'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(t('Энэ салбарт холбох', 'Link to this branch')),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _linkPage() async {
    if (loading || sending) return;
    final token = await showDialog<(String, bool)>(
      context: context,
      builder: (_) => _PageTokenDialog(editor.warehouse, t),
    );
    if (!mounted || token == null || token.$1.isEmpty) return;
    await _readInbox(token: token.$1, sessionOnly: token.$2);
  }

  Future<void> _forgetPage() async {
    if (loading || sending) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Холболт салгах уу?', 'Disconnect this Page?')),
        content: Text(
          session.temporary
              ? t(
                  'Энэ удаагийн түр холболтыг хаана. Өмнө хадгалсан түлхүүр хэвээр үлдэнэ.',
                  'End this temporary connection? Any previously saved Page key will remain unchanged.',
                )
              : t(
                  '${editor.warehouse} салбарын токеныг энэ компьютерээс арилгана. Meta дээрх чат, хуудас хэвээр үлдэнэ.',
                  'Remove the saved token for ${editor.warehouse} on this device. Your Page and conversations remain on Meta.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('Болих', 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('messenger-forget'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('Салгах', 'Disconnect')),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    await _disconnect();
  }

  Widget _setup() {
    final supported =
        editor.widget.account.isNotEmpty &&
        editor.widget.branchId.isNotEmpty &&
        editor.widget.location != null;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: editor._panel([
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: activeSurface,
                child: Icon(Icons.facebook, color: green, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t('Messenger холбох', 'Connect Messenger'),
                      style: _SocialRepliesState._title,
                    ),
                    Text(editor.warehouse, style: _SocialRepliesState._caption),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 26),
          if (!supported)
            Text(
              t(
                'Oyudent эсвэл Centech салбарыг сонгож, кассын бүртгэлээр нэвтэрнэ үү.',
                'Sign in to the POS and choose Oyudent or Centech.',
              ),
            )
          else ...[
            for (final (i, line) in [
              t(
                'Meta for Developers → Create App дээр Oyudent POS апп үүсгэж Messenger сонгоно. Хоёр хуудсанд нэг апп ашиглаж болно.',
                'Select Create App in Meta for Developers. Choose the Messenger use case. Both Pages can use this app.',
              ),
              t(
                'Use cases → Messenger → Customize хэсгээс энэ салбарын хуудсыг холбоод Generate token дарна уу.',
                'Go to Use cases → Messenger → Customize. Connect this branch’s Facebook Page and choose Generate token.',
              ),
              t(
                'Хуудас холбох дээр токеноо оруулаад нэр болон ID-г шалгана уу. Салбар бүрийг төхөөрөмж тус бүр дээр холбоно.',
                'Select Link Page, enter the token and check the Page name and ID. Repeat for the other branch on each device.',
              ),
              t(
                'Мэдэгдэл асмагц Борлуулалт хэсэгт шилжээд тестийн бүртгэлээс зурвас илгээнэ үү. Баруун дээд буланд салбарын нэр гарна.',
                'When alerts are on, go to Sales and send the Page a message from a tester account. Look for the branch name at the top right.',
              ),
            ].indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 12,
                      backgroundColor: activeSurface,
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(
                          color: green,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        line,
                        style: const TextStyle(fontSize: 14, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                OutlinedButton.icon(
                  onPressed: loading ? null : _openMeta,
                  icon: const Icon(Icons.open_in_new, size: 17),
                  label: const Text('Meta for Developers'),
                ),
                FilledButton.icon(
                  key: const ValueKey('messenger-link'),
                  onPressed: loading ? null : _linkPage,
                  icon: const Icon(Icons.link, size: 18),
                  label: Text(t('Хуудас холбох', 'Link Page')),
                ),
                if (session.hasSavedLink)
                  TextButton(
                    onPressed: loading ? null : _forgetPage,
                    child: Text(t('Салгах', 'Disconnect')),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              t('Шаардлагатай зөвшөөрөл', 'Required permissions'),
              style: const TextStyle(
                color: ink,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            const SelectableText(
              'pages_messaging  ·  pages_read_engagement  ·  pages_manage_metadata',
              style: _SocialRepliesState._caption,
            ),
            const SizedBox(height: 8),
            Text(
              t(
                'Туршилтын горимд зөвхөн аппын эрхтэй хүмүүсийн чат харагдаж болно. Бодит үйлчлүүлэгчийн чатад Meta-ийн зөвшөөрөл шаардлагатай.',
                'Development access can be limited to app roles. Meta approval is required for public customer messages.',
              ),
              style: _SocialRepliesState._caption,
            ),
          ],
        ]),
      ),
    );
  }
}
