part of '../main.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.warehouse = false});
  final bool warehouse;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  bool showPassword = false;
  bool loginBusy = false;
  String? loginError;
  final usernameController = TextEditingController();
  final passwordController = TextEditingController();

  @override
  void dispose() {
    usernameController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (loginBusy) return;
    final username = usernameController.text.trim();
    final password = passwordController.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => loginError = 'Нэвтрэх нэр, нууц үгээ оруулна уу.');
      return;
    }
    setState(() {
      loginBusy = true;
      loginError = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('https://api.oyudent.com/admin/api/v1/admin-user/login'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'username': username, 'password': password}),
          )
          .timeout(const Duration(seconds: 30));
      final decoded = _decodeResponse(response);
      final payload = decoded['data'];
      final accessToken = payload is String
          ? payload
          : payload is Map
          ? (payload['accessToken'] ??
                    payload['access_token'] ??
                    payload['token'])
                ?.toString()
          : null;
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          accessToken == null ||
          accessToken.isEmpty) {
        throw Exception(_apiMessage(decoded, response.statusCode));
      }

      final userResponse = await http
          .get(
            Uri.parse('https://api.oyudent.com/admin/api/v1/admin-user/info'),
            headers: {
              'Authorization': 'Bearer $accessToken',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 30));
      final userDecoded = _decodeResponse(userResponse);
      if (userResponse.statusCode < 200 || userResponse.statusCode >= 300) {
        throw Exception(_apiMessage(userDecoded, userResponse.statusCode));
      }
      final userData = userDecoded['data'];
      final userMap = userData is Map
          ? Map<String, dynamic>.from(userData)
          : <String, dynamic>{};
      final displayName =
          (userMap['name'] ??
                  userMap['username'] ??
                  userMap['email'] ??
                  username)
              .toString();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => widget.warehouse
              ? WarehouseHome(token: accessToken, userName: displayName)
              : PosShell(
                  initialToken: accessToken,
                  userName: displayName,
                  loanAccess: LoanAccess(userMap),
                  accountId: (userMap['id'] ?? username).toString(),
                ),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          loginError = error is SocketException || error is http.ClientException
              ? 'Оюудентийн системтэй холбогдож чадсангүй. Интернэт холболтоо шалгаад дахин оролдоно уу.'
              : '$error'.replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (mounted) setState(() => loginBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: panelColor,
    body: LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 830;
        final form = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 370),
          child: AutofillGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!wide) ...[
                  _Brand(label: widget.warehouse ? 'WAREHOUSE' : 'POS'),
                  const SizedBox(height: 40),
                ],
                Text(
                  widget.warehouse ? 'Агуулахад нэвтрэх' : 'Кассанд нэвтрэх',
                  style: TextStyle(
                    fontSize: 29,
                    letterSpacing: -1.3,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'admin.oyudent.com бүртгэлээрээ нэвтэрнэ үү',
                  style: TextStyle(color: muted, fontSize: 14),
                ),
                const SizedBox(height: 30),
                const _FieldLabel('Цахим шуудан эсвэл нэвтрэх нэр'),
                const SizedBox(height: 8),
                TextField(
                  controller: usernameController,
                  autofocus: true,
                  autofillHints: const [AutofillHints.username],
                  textInputAction: TextInputAction.next,

                  decoration: InputDecoration(
                    hintText: 'name@company.com',
                    prefixIcon: Icon(Icons.person_outline, size: 19),
                  ),
                ),
                const SizedBox(height: 19),
                const _FieldLabel('Нууц үг'),
                const SizedBox(height: 8),
                TextField(
                  controller: passwordController,
                  autofillHints: const [AutofillHints.password],
                  obscureText: !showPassword,
                  onSubmitted: (_) => _login(),
                  decoration: InputDecoration(
                    hintText: 'Нууц үгээ оруулна уу',
                    prefixIcon: const Icon(Icons.lock_outline, size: 19),
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setState(() => showPassword = !showPassword),
                      icon: Icon(
                        showPassword
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 19,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 26),
                if (loginError != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: errorSurface,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      loginError!,
                      style: const TextStyle(color: errorInk, fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                SizedBox(
                  width: double.infinity,
                  height: 49,
                  child: FilledButton(
                    onPressed: loginBusy ? null : _login,
                    style: FilledButton.styleFrom(
                      backgroundColor: green,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: loginBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: deepSpace,
                            ),
                          )
                        : const Text(
                            'Нэвтрэх',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        );
        return Row(
          children: [
            if (wide)
              SizedBox(
                width: (bounds.maxWidth * .4).clamp(340.0, 620.0),
                child: ColoredBox(
                  color: _rail,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 38,
                        vertical: 30,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _Brand(
                            label: widget.warehouse ? 'WAREHOUSE' : 'POS',
                            onDark: true,
                          ),
                          Expanded(
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: SizedBox(
                                  width: 315,
                                  height: 285,
                                  child: widget.warehouse
                                      ? const Icon(
                                          Icons.warehouse_outlined,
                                          size: 145,
                                          color: _mint,
                                        )
                                      : const CustomPaint(
                                          painter: _RegisterIllustration(),
                                        ),
                                ),
                              ),
                            ),
                          ),
                          if (!widget.warehouse && bounds.maxHeight > 415)
                            for (final item in const [
                              ('F2', 'Бараа хайх'),
                              ('F3', 'Харагдац солих'),
                              ('F4', 'Харилцагч сонгох'),
                              ('F9', 'Баримт шалгах'),
                            ])
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 38,
                                      alignment: Alignment.center,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(5),
                                        color: const Color(0xFF223F54),
                                        border: Border.all(
                                          color: const Color(0xFF446074),
                                        ),
                                      ),
                                      child: Text(
                                        item.$1,
                                        style: const TextStyle(
                                          color: _mint,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 13),
                                    Text(
                                      item.$2,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(26),
                  child: form,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

// A native vector receipt printer; the strokes remain crisp at high Windows DPI.
class _RegisterIllustration extends CustomPainter {
  const _RegisterIllustration();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 315, size.height / 285);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void box(double x, double y, double w, double h, double r, Color color) {
      paint
        ..style = PaintingStyle.fill
        ..color = color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
        paint,
      );
    }

    void line(double x, double y, double w, Color color, [double stroke = 4]) {
      paint
        ..color = color
        ..strokeWidth = stroke;
      canvas.drawLine(Offset(x, y), Offset(x + w, y), paint);
    }

    const slate = Color(0xFF30536A), paper = Color(0xFFF0FAFC);
    canvas.drawCircle(
      const Offset(157, 141),
      131,
      paint..color = const Color(0xFF153449),
    );
    box(54, 111, 208, 118, 20, const Color(0xFF092031));
    box(54, 103, 208, 115, 20, slate);
    box(54, 103, 208, 77, 18, const Color(0xFF44718A));
    box(67, 139, 182, 63, 12, const Color(0xFF26475D));
    box(81, 152, 154, 10, 5, _rail);
    line(208, 185, 14, _mint);
    box(91, 32, 134, 125, 4, paper);
    box(91, 150, 134, 7, 0, paper);
    for (int i = 0; i < 12; i++) {
      final x = 91.0 + i * (134 / 12);
      canvas.drawPath(
        Path()
          ..moveTo(x, 32)
          ..relativeLineTo(5.6, -5)
          ..relativeLineTo(5.6, 5)
          ..close(),
        paint..color = paper,
      );
    }
    canvas.save();
    canvas.translate(104, 45);
    const _MolarMark(detailed: true).paint(canvas, const Size.square(26));
    canvas.restore();
    line(140, 55, 44, _rail, 5);
    line(140, 64, 58, const Color(0xFF96AEB8), 3);
    for (final y in [85.0, 97.0, 109.0]) {
      line(107, y, y == 97 ? 41 : 54, const Color(0xFF9FB4BE), 3);
      line(188, y, 20, slate, 3);
    }
    line(108, 124, 100, const Color(0xFFA5BFC9), 1);
    line(108, 137, 24, green);
    line(174, 137, 33, green, 6);
    canvas.drawCircle(const Offset(250, 197), 33, paint..color = _rail);
    canvas.drawCircle(const Offset(250, 197), 27, paint..color = _mint);
    canvas.drawPath(
      Path()
        ..moveTo(238, 197)
        ..relativeLineTo(8, 8)
        ..relativeLineTo(16, -17),
      paint
        ..color = _rail
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RegisterIllustration oldDelegate) => false;
}
