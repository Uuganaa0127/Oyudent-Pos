part of '../main.dart';

enum _PosPage { sales, overview, invoices, transfers, loans, finance, social }

class PosShell extends StatefulWidget {
  final bool verifiedProfile;
  final OfflineLoanGrant? offlineGrant;
  final String initialToken;
  final String userName;
  final LoanAccess? loanAccess;
  final String? accountId;
  final Directory? draftDirectory;
  final DateTime Function() reportClock;
  final MessengerVault messengerVault;
  const PosShell({
    super.key,
    this.verifiedProfile = false,
    this.offlineGrant,
    this.accountId,
    this.loanAccess,
    this.draftDirectory,
    this.reportClock = DateTime.now,
    this.messengerVault = const MessengerVault(),
    required this.initialToken,
    this.userName = 'Оюудентийн хэрэглэгч',
  });
  @override
  State<PosShell> createState() => _PosShellState();
}

class _PosShellState extends State<PosShell> with WidgetsBindingObserver {
  _SaleSnapshot? snapshot;
  List<StockRow> localOrders = [];
  Map<String, int> queueCounts = {};
  int invoiceRevision = 0;
  int _historyRevision = 0;
  Future<List<StockRow>?>? _initialHistory;
  Future<void>? _numberReady;
  bool usingCache = false;
  bool synchronizing = false;
  PosSyncLog syncLog = const PosSyncLog();
  bool get localSession => widget.offlineGrant != null;
  bool get _offline => localSession || usingCache;
  void _useSavedCatalog() {
    if (apiBusy ||
        checkoutBusy ||
        snapshot == null ||
        _offline ||
        loanView.currentState?.busy == true)
      return;
    _stopMessenger();
    _stopDaily();
    setState(() {
      usingCache = true;
      page = _PosPage.sales;
    });
  }

  bool get _sessionValid =>
      widget.offlineGrant?.validAt(DateTime.now()) ?? true;
  Timer? offlineExpiry;
  void _updateRegister(VoidCallback update) => setState(update);
  final loanView = GlobalKey<_PosLoansState>();
  bool get _hasSales =>
      apiProducts != null && activeDraftUser != null && _sessionValid;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && localSession && !_sessionValid)
      _lockRegister();
  }

  final _messengerGuard = MessengerSendGuard();
  MessengerAlerts? _alerts;
  MessengerLoginVault? _loginVault;
  final _watchStatus = <String, MessengerWatchStatus>{};
  final _pendingChats = <(String, String), MessengerAlert>{};
  GlobalKey<_SocialRepliesState> _socialKey = GlobalKey();
  MessengerAlert? _initialChat;
  bool _openingChat = false;
  void _updateChats(VoidCallback change) => setState(change);
  DailyAgent? _daily;
  Timer? _dailyTimer;
  bool _mongolian = true;
  bool _showCompactOrder = false;

  String _t(String mongolian, String english) =>
      _mongolian ? mongolian : english;

  static const lowStockThreshold = 5;
  // The server register keeps its incremental cursor on this API instance.
  // Reset at sign-in even if the credentials happen to be the same.
  OyudentApi? _sessionApi;
  http.Client? _reads;
  OyudentApi get _api =>
      localSession ? _LocalOnlyApi() : _sessionApi ?? OyudentApi(apiToken);
  void _endReads() {
    _reads?.close();
    _reads = null;
    _sessionApi = null;
  }

  void _resetSaleSearch() {
    _searchDebounce?.cancel();
    searchController.clear();
    setState(() => searchQuery = '');
  }

  PosRelease? availableUpdate;
  _PosPage page = _PosPage.sales;
  _FinanceTab financeTab = _FinanceTab.receipts;
  void _sellTo(String buyer) {
    if (cart.isNotEmpty ||
        printedOrder != null ||
        !apiCompanies.any((c) => c['id']?.toString() == buyer)) {
      _notice(
        context,
        'Сагс болон харилцагчийн мэдээллийг шалгана уу.',
        failed: true,
      );
      return;
    }
    _editCart(() {
      selectedApiCompanyId = buyer;
      resetTerms();
      page = _PosPage.sales;
    });
  }

  late LoanAccess? access = widget.loanAccess;
  int orderMonths = 0;
  String orderStart = '';
  bool get eligibleForLoan => apiCompanies.any(
    (r) =>
        r['id']?.toString() == selectedApiCompanyId && r['isTakeLoan'] == true,
  );
  void resetTerms() {
    orderMonths = 0;
    orderStart = '';
  }

  LoanBook loanBook = LoanBook([]);
  String? loanCompanyFilter;
  bool loanReadError = false;
  File? get loanFile {
    final account = activeDraftUser;
    if (account == null || account.trim().isEmpty) return null;
    return _posFile('loan-tracker', [
      account,
    ], directory: widget.draftDirectory);
  }

  void _restoreLoans() {
    final owner = activeDraftUser;
    syncLog = owner == null
        ? const PosSyncLog()
        : PosSyncLog.read(_syncFile(owner), owner);
    loanCompanyFilter = null;
    loanBook = LoanBook([]);
    loanReadError = false;
    if (localSession && widget.offlineGrant!.includeLoans == false) return;
    try {
      final file = loanFile;
      if (file != null && file.existsSync())
        loanBook = LoanBook.restore(file.readAsStringSync());
    } catch (_) {
      loanReadError = true;
    }
  }

  bool _storeLoans(LoanBook next) {
    if (!_sessionValid || (localSession && !widget.offlineGrant!.includeLoans))
      return false;
    try {
      final file = loanFile;
      if (file == null) throw const FileSystemException();
      _writeLocal(file, next.toJson());
      PosBackup.save(file);
      setState(() {
        loanBook = next;
        loanReadError = false;
      });
      return true;
    } catch (_) {
      _notice(
        context,
        'Зээлийн мэдээллийг хадгалж чадсангүй. Өөрчлөлтийг цуцаллаа.',
        failed: true,
      );
      return false;
    }
  }

  bool _scanning = false;
  String _readerKeys = '';
  Timer? _readerReset;

  // Keyboard-mode readers are ordinary keyboards to Windows and macOS.
  // Handle rapid bursts on the live register when a button has focus, but
  // leave all text editors (including normal product search) to the OS.
  KeyEventResult _readerKey(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final focus = FocusManager.instance.primaryFocus;
    final keys = HardwareKeyboard.instance;
    if (page != _PosPage.sales ||
        !_hasSales ||
        _scanning ||
        apiBusy ||
        checkoutBusy ||
        printedOrder != null ||
        scanFocus.hasFocus ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        ModalRoute.isCurrentOf(context) != true ||
        focus?.context?.findAncestorWidgetOfExactType<EditableText>() != null ||
        focus?.context?.widget is EditableText ||
        Scaffold.maybeOf(focus?.context ?? context)?.isDrawerOpen == true) {
      _readerKeys = '';
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      final code = _readerKeys;
      _readerKeys = '';
      if (code.length < 4) return KeyEventResult.ignored;
      _scanSale(code);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight) {
      return KeyEventResult.ignored;
    }
    final character = event.character;
    if (character == null ||
        character.length != 1 ||
        character.codeUnitAt(0) < 32) {
      _readerKeys = '';
      return KeyEventResult.ignored;
    }
    _readerReset?.cancel();
    // Never treat the trailing digits of a long QR as a new product scan.
    if (_readerKeys.length < 8192) _readerKeys += character;
    _readerReset = Timer(
      const Duration(milliseconds: 85),
      () => _readerKeys = '',
    );
    return KeyEventResult.ignored;
  }

  Future<void> _openSaleScanner() async {
    if (!_hasSales ||
        _scanning ||
        checkoutBusy ||
        apiBusy ||
        printedOrder != null)
      return;
    final branch = selectedBranchId;
    final stock = products;
    final code = await _readBarcode(context, mn: _mongolian);
    if (!mounted ||
        !_hasSales ||
        page != _PosPage.sales ||
        branch != selectedBranchId ||
        !identical(stock, products))
      return;
    if (code != null) {
      await _scanSale(code);
    } else {
      _focusScan();
    }
  }

  Timer? _searchDebounce;
  late final scanFocus = FocusNode(
    onKeyEvent: (_, event) {
      // A Tab suffix should still navigate normally for ordinary text searches.
      if (event is KeyDownEvent &&
          (event.logicalKey == LogicalKeyboardKey.tab ||
              event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
        final code = searchController.text.trim();
        if (code.isNotEmpty &&
            (event.logicalKey != LogicalKeyboardKey.tab ||
                _saleIndex.matchBarcode(code) != null ||
                _previewScan(code))) {
          _scanSale(code);
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    },
  );

  void _applySearch(String value) => setState(() => searchQuery = value.trim());

  void _searchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 45), () {
      if (mounted && searchController.text == value) {
        _applySearch(value);
      }
    });
  }

  late String? activeDraftUser = widget.accountId;
  Map<String, dynamic>? printedOrder;
  StockRow? printedReceipt;
  bool checkoutBusy = false;
  bool invoiceDocument = false;
  int? recentScan;
  Timer? scanTimer;
  bool draftReady = false, recoveredDraft = false;
  void _editCart(VoidCallback change) {
    setState(change);
    _saveDraft();
  }

  String selectedCategory = 'Бүх бараа';
  String searchQuery = '';
  bool withVat = true;
  bool get _allExempt =>
      cart.isNotEmpty && cart.keys.every((i) => products[i].vatExempt);
  bool get _ticketVat => withVat && !_allExempt;
  bool apiBusy = false;
  late String apiToken = widget.initialToken;
  String? selectedBranchId;
  String? selectedApiCompanyId;
  List<Map<String, dynamic>> apiBranches = [];
  List<Map<String, dynamic>> apiCompanies = [];
  List<Map<String, dynamic>> apiCategories = [];
  List<Map<String, dynamic>> apiCatalog = [];
  List<Product>? apiProducts;
  final noteController = TextEditingController();
  final searchController = TextEditingController();
  final Map<int, int> cart = {};
  final Map<int, _DispatchFields> lineDispatchFields = {};
  final Map<int, String> lineNotes = {};
  final Map<int, _SalePrices> salePrices = {};

  _SalePrices _prices(int index) =>
      salePrices[index] ?? _SalePrices.catalog(products[index]);

  double _chargedPrice(int index, bool includeVat) =>
      _prices(index).charged(includeVat && !products[index].vatExempt);

  double _netPrice(int index, bool includeVat) =>
      _prices(index).net(includeVat && !products[index].vatExempt);

  void _clearCart() {
    resetTerms();
    recentScan = null;
    cart.clear();
    lineNotes.clear();
    lineDispatchFields.clear();
    salePrices.clear();
  }

  Future<void> _editSalePrice(int index) async {
    final product = products[index];
    final price = await showDialog<_SalePrices>(
      context: context,
      builder: (_) => _SalePriceDialog(
        product: product,
        prices: _prices(index),
        withVat: withVat && !product.vatExempt,
      ),
    );
    if (price == null ||
        !mounted ||
        !cart.containsKey(index) ||
        !identical(product, products[index]))
      return;
    _editCart(() => salePrices[index] = price);
  }

  final vatAccountController = TextEditingController();
  final noVatAccountController = TextEditingController();
  DateTime invoiceDate = DateTime.now();
  @override
  void initState() {
    super.initState();
    _restoreLoans();
    FocusManager.instance.addEarlyKeyEventHandler(_readerKey);
    noteController.addListener(_saveDraft);
    if (localSession) {
      WidgetsBinding.instance.addObserver(this);
      offlineExpiry = Timer(
        widget.offlineGrant!.expires.difference(DateTime.now()),
        _lockRegister,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openOfflineRegister();
      });
      return;
    }
    if (Platform.isMacOS || Platform.isWindows) {
      _checkPosRelease().then((release) {
        if (mounted && release.installer != null)
          setState(() => availableUpdate = release);
      }, onError: (Object _) {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _connectApi(apiToken);
    });
  }

  List<Product> get products => apiProducts ?? const [];
  _SaleIndex? _index;
  _SaleIndex get _saleIndex {
    final current = _index;
    if (current == null ||
        !identical(current.products, products) ||
        !identical(current.apiCategories, apiCategories)) {
      return _index = _SaleIndex(products, apiCategories, lowStockThreshold);
    }
    return current;
  }

  List<MapEntry<String, String>> get categoryOptions => _saleIndex.options;

  double _amount(double unit, int quantity) =>
      double.parse((unit * quantity).toStringAsFixed(2));
  double _subtotal(bool includeVat) => cart.entries.fold<double>(
    0,
    (sum, e) => sum + _amount(_netPrice(e.key, includeVat), e.value),
  );
  double get total => _subtotal(_ticketVat);
  double _lineVat(int index, int quantity) => products[index].vatExempt
      ? 0
      : double.parse(
          (_amount(_chargedPrice(index, true), quantity) -
                  _amount(_netPrice(index, true), quantity))
              .toStringAsFixed(2),
        );
  double _taxFor(bool includeVat) => includeVat
      ? cart.entries.fold<double>(0, (sum, e) => sum + _lineVat(e.key, e.value))
      : 0;
  double get vat => _taxFor(withVat);
  Map<String, dynamic>? get currentBranch => apiBranches
      .where((b) => b['id']?.toString() == selectedBranchId)
      .firstOrNull;

  String get currentWarehouse {
    final branch = currentBranch;
    return branch == null ? 'Салбар сонгоогүй' : _refName(branch);
  }

  String get currentBusinessName {
    final branch = currentBranch;
    final nestedCompany = branch?['company'];
    if (nestedCompany is Map)
      return _refName(Map<String, dynamic>.from(nestedCompany));
    return (branch?['company_name'] ??
            branch?['companyName'] ??
            currentWarehouse)
        .toString();
  }

  bool get isApiConnected =>
      !usingCache && apiToken.isNotEmpty && apiProducts != null;
  List<_ProductGroup> get lowStockProducts => _saleIndex.lowStock;

  Future<void> _showApiConnection() async {
    if (localSession) return _lockRegister();
    final controller = TextEditingController(text: apiToken);
    final token = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Оюудентийн системд холбогдох'),
        content: SizedBox(
          width: 410,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Салбар, байгууллага, үлдэгдэл, үнийг ачаалахын тулд хандалтын токеноо оруулна уу.',
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'API хандалтын токен',
                  hintText: 'Хандалтын токен',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Токен зөвхөн апп нээлттэй үед санах ойд байна.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Болих'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: green),
            child: const Text('Холбогдох'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (token == null || token.isEmpty) return;
    _saveDraft();
    draftReady = false;
    LoanUnlock().clear();
    activeDraftUser = null;
    access = null;
    _restoreLoans();
    await _connectApi(token);
  }

  Future<void> _connectApi(String token) async {
    _endReads();
    _reads = http.Client();
    _sessionApi = OyudentApi(token, reads: _reads);
    final revision = ++_historyRevision;
    _initialHistory = null;
    _numberReady = null;
    _stopMessenger();
    _stopDaily();
    draftReady = false;
    setState(() {
      _clearCart();
      apiToken = token;
      apiProducts = null;
      snapshot = null;
      localOrders = [];
      queueCounts = {};
      usingCache = false;
      apiBranches = [];
      apiCompanies = [];
      apiCategories = [];
      apiCatalog = [];
      selectedBranchId = null;
      selectedApiCompanyId = null;
      apiBusy = true;
    });
    try {
      if (activeDraftUser == null) {
        final profile = (await _api.get('/admin-user/info'))['data'];
        if (!mounted || token != apiToken || revision != _historyRevision)
          return;
        if (profile is LoanRow) access = LoanAccess(profile);
        if (profile is Map)
          activeDraftUser =
              (profile['id'] ?? profile['username'] ?? profile['email'])
                  ?.toString();
        if (mounted) setState(_restoreLoans);
      }
      final user = activeDraftUser;
      if (user == null || user.isEmpty)
        throw const FormatException('Дахин нэвтэрнэ үү.');
      _SaleSnapshot data;
      var cached = false;
      final history = _tryOrders();
      final serial = _readServerSerial(user);
      try {
        data = await _fetchCatalog(user);
      } catch (e) {
        if (!_canUseCache(e)) rethrow;
        final id = _SaleSnapshot.last(user, widget.draftDirectory);
        if (id == null) rethrow;
        data = _SaleSnapshot.read(user, id, widget.draftDirectory);
        cached = true;
      }
      if (!mounted ||
          token != apiToken ||
          user != activeDraftUser ||
          revision != _historyRevision)
        return;
      _installCatalog(data, cached: cached, selectBuyer: true);
      selectedCategory = 'Бүх бараа';
      if (!cached) {
        _warmHistory(data, history, serial, revision);
        _startDaily();
        _startMessenger();
      } else {
        _notice(
          context,
          'Офлайн · Хадгалсан бараа болон зарлагыг ашиглаж байна.',
        );
      }
      if (!mounted) return;
      setState(() => apiBusy = false);
      await _offerDraft();
    } catch (error) {
      if (mounted && revision == _historyRevision) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Оюудентийн системд холбогдож чадсангүй: $error'),
          ),
        );
      }
    } finally {
      if (mounted && revision == _historyRevision && apiBusy)
        setState(() => apiBusy = false);
    }
  }

  Widget _profileMenu({required Widget child}) => PopupMenuButton<String>(
    tooltip: 'Хэрэглэгчийн мэдээлэл',
    onSelected: (value) {
      if (value == 'sign_out') _signOut();
      if (value == 'offline') _useSavedCatalog();
      if (value == 'online') _downloadSales();
      if (value == 'update') _showPosUpdate();
    },
    itemBuilder: (context) => [
      PopupMenuItem<String>(
        enabled: false,
        child: Text('Нэвтэрсэн хэрэглэгч: ${widget.userName}'),
      ),
      if (!localSession && snapshot != null)
        PopupMenuItem<String>(
          key: const ValueKey('sales-offline-toggle'),
          value: usingCache ? 'online' : 'offline',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              usingCache
                  ? Icons.cloud_download_outlined
                  : Icons.cloud_off_outlined,
            ),
            title: Text(
              usingCache
                  ? _t('Серверээс авах', 'Get from backend')
                  : _t('Офлайн ажиллах', 'Work offline'),
            ),
          ),
        ),
      if (!localSession)
        const PopupMenuItem<String>(
          value: 'update',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.download_outlined),
            title: Text('Шинэчлэлт шалгах'),
          ),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem<String>(
        value: 'sign_out',
        child: Row(
          children: [
            Icon(Icons.logout, size: 18),
            SizedBox(width: 10),
            Text('Гарах'),
          ],
        ),
      ),
    ],
    child: child,
  );

  void _signOut() {
    _historyRevision++;
    _endReads();
    _stopMessenger();
    _stopDaily();
    _saveDraft();
    draftReady = false;
    LoanUnlock().clear();
    apiToken = '';
    apiProducts = null;
    apiBranches.clear();
    apiCompanies.clear();
    apiCategories.clear();
    apiCatalog.clear();
    _clearCart();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (_) => false,
    );
  }

  SalesWarehouse? get _salesLocation => SalesWarehouse.forBranch(currentBranch);

  Future<List<Product>> _stockFor(String id, SalesWarehouse? location) async {
    final stock = await _saleStock(_api, id, location);
    return _mergeWarehouseStock(
      apiCatalog,
      stock,
      categories: apiCategories,
      includeCatalogOnly: location == null,
    );
  }

  Future<void> _loadApiStock() async {
    final branch = selectedBranchId;
    if (branch == null) return;
    final next = await _stockFor(branch, _salesLocation);
    if (branch != selectedBranchId || !mounted) return;
    apiProducts = next;
    _clearCart();
  }

  Future<void> _selectApiBranch(StockRow target) async {
    final id = target['id']?.toString();
    if (id == null ||
        id == selectedBranchId ||
        apiBusy ||
        checkoutBusy ||
        printedOrder != null)
      return;
    final previousBranch = selectedBranchId;
    final user = activeDraftUser;
    if (cart.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_t('Салбар солих уу?', 'Switch branch?')),
          content: Text(
            _t(
              '$currentWarehouse салбарын захиалгыг ноорогт хадгална. ${_refName(target)} салбарт тусдаа захиалга нээгдэнэ.',
              'Save this order as a draft for $currentWarehouse and open a separate order for ${_refName(target)}.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_t('Захиалгаа үргэлжлүүлэх', 'Keep order')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_t('Салбар солих', 'Switch branch')),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }

    // Keep the live branch, stock and draft together until the new stock
    // is ready. A failed fetch or draft write must leave the order usable.
    setState(() => apiBusy = true);
    try {
      if (user == null) return;
      _SaleSnapshot next;
      bool cached = _offline;
      try {
        if (_offline) {
          if (!_SaleSnapshot.file(
            user,
            id,
            widget.draftDirectory,
          ).existsSync()) {
            throw const FormatException(
              'Энэ салбарын үлдэгдлийг онлайнаар эхлээд татна уу.',
            );
          }
          next = _SaleSnapshot.read(user, id, widget.draftDirectory);
        } else {
          final rows = await _saleStock(
            _api,
            id,
            SalesWarehouse.forBranch(target),
          );
          next = _SaleSnapshot(
            account: user,
            branch: id,
            downloaded: DateTime.now(),
            branches: apiBranches,
            companies: apiCompanies,
            categories: apiCategories,
            catalog: apiCatalog,
            stock: rows,
          );
        }
      } catch (e) {
        if (localSession ||
            !_canUseCache(e) ||
            !_SaleSnapshot.file(user, id, widget.draftDirectory).existsSync())
          rethrow;
        next = _SaleSnapshot.read(user, id, widget.draftDirectory);
        cached = true;
      }
      if (!mounted ||
          previousBranch != selectedBranchId ||
          user != activeDraftUser ||
          checkoutBusy ||
          printedOrder != null ||
          !_sessionValid)
        return;
      if (cart.isNotEmpty) _saveDraft(strict: true);
      final queue = _queue(user, id).read();
      final stock = next.available(queue);
      if (!cached) next.save(widget.draftDirectory);
      draftReady = false;
      _clearCart();
      selectedBranchId = id;
      _resetSocialPage();
      snapshot = next;
      usingCache = cached;
      localOrders = queue;
      apiProducts = stock;
      _readQueueCounts();
      selectedApiCompanyId = null;
      selectedCategory = 'Бүх бараа';
      _showCompactOrder = false;
      withVat = true;
      invoiceDocument = false;
      invoiceDate = DateTime.now();
      vatAccountController.clear();
      noVatAccountController.clear();
      noteController.clear();
      apiBusy = false;
      _resetSaleSearch();
      await _offerDraft();
    } catch (error) {
      if (mounted) {
        _notice(
          context,
          _t(
            'Салбар сольж чадсангүй: $error',
            'Could not switch branch: $error',
          ),
          failed: true,
        );
      }
    } finally {
      if (mounted) setState(() => apiBusy = false);
    }
  }

  Future<void> _pickInvoiceDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: invoiceDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (selected != null) {
      _editCart(
        () => invoiceDate = DateTime(
          selected.year,
          selected.month,
          selected.day,
          invoiceDate.hour,
          invoiceDate.minute,
        ),
      );
    }
  }

  Map<String, dynamic> _orderBody(
    String invoiceNumber, {
    required bool includeVat,
  }) {
    if (selectedBranchId == null || selectedApiCompanyId == null) {
      throw Exception(
        'Захиалгаа хадгалахаас өмнө салбар, байгууллага сонгоно уу.',
      );
    }
    if (orderMonths != 0 &&
        (!eligibleForLoan ||
            orderMonths < 1 ||
            orderMonths > 60 ||
            parseLoanDate(orderStart) == null)) {
      throw const FormatException(
        'Зээлээр борлуулах эрх, хугацааг шалгана уу.',
      );
    }
    final items = cart.entries.map((entry) {
      final product = products[entry.key];
      final stock = product.apiStock;
      if (_salesLocation case final location?) {
        if (!location.matches(stock['warehouse_name'])) {
          throw FormatException(
            '${location.label} агуулахын барааг сонгоно уу.',
          );
        }
      }
      if (!_hasOrderIds(stock))
        throw Exception('Барааны хувилбар, агуулахыг сонгоно уу.');
      final netPrice = _netPrice(entry.key, includeVat);
      final lineVat = includeVat ? _lineVat(entry.key, entry.value) : 0.0;
      return {
        'productId': stock['product_id'],
        'variantId': stock['variant_id'],
        'warehouseId': stock['warehouse_id'],
        'inInvoiceId': _orderInvoiceId(stock),
        'stockId': ?_orderStockId(stock),
        'netUnitPrice': netPrice,
        'grossUnitPrice': _chargedPrice(entry.key, includeVat),
        'quantity': entry.value,
        'discount': 0,
        'tax': lineVat,
        'note': _dispatchNote(
          lineNotes[entry.key] ?? '',
          lineDispatchFields[entry.key],
          stock: stock,
        ),
      };
    }).toList();
    final invoiceTax = _taxFor(includeVat);
    return {
      'branchId': selectedBranchId,
      'id': '',
      'invoiceNumber': invoiceNumber,
      'requestId': _newOrderRequestId(),
      'companyId': selectedApiCompanyId,
      'isVat': includeVat,
      'tax': invoiceTax,
      'discount': 0,
      'invoiceDate': _formatInvoiceDate(invoiceDate),
      'dueDate': _formatInvoiceDate(invoiceDate).substring(0, 10),
      'total': double.parse(
        (_subtotal(includeVat) + invoiceTax).toStringAsFixed(2),
      ),
      'note': noteController.text.trim(),
      'items': items,
      'vatBankAccountNumber': vatAccountController.text.trim(),
      'noVatBankAccountNumber': noVatAccountController.text.trim(),
      'isLoan': orderMonths > 0,
      'loanMonths': orderMonths,
      'loanStart': orderMonths > 0 ? orderStart : '',
    };
  }

  String _newOrderRequestId() {
    final random = math.Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<String> _sendPrintedOrder(Map<String, dynamic> body) async {
    final response = await _api.post('/order/', SaleQueue.uploadBody(body));
    final data = response['data'];
    final id = body['requestId'];
    final number = data is Map
        ? data['invoiceNumber'] ?? data['invoice_number']
        : null;
    if (data is! Map ||
        (id != null && data['id'] != id) ||
        number is! String ||
        number.trim().isEmpty) {
      throw const FormatException('Сервер захиалгыг баталгаажуулаагүй байна.');
    }
    return number;
  }

  Future<void> _completeSale(String number) async {
    final printedNumber = printedOrder?['invoiceNumber']?.toString();
    printedOrder = null;
    recoveredDraft = false;
    setState(() {
      _clearCart();
      noteController.clear();
    });
    _saveDraft(strict: true);
    _notice(
      context,
      printedNumber == null || printedNumber == number
          ? 'Захиалга хадгалагдлаа · № $number'
          : 'Серверт № $number дугаараар хадгаллаа. Хэвлэсэн № $printedNumber баримтыг шалгана уу.',
    );
    try {
      await _loadApiStock();
    } catch (e) {
      if (mounted)
        _notice(context, 'Үлдэгдлийг шинэчилж чадсангүй: $e', failed: true);
    }
  }

  Future<OutgoingInvoiceNumber> _nextOutgoingInvoiceNumber() async {
    final account = activeDraftUser!;
    if (!_offline) await _numberReady;
    if (!mounted || account != activeDraftUser || !_sessionValid) {
      throw const FormatException('Дахин нэвтэрнэ үү.');
    }
    final config = _registerConfig(account, widget.draftDirectory);
    final shared = config.existsSync()
        ? Directory(jsonDecode(config.readAsStringSync())['path'] as String)
        : null;
    final local = config.parent.parent..createSync(recursive: true);
    final serial = _posFile('sale-sequence', [
      account,
    ], directory: widget.draftDirectory);
    final seed = serial.existsSync()
        ? jsonDecode(serial.readAsStringSync()) as Map
        : null;
    final year = DateTime.now().toUtc().add(const Duration(hours: 8)).year;
    return OutgoingInvoiceNumber.preview(
      [for (final entry in localOrders) entry['body'] as StockRow],
      local: local,
      shared: shared,
      businessYear: year,
      serverSerial: seed?['year'] == year ? seed!['next'] as int : 0,
    );
  }

  Future<void> _pickCompany() async {
    final id = await _chooseCompany(selectedApiCompanyId);
    if (id != null && mounted)
      _editCart(() {
        if (id != selectedApiCompanyId) resetTerms();
        selectedApiCompanyId = id;
      });
  }

  Future<String?> _chooseCompany(String? selectedId) {
    var query = '';
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final matches = apiCompanies
              .where(
                (company) =>
                    company['id'] != null &&
                    (_refName(company).toLowerCase().contains(query) ||
                        (company['register_number'] ??
                                company['registerNumber'] ??
                                '')
                            .toString()
                            .toLowerCase()
                            .contains(query)),
              )
              .toList();
          return AlertDialog(
            title: const Text('Байгууллага сонгох'),
            content: SizedBox(
              width: 430,
              height: 360,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    onChanged: (value) =>
                        update(() => query = value.trim().toLowerCase()),
                    decoration: const InputDecoration(
                      labelText: 'Нэр эсвэл регистрээр хайх',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  Expanded(
                    child: matches.isEmpty
                        ? const Center(child: Text('Байгууллага олдсонгүй.'))
                        : ListView.builder(
                            itemCount: matches.length,
                            itemBuilder: (context, index) {
                              final row = matches[index];
                              final id = row['id'].toString();
                              final register =
                                  (row['register_number'] ??
                                          row['registerNumber'] ??
                                          '')
                                      .toString();
                              return ListTile(
                                title: Text(_refName(row)),
                                subtitle: Text(
                                  register.isEmpty
                                      ? '№$id'
                                      : '$register  ·  №$id',
                                ),
                                selected: id == selectedId,
                                onTap: () => Navigator.pop(context, id),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Болих'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showAddCompanyDialog() async {
    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CompanyForm(api: _api),
    );
    if (values == null || !mounted) return;

    setState(() => apiBusy = true);
    try {
      final decoded = await _api.post('/company', values);
      final companyResponse = await _api.get('/company/ref');
      final companies = _asMapList(companyResponse['data']);
      final created = decoded['data'];
      final createdId = created is Map ? created['id']?.toString() : null;
      final companyName = values['name']?.toString();
      final match = companies.where((company) {
        return company['id']?.toString() == createdId ||
            _refName(company).toLowerCase() == companyName?.toLowerCase();
      }).firstOrNull;
      if (mounted) {
        _editCart(() {
          resetTerms();
          apiCompanies = companies;
          selectedApiCompanyId = match?['id']?.toString() ?? createdId;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('«$companyName» байгууллагыг нэмлээ.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Байгууллага нэмж чадсангүй: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => apiBusy = false);
    }
  }

  void _showLowStockDetails() {
    final groups = lowStockProducts;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Үлдэгдэл багатай бараа · $currentWarehouse'),
        content: SizedBox(
          width: 420,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: groups.length,
            itemBuilder: (_, i) => ListTile(
              title: Text(groups[i].product.name),
              trailing: Text(
                'Үлдэгдэл: ${_stockText(groups[i].branchQuantity)}',
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Хаах'),
          ),
        ],
      ),
    );
  }

  Future<void> _chooseSaleLine(_ProductGroup group) async {
    if (apiBusy) return;
    final options = group.choices(searchQuery.toLowerCase());
    final product = options.length == 1
        ? options.single
        : await showDialog<Product>(
            context: context,
            builder: (_) =>
                _StockOptions(group: group, query: searchQuery, shell: this),
          );
    if (mounted && product != null) _addToCart(products.indexOf(product));
  }

  void _highlightScan(int index) {
    scanTimer?.cancel();
    setState(() => recentScan = index);
    scanTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => recentScan = null);
    });
  }

  int get count => cart.values.fold(0, (a, b) => a + b);

  void _addToCart(int productIndex) {
    if (apiBusy || productIndex < 0 || productIndex >= products.length) return;
    final product = products[productIndex];
    if (!_hasOrderIds(product.apiStock)) {
      _notice(
        context,
        'Энэ бараанд захиалж болох хувилбар, агуулах бүртгэгдээгүй байна.',
        failed: true,
      );
      return;
    }
    _editCart(() => cart[productIndex] = (cart[productIndex] ?? 0) + 1);
  }

  @override
  void dispose() {
    _endReads();
    offlineExpiry?.cancel();
    if (localSession) WidgetsBinding.instance.removeObserver(this);
    _stopMessenger();
    _stopDaily();
    scanTimer?.cancel();
    _searchDebounce?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_readerKey);
    _readerReset?.cancel();
    scanFocus.dispose();
    searchController.dispose();
    noteController.dispose();
    vatAccountController.dispose();
    noVatAccountController.dispose();
    super.dispose();
  }

  Widget _sidebar(BuildContext context, {required bool drawer}) {
    void selectPage(_PosPage next) {
      if (drawer) Navigator.pop(context);
      setState(() {
        if (page != next) _initialChat = null;
        page = next;
        loanCompanyFilter = null;
      });
    }

    return Material(
      color: _rail,
      child: SizedBox(
        width: drawer ? 236 : 200,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: MediaQuery.sizeOf(context).height < 760
                  ? const EdgeInsets.fromLTRB(16, 12, 12, 12)
                  : const EdgeInsets.fromLTRB(16, 20, 12, 20),
              child: const _Brand(onDark: true),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              child: _branchPicker(drawer: drawer),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(19, 6, 0, 12),
              child: Text(
                'ҮНДСЭН ЦЭС',
                style: TextStyle(
                  color: _railMuted,
                  fontSize: 10,
                  letterSpacing: 1.3,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    _NavItem(
                      icon: Icons.point_of_sale_outlined,
                      label: _t('Борлуулалт', 'Point of sale'),
                      selected: page == _PosPage.sales,
                      onTap: () => selectPage(_PosPage.sales),
                    ),
                    if (_hasSales && selectedBranchId != null)
                      _NavItem(
                        icon: Icons.dashboard_outlined,
                        label: _t('Хяналт', 'Overview'),
                        selected: page == _PosPage.overview,
                        onTap: () => selectPage(_PosPage.overview),
                      ),
                    _NavItem(
                      icon: Icons.receipt_long_outlined,
                      label: _t('Зарлага', 'Stock out'),
                      selected: page == _PosPage.invoices,
                      onTap: () => selectPage(_PosPage.invoices),
                    ),
                    _NavItem(
                      icon: Icons.swap_horiz_rounded,
                      label: _t('Шилжүүлэг', 'Transfers'),
                      selected: page == _PosPage.transfers,
                      onTap: () => selectPage(_PosPage.transfers),
                    ),
                    if (!_offline)
                      _NavItem(
                        icon: Icons.forum_outlined,
                        label: _t('AI хариу', 'AI replies'),
                        selected: page == _PosPage.social,
                        onTap: () => selectPage(_PosPage.social),
                      ),
                    _NavSection(
                      _t('ХАРИЛЦАГЧ БА ЗЭЭЛ', 'CUSTOMERS & LOANS'),
                      _customerTint,
                    ),
                    if (!_offline)
                      _NavItem(
                        tint: _customerTint,
                        icon: Icons.people_outline,
                        label: _t('Харилцагч', 'Customers'),
                        selected:
                            page == _PosPage.finance &&
                            financeTab == _FinanceTab.customers,
                        onTap: () {
                          financeTab = _FinanceTab.customers;
                          selectPage(_PosPage.finance);
                        },
                      ),
                    if (!localSession || widget.offlineGrant!.includeLoans)
                      _NavItem(
                        tint: _customerTint,
                        icon: Icons.account_balance_wallet_outlined,
                        label: _t('Зээл', 'Loans'),
                        selected: page == _PosPage.loans,
                        onTap: () => selectPage(_PosPage.loans),
                      ),
                    if (!_offline)
                      _NavSection(_t('САНХҮҮ', 'FINANCE'), _financeTint),
                    if (!_offline)
                      for (final tab in [
                        _FinanceTab.receipts,
                        _FinanceTab.bank,
                        _FinanceTab.closing,
                      ])
                        _NavItem(
                          tint: _financeTint,
                          icon: tab == _FinanceTab.closing
                              ? Icons.lock_clock_outlined
                              : tab.icon,
                          label: _t(tab.label, switch (tab) {
                            _FinanceTab.receipts => 'Payments',
                            _FinanceTab.bank => 'Bank matching',
                            _FinanceTab.customers => 'Customers',
                            _FinanceTab.closing => 'Daily closing',
                          }),
                          selected:
                              page == _PosPage.finance && financeTab == tab,
                          onTap: () {
                            financeTab = tab;
                            selectPage(_PosPage.finance);
                          },
                        ),
                  ],
                ),
              ),
            ),

            const Divider(color: Color(0x353D6478), height: 1),
            if (!_offline)
              _NavItem(
                tint: _financeTint,
                icon: Icons.schedule_send_outlined,
                label: _t('Өдрийн тайлан', 'Daily report'),
                selected: false,
                onTap: () {
                  if (drawer) Navigator.pop(context);
                  _openDailyAgent();
                },
              ),
            _profileMenu(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: MediaQuery.sizeOf(context).height < 760 ? 10 : 18,
                ),
                child: Row(
                  children: [
                    const CircleAvatar(
                      radius: 16,
                      backgroundColor: Color(0xFF254359),
                      child: Icon(
                        Icons.person_outline_rounded,
                        color: _mint,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.userName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            currentWarehouse,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: _railMuted,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.more_vert, color: _railMuted, size: 17),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _listMode = false;
  void _switchLanguage() => setState(() => _mongolian = !_mongolian);
  bool get _canReview =>
      _hasSales &&
      selectedApiCompanyId != null &&
      count > 0 &&
      !apiBusy &&
      !checkoutBusy &&
      printedOrder == null;
  void _reviewTicket() {
    if (!_canReview) return;
    _checkout(
      context,
      includeVat: _ticketVat,
      documentTitle: !_ticketVat
          ? settlementSheetTitle
          : invoiceDocument
          ? 'НӨАТ-тай нэхэмжлэх'
          : _t('Төлбөрийн баримт', 'Receipt'),
    );
  }

  void _focusScan() {
    if (_showCompactOrder) setState(() => _showCompactOrder = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      scanFocus.requestFocus();
      searchController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: searchController.text.length,
      );
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final loanAccount = activeDraftUser;
    final branch = selectedBranchId;
    _PosLoans localLoans() => _PosLoans(
      key: loanView,
      api: _offline ? _LocalOnlyApi() : _api,
      accountId: widget.verifiedProfile && activeDraftUser == widget.accountId
          ? activeDraftUser
          : null,
      access: access,
      server: !_offline && access?.loans == true && access?.payments == true
          ? LoanApi(_api)
          : null,
      products: apiBusy ? const [] : products,
      settingsFile: activeDraftUser == null
          ? null
          : _posFile('loan-settings', [
              activeDraftUser!,
            ], directory: widget.draftDirectory),
      seller: _receiptSeller(currentBranch),
      book: loanBook,
      currentBook: () => loanBook,
      available: activeDraftUser?.isNotEmpty == true,
      readError: loanReadError,
      companies: apiCompanies,
      chooseCompany: _chooseCompany,
      initialCompany: page == _PosPage.finance
          ? (cart.isEmpty ? null : selectedApiCompanyId)
          : loanCompanyFilter,
      save: (next) =>
          mounted &&
          loanAccount != null &&
          activeDraftUser == loanAccount &&
          selectedBranchId == branch &&
          !loanReadError &&
          _storeLoans(next),
    );
    ProductLookup lookup() => _saleIndex.lookup(apiCatalog, branch);
    final compact = MediaQuery.sizeOf(context).width < 1060;
    final lowStock = lowStockProducts;
    return AbsorbPointer(
      absorbing: checkoutBusy || apiBusy,
      child: Scaffold(
        bottomNavigationBar: _statusBar(),
        drawer: compact
            ? Drawer(
                width: 236,
                child: Builder(
                  builder: (context) => _sidebar(context, drawer: true),
                ),
              )
            : null,
        appBar: compact
            ? AppBar(
                toolbarHeight: 54,
                titleSpacing: 0,
                title: page == _PosPage.sales
                    ? Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: LayoutBuilder(
                          builder: (context, size) =>
                              _registerToolbar(size.maxWidth, compact: true),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Row(
                          children: [
                            if (MediaQuery.sizeOf(context).width >= 480)
                              const Expanded(child: _Brand()),
                            Flexible(child: _branchPicker(compact: true)),
                          ],
                        ),
                      ),
              )
            : null,
        body: _withMessengerAlerts(
          Row(
            children: [
              if (!compact) _sidebar(context, drawer: false),
              Expanded(
                child: Column(
                  children: [
                    if (synchronizing)
                      const LinearProgressIndicator(minHeight: 3),
                    if (usingCache && page != _PosPage.loans)
                      Container(
                        width: double.infinity,
                        color: warningSurface,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        child: Text(
                          'Офлайн · ${snapshot == null ? "" : _displayApiDate(snapshot!.downloaded.toIso8601String())} · Хадгалсан үлдэгдэл. Борлуулалтыг энэ компьютерт хадгална.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: warningInk,
                          ),
                        ),
                      ),
                    if (page == _PosPage.invoices && lowStock.isNotEmpty)
                      _GlobalStockWarning(
                        company: currentBusinessName,
                        warehouse: currentWarehouse,
                        count: lowStock.length,
                        onTap: _showLowStockDetails,
                      ),
                    Expanded(
                      child: switch (page) {
                        _PosPage.overview => _InsightsPage(
                          key: ValueKey((
                            activeDraftUser,
                            selectedBranchId,
                            invoiceRevision,
                            _offline,
                          )),
                          load: _shopReport,
                          offline: _offline,
                          onStock: _showLowStockDetails,
                        ),
                        _PosPage.sales => CallbackShortcuts(
                          bindings: {
                            if (!checkoutBusy && printedOrder == null) ...{
                              const SingleActivator(LogicalKeyboardKey.f2):
                                  _focusScan,
                              const SingleActivator(
                                LogicalKeyboardKey.f3,
                              ): () => setState(() {
                                _listMode = !_listMode;
                                _showCompactOrder = false;
                              }),
                              if (!apiBusy && apiCompanies.isNotEmpty)
                                const SingleActivator(LogicalKeyboardKey.f4):
                                    _pickCompany,
                              const SingleActivator(LogicalKeyboardKey.f8):
                                  _openSaleScanner,
                              const SingleActivator(LogicalKeyboardKey.f9):
                                  _reviewTicket,
                            },
                          },
                          child: _salesPage(),
                        ),
                        _PosPage.social => _SocialReplies(
                          key: _socialKey,
                          initialChat: _initialChat,
                          onLinkChanged: _messengerLinkChanged,
                          onViewed: _viewedChat,
                          watchStatus: _watchStatus[selectedBranchId],
                          account: activeDraftUser ?? '',
                          branchId: selectedBranchId ?? '',
                          branchIds: [
                            for (final b in apiBranches) b['id'].toString(),
                          ],
                          messengerVault: _loginVault ?? widget.messengerVault,
                          guard: _messengerGuard,
                          mn: _mongolian,
                          branch: currentWarehouse,
                          location: _salesLocation,
                          photoFile:
                              activeDraftUser == null ||
                                  selectedBranchId == null ||
                                  _salesLocation == null
                              ? null
                              : _posFile('photo-learning', [
                                  selectedBranchId!,
                                  _salesLocation!.name,
                                ], directory: widget.draftDirectory),
                          settings: activeDraftUser == null
                              ? null
                              : _posFile('social-settings', [
                                  activeDraftUser!,
                                ], directory: widget.draftDirectory),
                          loadStock: selectedBranchId == null || !isApiConnected
                              ? null
                              : () => _stockFor(
                                  selectedBranchId!,
                                  _salesLocation,
                                ),
                        ),
                        _PosPage.transfers => BranchTransfersPage(
                          operatorName: widget.userName,
                          key: ValueKey((
                            activeDraftUser,
                            selectedBranchId,
                            _offline,
                            invoiceRevision,
                          )),
                          api: _offline ? null : _api,
                          accountId: activeDraftUser,
                          branchId: selectedBranchId,
                          branches: apiBranches,
                          companies: apiCompanies,
                          directory: widget.draftDirectory,
                          mongolian: _mongolian,
                        ),
                        _PosPage.finance => _FinancePage(
                          key: ValueKey((
                            selectedBranchId,
                            activeDraftUser,
                            financeTab,
                          )),
                          api: _api,
                          branch: selectedBranchId ?? '',
                          branchName: currentWarehouse,
                          branches: apiBranches,
                          companies: apiCompanies,
                          actor: activeDraftUser ?? '',
                          directory: widget.draftDirectory,
                          tab: financeTab,
                          onCustomer: _sellTo,
                          lookup: lookup(),
                          onAgreement:
                              loanAccount == null || loanReadError || apiBusy
                              ? null
                              : () =>
                                    _newPaymentAgreement(context, localLoans()),
                        ),
                        _PosPage.invoices => ZarlagaInvoicePage(
                          key: ValueKey((
                            activeDraftUser,
                            selectedBranchId,
                            invoiceRevision,
                          )),
                          offline: _offline,
                          allowSavedLoanBalances:
                              !loanReadError &&
                              (!localSession ||
                                  widget.offlineGrant!.includeLoans),
                          sessionApi: _api,
                          initialHistory: _initialHistory,
                          lookup: lookup(),
                          localOrders: localOrders,
                          onLocalOpen: _openLocalReceipt,
                          branchId: selectedBranchId,
                          accountId: activeDraftUser,
                          directory: widget.draftDirectory,
                          apiToken: apiToken,
                          branches: apiBranches,
                        ),
                        _PosPage.loans => _LoanWorkspace(
                          key: ValueKey((activeDraftUser, loanCompanyFilter)),
                          access: access,
                          api: _offline ? _LocalOnlyApi() : _api,
                          local: localLoans(),
                        ),
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _salesPage() {
    if (printedOrder != null)
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.print_outlined, size: 32, color: warningInk),
            const SizedBox(height: 8),
            const Text(
              'Хэвлэсэн · Хадгалалт шалгах',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            Text('Баримт № ${printedOrder!['invoiceNumber']}'),
            const Text('Серверт хадгалагдсан эсэхийг шалгана уу.'),
            FilledButton.icon(
              onPressed: apiBusy || checkoutBusy ? null : _reviewPrintedOrder,
              icon: const Icon(Icons.sync),
              label: const Text('Төлөв шалгах'),
            ),
          ],
        ),
      );

    return Column(
      children: [
        if (MediaQuery.sizeOf(context).width >= 1060)
          Container(
            height: 64,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: const BoxDecoration(
              color: panelColor,
              border: Border(bottom: BorderSide(color: lineColor)),
            ),
            child: LayoutBuilder(
              builder: (_, bounds) => _registerToolbar(bounds.maxWidth),
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 740 && constraints.maxHeight >= 390) {
                return Row(
                  children: [
                    Expanded(child: _salesCatalog()),
                    SizedBox(
                      width: (constraints.maxWidth * .365)
                          .clamp(333, 465)
                          .toDouble(),
                      child: _salesOrder(),
                    ),
                  ],
                );
              }
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: SegmentedButton<bool>(
                      segments: [
                        ButtonSegment(
                          value: false,
                          label: Text(_t('Бараа', 'Products')),
                        ),
                        ButtonSegment(
                          value: true,
                          label: Text(
                            _t('Захиалга ($count)', 'Order ($count)'),
                          ),
                        ),
                      ],
                      selected: {_showCompactOrder},
                      onSelectionChanged: (selection) =>
                          setState(() => _showCompactOrder = selection.single),
                    ),
                  ),
                  Expanded(
                    child: _showCompactOrder ? _salesOrder() : _salesCatalog(),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _salesCatalog() {
    final categories = _saleIndex.filter(searchQuery, selectedCategory);
    final visible = categories.visible;
    final ordered = {for (final e in cart.entries) products[e.key]: e.value};
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: searchController,
                  focusNode: scanFocus,
                  onEditingComplete: () {},
                  onSubmitted: _scanSale,
                  autofocus: true,
                  onChanged: _searchChanged,
                  style: const TextStyle(fontSize: 15, color: ink),
                  decoration: InputDecoration(
                    hintText: _t(
                      'Барааны нэр, код эсвэл баркод',
                      'Product, code or barcode',
                    ),
                    hintStyle: const TextStyle(color: muted, fontSize: 13),
                    prefixIcon: IconButton(
                      key: const ValueKey('scan-sale'),
                      tooltip: _t(
                        'QR, баркод уншуулах · F8',
                        'Scan QR or barcode · F8',
                      ),
                      onPressed: _hasSales && printedOrder == null
                          ? _openSaleScanner
                          : null,
                      icon: const Icon(
                        Icons.qr_code_scanner_rounded,
                        color: green,
                        size: 23,
                      ),
                    ),
                    suffixIcon: searchQuery.isEmpty
                        ? const Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [_KeyHint('F2')],
                          )
                        : IconButton(
                            tooltip: _t('Хайлтыг арилгах', 'Clear search'),
                            onPressed: () {
                              _resetSaleSearch();
                              _focusScan();
                            },
                            icon: const Icon(Icons.close, size: 18),
                          ),
                    filled: true,
                    fillColor: panelColor,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 15),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                key: const ValueKey('compare-stock'),
                tooltip: _t(
                  'Агуулахын үлдэгдэл харьцуулах',
                  'Compare warehouse stock',
                ),
                icon: const Icon(Icons.compare_arrows_rounded, color: green),
                onPressed: _hasSales ? _compareWarehouses : null,
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                onPressed: () => setState(() => _listMode = !_listMode),
                style: IconButton.styleFrom(
                  backgroundColor: panelColor,
                  foregroundColor: green,
                  fixedSize: const Size(48, 48),
                  side: const BorderSide(color: lineColor),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                tooltip: _listMode
                    ? _t('Зурагтай харах · F3', 'Grid view · F3')
                    : _t('Жагсаалт · F3', 'List view · F3'),
                icon: Icon(
                  _listMode ? Icons.grid_view_rounded : Icons.view_list_rounded,
                ),
              ),
            ],
          ),
          if (recentScan != null && cart.containsKey(recentScan))
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Уншуулсан: ${products[recentScan!].name} · Сагсанд ${cart[recentScan]} ш',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: green,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 10),
          _SaleCategories(
            catalog: categories,
            translate: _t,
            onChanged: (key) => setState(() => selectedCategory = key),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      apiBusy
                          ? _t('Ачаалж байна…', 'Loading…')
                          : !_hasSales
                          ? _t(
                              'Салбарын бараа ачаалагдаагүй байна.',
                              'Branch stock unavailable.',
                            )
                          : _salesLocation != null && products.isEmpty
                          ? _t(
                              '${_salesLocation!.label} агуулахын бараа олдсонгүй. Агуулахын нэр, үлдэгдлийг шалгана уу.',
                              'No stock identified at ${_salesLocation!.label}. Check the warehouse name and inventory.',
                            )
                          : _t(
                              'Тохирох бараа олдсонгүй',
                              'No matching products',
                            ),
                      style: TextStyle(color: muted, fontSize: 13),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, size) {
                      final columns = _listMode
                          ? 1
                          : math.max(1, (size.maxWidth / 177).floor());
                      return GridView.builder(
                        key: PageStorageKey((_listMode, selectedCategory)),
                        padding: const EdgeInsets.only(bottom: 10, right: 3),
                        itemCount: visible.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisSpacing: _listMode ? 5 : 10,
                          crossAxisSpacing: 10,
                          mainAxisExtent:
                              (_listMode ? 142 : 256) +
                              (MediaQuery.textScalerOf(context).scale(14) - 14)
                                      .clamp(0, 50) *
                                  9,
                        ),
                        itemBuilder: (context, i) => _ProductCard(
                          group: visible[i],
                          inCart: visible[i].lines.fold<int>(
                            0,
                            (sum, p) => sum + (ordered[p] ?? 0),
                          ),
                          listMode: _listMode,
                          mongolian: _mongolian,
                          onTap: () => _chooseSaleLine(visible[i]),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _salesOrder() => Container(
    decoration: const BoxDecoration(
      color: panelColor,
      border: Border(left: BorderSide(color: lineColor)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: const BoxDecoration(color: _rail),
          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
          child: Row(
            children: [
              const Icon(
                Icons.shopping_cart_outlined,
                color: Colors.white,
                size: 19,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _t('Одоогийн захиалга', 'Current order'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: activeSurface,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _t('$count ш', count == 1 ? '1 item' : '$count items'),
                  style: const TextStyle(
                    color: green,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 9),
              IconButton(
                onPressed: cart.isEmpty || apiBusy ? null : _confirmClearOrder,
                icon: const Icon(
                  Icons.delete_outline,
                  color: Colors.white70,
                  size: 19,
                ),
                tooltip: _t('Захиалга цэвэрлэх', 'Clear order'),
              ),
            ],
          ),
        ),
        _customerBar(),
        const Divider(height: 1),
        Expanded(
          child: CustomScrollView(
            slivers: [
              _cartContents(),
              SliverToBoxAdapter(
                child: Material(color: panelColor, child: _orderTotals()),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        ColoredBox(color: const Color(0xFFF2FAF7), child: _registerFooter()),
      ],
    ),
  );

  Future<void> _confirmClearOrder() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_t('Захиалгыг цэвэрлэх үү?', 'Clear this order?')),
        content: Text(
          _t(
            'Сагсан дахь бүх бараа болон мөрийн тэмдэглэлийг арилгана.',
            'All items and their line notes will be removed.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_t('Цуцлах', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_t('Цэвэрлэх', 'Clear')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || apiBusy) return;
    _editCart(_clearCart);
  }

  Widget _cartContents() {
    if (cart.isEmpty)
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 26),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.shopping_cart_outlined, color: muted, size: 25),
              SizedBox(width: 8),
              Flexible(
                child: Text(_t('Захиалга хоосон байна', 'Your order is empty')),
              ),
            ],
          ),
        ),
      );
    final entries = cart.entries.toList();
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      sliver: SliverList.builder(
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final e = entries[index];
          return _CartLine(
            key: ObjectKey(products[e.key]),
            highlighted: recentScan == e.key,
            product: products[e.key],
            quantity: e.value,
            withVat: withVat && !products[e.key].vatExempt,
            price: _chargedPrice(e.key, withVat),
            editPrice: apiBusy ? null : () => _editSalePrice(e.key),
            onMinus: () => _editCart(() {
              if (e.value <= 1) {
                cart.remove(e.key);
                salePrices.remove(e.key);
                lineNotes.remove(e.key);
                lineDispatchFields.remove(e.key);
              } else {
                cart[e.key] = e.value - 1;
              }
            }),
            onPlus: () => _addToCart(e.key),
            fields: lineDispatchFields[e.key],
            editFields: apiBusy || checkoutBusy
                ? null
                : (fields) => _editCart(() {
                    if (fields == _noDispatchFields) {
                      lineDispatchFields.remove(e.key);
                    } else {
                      lineDispatchFields[e.key] = fields;
                    }
                  }),
            note: lineNotes[e.key] ?? '',
            onNoteChanged: (value) => _editCart(() => lineNotes[e.key] = value),
          );
        },
      ),
    );
  }

  Widget _orderTotals() => Padding(
    padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (eligibleForLoan || orderMonths > 0)
          TextButton.icon(
            icon: const Icon(Icons.calendar_month_outlined, size: 17),
            onPressed: apiBusy
                ? null
                : () async {
                    final terms = await _orderTerms(
                      context,
                      orderMonths,
                      orderStart,
                      eligibleForLoan,
                    );
                    if (mounted && terms != null)
                      _editCart(() {
                        orderMonths = terms.$1;
                        orderStart = terms.$2;
                      });
                  },
            label: Text(
              orderMonths > 0
                  ? 'Зээл • $orderMonths сар • $orderStart'
                  : _t('Зээлээр борлуулах', 'Finance sale'),
            ),
          ),
        if (loanBook.forCompany(selectedApiCompanyId).isNotEmpty)
          _BuyerLoans(
            loans: loanBook.forCompany(selectedApiCompanyId),
            onTap: () => setState(() {
              loanCompanyFilter = selectedApiCompanyId;
              page = _PosPage.loans;
            }),
          ),
        const SizedBox(height: 9),
        ExpansionTile(
          dense: true,
          tilePadding: EdgeInsets.zero,
          leading: const Icon(Icons.tune, size: 18, color: muted),
          title: Text(
            _t('Баримтын дэлгэрэнгүй', 'Invoice details'),
            style: const TextStyle(fontSize: 13, color: ink),
          ),
          children: [
            TextField(
              controller: noteController,
              minLines: 1,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: _t('Захиалгын тэмдэглэл', 'Order note'),
                prefixIcon: Icon(Icons.notes_outlined, size: 17),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
            ),
            const SizedBox(height: 9),
            if (_hasSales) ...[
              TextField(
                readOnly: true,
                onTap: _pickInvoiceDate,
                decoration: InputDecoration(
                  labelText: _t('Баримтын огноо', 'Invoice date'),
                  hintText: _formatInvoiceDate(invoiceDate),
                  prefixIcon: const Icon(
                    Icons.calendar_today_outlined,
                    size: 16,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              TextField(
                controller: vatAccountController,
                decoration: InputDecoration(
                  labelText: _t(
                    'НӨАТ-тай төлбөрийн данс',
                    'Bank account with VAT',
                  ),
                ),
              ),
              const SizedBox(height: 7),
              TextField(
                controller: noVatAccountController,
                decoration: InputDecoration(
                  labelText: _t(
                    'НӨАТ-гүй төлбөрийн данс',
                    'Bank account without VAT',
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        if (!_ticketVat)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: activeSurface,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.receipt_long_outlined, size: 16, color: green),
                const SizedBox(width: 6),
                Text(
                  _t(settlementSheetTitle, 'Settlement sheet'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: green,
                  ),
                ),
              ],
            ),
          )
        else
          SegmentedButton<bool>(
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: activeSurface,
              selectedForegroundColor: green,
              textStyle: const TextStyle(
                fontFamily: 'Segoe UI',
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            segments: [
              ButtonSegment(
                value: false,
                label: Text(
                  _t('Төлбөрийн баримт', 'Receipt'),
                  textAlign: TextAlign.center,
                ),
              ),
              ButtonSegment(
                value: true,
                label: Text(_t('Нэхэмжлэх', 'Invoice')),
              ),
            ],
            selected: {invoiceDocument},
            showSelectedIcon: false,
            onSelectionChanged: (v) =>
                _editCart(() => invoiceDocument = v.single),
          ),
      ],
    ),
  );

  Future<void> _checkout(
    BuildContext context, {
    required bool includeVat,
    required String documentTitle,
  }) async {
    if (!_hasSales ||
        selectedBranchId == null ||
        apiBusy ||
        checkoutBusy ||
        printedOrder != null ||
        cart.isEmpty)
      return;
    setState(() => checkoutBusy = true);
    try {
      _saveDraft(strict: true);
      if (recoveredDraft && isApiConnected) {
        final branch = selectedBranchId!;
        List<StockRow> rows;
        try {
          rows = await _saleStock(_api, branch, _salesLocation);
        } on Exception catch (e) {
          if (!_canUseCache(e)) rethrow;
          usingCache = true;
          rows = [for (final p in products) p.apiStock];
        }
        if (!mounted || branch != selectedBranchId) return;
        final byLot = <String, StockRow?>{};
        for (final row in rows) {
          final key = _stockLineKey(row);
          byLot[key] = byLot.containsKey(key) ? null : row;
        }
        for (final entry in cart.entries) {
          final product = products[entry.key];
          final key = _stockLineKey(product.apiStock);
          final match = byLot[key];
          final available = num.tryParse('${match?['quantity']}');
          final originalId = _SaleStockCheck.rowId(product.apiStock);
          if (match == null ||
              available == null ||
              !available.isFinite ||
              available < math.min(product.quantity, entry.value) ||
              (originalId != null &&
                  _SaleStockCheck.rowId(match) != originalId) ||
              Product.fromApi({...product.apiStock, ...match}).price !=
                  product.price) {
            _notice(
              context,
              'Үлдэгдэл эсвэл үнэ өөрчлөгдсөн: ${product.name}. Нооргийг дахин нээж шалгана уу.',
              failed: true,
            );
            return;
          }
        }
      }
      final receiptItems = cart.entries.map((entry) {
        final product = products[entry.key];
        final stock = product.apiStock;
        return {
          'name': product.name,
          if (product.englishName.isNotEmpty)
            'english_name': product.englishName,
          if (product.mongolianName.isNotEmpty)
            'product_mn_name': product.mongolianName,
          if (product.categoryName.isNotEmpty)
            'category_name': product.categoryName,
          if (product.categoryCode.isNotEmpty)
            'category_code': product.categoryCode,
          if (product.warehouseName.isNotEmpty)
            'warehouse_name': product.warehouseName,
          if (product.sectionName.isNotEmpty)
            'section_name': product.sectionName,
          if (product.shelfLabel.isNotEmpty) 'shelf_label': product.shelfLabel,
          'stockKey': _stockLineKey(stock),
          'stockRowId': _SaleStockCheck.rowId(stock),
          'stockAtSale': product.quantity,
          'backorder': entry.value > product.quantity,
          'variant': _receiptVariant(stock),
          'unit': stock['unit_name'] ?? stock['unit_of_measure'],
          'code': product.reference,
          'lot': lineDispatchFields[entry.key]?.lot ?? _stockLot(stock),
          'expiry': lineDispatchFields[entry.key]?.expiry ?? _lotExpiry(stock),
          'quantity': entry.value,
          'unitPrice': _netPrice(entry.key, includeVat),
        };
      }).toList();
      final receiptSubtotal = _subtotal(includeVat);
      final receiptTax = _taxFor(includeVat);
      final receiptTotal = receiptSubtotal + receiptTax;
      final company = apiCompanies.cast<Map<String, dynamic>?>().firstWhere(
        (item) => item?['id']?.toString() == selectedApiCompanyId,
        orElse: () => null,
      );
      final companyName = company == null ? '—' : _refName(company);
      final seller = _receiptSeller(currentBranch);
      // Current /company/ref includes the contact field even when blank.
      // Only older responses need the separate company lookup.
      final buyerPhone = usingCache || company?['contactPhoneNumber'] is String
          ? _receiptText([receiptPhone(company)])
          : await _buyerPhone(
              _api,
              company: company,
              buyerId: selectedApiCompanyId,
            );
      if (!mounted) return;
      final invoice = await _nextOutgoingInvoiceNumber();
      if (!mounted) return;
      final number = invoice.number;
      final body = _orderBody(number, includeVat: includeVat);
      final receipt = _Receipt(
        includeVat: includeVat,
        title: documentTitle,
        number: number,
        seller: seller,
        buyer: companyName,
        phone: buyerPhone,
        register: _receiptText([
          company?['register_number'],
          company?['company_register_number'],
          company?['registerNumber'],
        ]),
        date: _displayApiDate(_formatInvoiceDate(invoiceDate)),
        account: vatAccountController.text,
        lines: receiptItems,
        tax: receiptTax,
        total: receiptTotal,
        note: noteController.text,
      );
      String? manualPhone;
      final printed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReceiptPreview(
          receipt,
          checkout: true,
          beforeOutput: invoice.reserve,
          onPhone: (value) => manualPhone = value,
        ),
      );
      if (printed != true || !mounted) return;
      if (!_sessionValid) return;
      printedOrder = body;
      printedReceipt = receipt.toLocal(manualPhone);
      _saveDraft(strict: true);
      _finishLocalSale();
    } catch (e) {
      if (mounted)
        _notice(
          context,
          printedOrder == null
              ? 'Баримт бэлтгэж чадсангүй: $e'
              : 'Хэвлэсэн баримтын хадгалалтыг шалгана уу: $e',
          failed: true,
        );
    } finally {
      if (mounted) setState(() => checkoutBusy = false);
    }
  }

  Future<void> _reviewPrintedOrder() async {
    final body = printedOrder;
    if (body == null || checkoutBusy) return;
    final number = body['invoiceNumber'].toString();
    setState(() => checkoutBusy = true);
    try {
      if (printedReceipt != null) {
        _finishLocalSale();
        return;
      }
      if (localSession)
        throw const FormatException('Өмнөх баримтыг онлайнаар шалгана уу.');
      final rows = _asMapList(
        await _api.get('/order/list?no_paginate=1&sort=-created_at,-id'),
      );
      final matches = rows
          .where(
            (r) => body['requestId'] != null
                ? r['id'] == body['requestId']
                : (r['invoice_number'] ?? r['invoiceNumber']) == number,
          )
          .toList();
      if (!mounted) return;
      if (matches.length == 1) {
        final details = await _api.orderDetails(
          matches.single['id'].toString(),
        );
        final row = {...matches.single, ...details};
        if (SaleQueue.samePrintedOrder(body, row)) {
          if (mounted)
            await _completeSale(
              (row['invoice_number'] ?? row['invoiceNumber'] ?? number)
                  .toString(),
            );
          return;
        }
      }
      if (!mounted) return;
      final edit = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Баримт № $number'),
          content: Text(
            matches.isEmpty
                ? 'Ижил дугаартай захиалга олдсонгүй. Зарлагын жагсаалтыг шалгаад сагсаа засах эсвэл хадгалахыг дахин оролдоно уу.'
                : 'Дугаар давхцсан боловч захиалгын мэдээлэл тохирсонгүй. Зарлагын жагсаалтыг шалгана уу.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Хаах'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Сагс руу буцах'),
            ),
            if (matches.isEmpty)
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Дахин хадгалах'),
              ),
          ],
        ),
      );
      if (!mounted || edit == null) return;
      if (edit) {
        final savedNumber = await _sendPrintedOrder(body);
        if (mounted) await _completeSale(savedNumber);
      } else {
        printedOrder = null;
        _saveDraft(strict: true);
      }
    } catch (e) {
      if (mounted)
        _notice(context, 'Захиалгыг баталгаажуулж чадсангүй: $e', failed: true);
    } finally {
      if (mounted) setState(() => checkoutBusy = false);
    }
  }
}

class _CompanyForm extends StatefulWidget {
  const _CompanyForm({required this.api});
  final OyudentApi api;
  @override
  State<_CompanyForm> createState() => _CompanyFormState();
}

class _CompanyFormState extends State<_CompanyForm> {
  final registerController = TextEditingController();
  final nameController = TextEditingController();
  final addressController = TextEditingController();
  final phoneController = TextEditingController();
  final emailController = TextEditingController();
  bool isPerson = false, allowLoan = true, lookingUp = false;
  String? issue;
  int request = 0;

  Future<void> lookup() async {
    final reg = registerController.text.trim();
    if (reg.isEmpty || lookingUp) return;
    final current = ++request;
    final oldName = nameController.text;
    setState(() {
      lookingUp = true;
      issue = null;
    });
    try {
      final name = await widget.api.companyNameByRegister(reg);
      if (mounted && current == request && nameController.text == oldName)
        nameController.text = name;
    } catch (error) {
      if (mounted && current == request)
        setState(() => issue = error.toString());
    } finally {
      if (mounted && current == request) setState(() => lookingUp = false);
    }
  }

  @override
  void dispose() {
    for (final controller in [
      registerController,
      nameController,
      addressController,
      phoneController,
      emailController,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Байгууллага нэмэх'),
    content: SizedBox(
      width: 430,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: registerController,
              onChanged: (_) => setState(() {
                request++;
                lookingUp = false;
                issue = null;
              }),
              onSubmitted: (_) => lookup(),
              decoration: InputDecoration(
                errorText: issue,
                suffixIcon: IconButton(
                  tooltip: 'Регистрээр хайх',
                  onPressed: lookingUp || registerController.text.trim().isEmpty
                      ? null
                      : lookup,
                  icon: lookingUp
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.search),
                ),
                labelText: 'Регистрийн дугаар',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Байгууллагын нэр *',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: addressController,
              decoration: const InputDecoration(labelText: 'Хаяг'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: phoneController,
              decoration: const InputDecoration(labelText: 'Утас'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: emailController,
              decoration: const InputDecoration(
                labelText: 'Цахим шуудан (заавал биш)',
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Хувь хүн'),
              value: isPerson,
              onChanged: (value) => setState(() => isPerson = value ?? false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Зээлээр борлуулахыг зөвшөөрөх'),
              value: allowLoan,
              onChanged: (value) => setState(() => allowLoan = value ?? false),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Болих'),
      ),
      FilledButton(
        onPressed: () {
          if (nameController.text.trim().isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Байгууллагын нэрийг оруулна уу.')),
            );
            return;
          }
          Navigator.pop(context, {
            'register_number': registerController.text.trim(),
            'name': nameController.text.trim(),
            'address': addressController.text.trim(),
            'contact_phone_number': phoneController.text.trim(),
            'email': emailController.text.trim(),
            'is_person': isPerson,
            'is_loan': allowLoan,
          });
        },
        style: FilledButton.styleFrom(backgroundColor: green),
        child: const Text('Байгууллага хадгалах'),
      ),
    ],
  );
}
