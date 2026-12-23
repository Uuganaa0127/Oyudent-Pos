part of '../main.dart';

enum _PosPage { sales, invoices, loans, finance }

class PosShell extends StatefulWidget {
  final String initialToken;
  final String userName;
  final LoanAccess? loanAccess;
  final String? accountId;
  final Directory? draftDirectory;
  const PosShell({
    super.key,
    this.accountId,
    this.loanAccess,
    this.draftDirectory,
    required this.initialToken,
    this.userName = 'Оюудентийн хэрэглэгч',
  });
  @override
  State<PosShell> createState() => _PosShellState();
}

class _PosShellState extends State<PosShell> {
  bool _mongolian = true;
  bool _showCompactOrder = false;

  String _t(String mongolian, String english) =>
      _mongolian ? mongolian : english;

  static const lowStockThreshold = 5;
  OyudentApi get _api => OyudentApi(apiToken);
  void _resetSaleSearch() {
    _searchDebounce?.cancel();
    searchController.clear();
    setState(() => searchQuery = '');
  }

  _PosRelease? availableUpdate;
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
    loanCompanyFilter = null;
    loanBook = LoanBook([]);
    loanReadError = false;
    try {
      final file = loanFile;
      if (file != null && file.existsSync())
        loanBook = LoanBook.restore(file.readAsStringSync());
    } catch (_) {
      loanReadError = true;
    }
  }

  bool _storeLoans(LoanBook next) {
    try {
      final file = loanFile;
      if (file == null) throw const FileSystemException();
      _writeLocal(file, next.toJson());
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
  Timer? _searchDebounce;
  late final scanFocus = FocusNode(
    onKeyEvent: (_, event) {
      // A Tab suffix should still navigate normally for ordinary text searches.
      if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.tab) {
        final code = searchController.text.trim();
        if (code.isNotEmpty && products.any((p) => p.barcode.trim() == code)) {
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
    _searchDebounce = Timer(const Duration(milliseconds: 80), () {
      if (mounted && searchController.text == value) {
        _applySearch(value);
      }
    });
  }

  late String? activeDraftUser = widget.accountId;
  Map<String, dynamic>? printedOrder;
  bool checkoutBusy = false;
  bool invoiceDocument = false;
  Product? recentScan;
  Timer? scanTimer;
  bool draftReady = false, recoveredDraft = false;
  void _editCart(VoidCallback change) {
    setState(change);
    _saveDraft();
  }

  String selectedCategory = 'Бүх бараа';
  String searchQuery = '';
  bool withVat = true;
  bool apiBusy = false;
  late String apiToken = widget.initialToken;
  String? selectedBranchId;
  int branchPickerRevision = 0;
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
  final Map<int, double> salePrices = {};

  double _salePrice(int index) =>
      salePrices[index] ?? products[index].price.toDouble();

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
    final price = await showDialog<double>(
      context: context,
      builder: (_) => _SalePriceDialog(
        product: product,
        price: _salePrice(index),
        withVat: withVat,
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
    noteController.addListener(_saveDraft);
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
  List<Product>? _groupedSource;
  List<_ProductGroup> _groups = [];
  List<_ProductGroup> get productGroups {
    if (!identical(_groupedSource, products)) {
      _groupedSource = products;
      _groups = _ProductGroup.byProduct(products);
    }
    return _groups;
  }

  List<MapEntry<String, String>> get categoryOptions {
    final options = <MapEntry<String, String>>[];
    for (final category in apiCategories) {
      final code = (category['code'] ?? category['id'] ?? '').toString();
      final name =
          (category['name'] ??
                  category['mn_name'] ??
                  category['additional'] ??
                  '')
              .toString();
      if (name.trim().isNotEmpty)
        options.add(MapEntry(code.isEmpty ? name : code, name));
    }
    if (options.isEmpty) {
      final seen = <String>{};
      for (final product in products) {
        final name = product.categoryName.trim();
        if (name.isNotEmpty &&
            seen.add(
              product.categoryCode.isEmpty ? name : product.categoryCode,
            )) {
          options.add(
            MapEntry(
              product.categoryCode.isEmpty ? name : product.categoryCode,
              name,
            ),
          );
        }
      }
    }
    return [const MapEntry('Бүх бараа', 'Бүх бараа'), ...options];
  }

  double _lineAmount(int index, int quantity, {bool withTax = false}) =>
      double.parse(
        (_salePrice(index) * quantity * (withTax ? 1.1 : 1)).toStringAsFixed(2),
      );
  double get total =>
      cart.entries.fold(0.0, (sum, e) => sum + _lineAmount(e.key, e.value));
  double _lineVat(int index, int quantity) => double.parse(
    (_lineAmount(index, quantity, withTax: true) - _lineAmount(index, quantity))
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

  bool get isApiConnected => apiToken.isNotEmpty && apiProducts != null;
  List<_ProductGroup> get lowStockProducts => productGroups
      .where((group) => group.branchQuantity <= lowStockThreshold)
      .toList();

  Future<void> _showApiConnection() async {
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
    activeDraftUser = null;
    access = null;
    _restoreLoans();
    await _connectApi(token);
  }

  Future<void> _connectApi(String token) async {
    draftReady = false;
    setState(() {
      _clearCart();
      apiToken = token;
      apiProducts = null;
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
        if (profile is LoanRow) access = LoanAccess(profile);
        if (profile is Map)
          activeDraftUser =
              (profile['id'] ?? profile['username'] ?? profile['email'])
                  ?.toString();
        if (mounted) setState(_restoreLoans);
      }
      final responses = await Future.wait([
        _api.get('/company/ref'),
        _api.get('/branch/ref'),
        _api.get('/ref-data/PRODUCT_CATEGORY'),
        _api.get('/product/list?no_paginate=1&sort=-created_at,-id'),
      ]);
      apiCompanies = _asMapList(responses[0]['data']);
      apiBranches = _asMapList(responses[1]['data']);
      apiCategories = _asMapList(responses[2]['data']);
      apiCatalog = _asMapList(responses[3]);
      selectedApiCompanyId ??= apiCompanies.isEmpty
          ? null
          : apiCompanies.first['id']?.toString();
      selectedBranchId ??= apiBranches.isEmpty
          ? null
          : apiBranches.first['id']?.toString();
      selectedCategory = 'Бүх бараа';
      if (selectedBranchId != null) {
        await _loadApiStock();
        if (mounted) await _offerDraft();
      }
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Оюудентийн системд холбогдож чадсангүй: $error'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => apiBusy = false);
    }
  }

  Widget _profileMenu({required Widget child}) => PopupMenuButton<String>(
    tooltip: 'Хэрэглэгчийн мэдээлэл',
    onSelected: (value) {
      if (value == 'sign_out') _signOut();
      if (value == 'update') _showPosUpdate(context);
    },
    itemBuilder: (context) => [
      PopupMenuItem<String>(
        enabled: false,
        child: Text('Нэвтэрсэн хэрэглэгч: ${widget.userName}'),
      ),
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
    _saveDraft();
    draftReady = false;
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

  Future<void> _loadApiStock() async {
    final branch = selectedBranchId;
    if (branch == null) return;
    final stock = await _branchStocks(_api, branch);
    apiProducts = _mergeWarehouseStock(apiCatalog, stock);
    _clearCart();
  }

  Future<void> _selectApiBranch(String? id) async {
    if (id == null || id == selectedBranchId || apiBusy) return;
    final previousBranchId = selectedBranchId;
    if (count > 0) {
      final clearCurrentOrder = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Салбар солих уу?'),
          content: const Text(
            'Өөр агуулахын бараа холилдохоос сэргийлж одоогийн захиалгыг цэвэрлэнэ.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Захиалгаа үргэлжлүүлэх'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Салбар солих'),
            ),
          ],
        ),
      );
      if (clearCurrentOrder != true || !mounted) {
        if (mounted) setState(() => branchPickerRevision++);
        return;
      }
    }
    _saveDraft();
    draftReady = false;
    setState(() {
      selectedBranchId = id;
      apiBusy = true;
    });
    try {
      await _loadApiStock();
      noteController.clear();
      invoiceDate = DateTime.now();
      if (mounted) await _offerDraft();
    } catch (error) {
      if (mounted) {
        setState(() {
          selectedBranchId = previousBranchId;
          draftReady = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Салбарын мэдээллийг ачаалж чадсангүй: $error'),
          ),
        );
      }
    }
    if (mounted) {
      setState(() {
        apiBusy = false;
      });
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
      if (!_hasOrderIds(stock))
        throw Exception('Барааны хувилбар, агуулахыг сонгоно уу.');
      final netPrice = _salePrice(entry.key);
      final lineVat = includeVat ? _lineVat(entry.key, entry.value) : 0.0;
      return {
        'productId': stock['product_id'],
        'variantId': stock['variant_id'],
        'warehouseId': stock['warehouse_id'],
        'inInvoiceId': _orderInvoiceId(stock),
        'netUnitPrice': netPrice,
        'grossUnitPrice': double.parse(
          (includeVat ? netPrice * 1.1 : netPrice).toStringAsFixed(8),
        ),
        'quantity': entry.value,
        'discount': 0,
        'tax': lineVat,
        'note': _dispatchNote(
          lineNotes[entry.key] ?? '',
          lineDispatchFields[entry.key],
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
      'total': double.parse((total + invoiceTax).toStringAsFixed(2)),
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
    final response = await _api.post('/order/', body);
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
    _rememberBasket();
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

  Future<String> _nextOutgoingInvoiceNumber(DateTime date) async {
    String two(int value) => value.toString().padLeft(2, '0');
    final datePrefix = '${date.year}${two(date.month)}${two(date.day)}';
    final pattern = RegExp('^${RegExp.escape(datePrefix)}-001/(\\d+)/01\$');
    final response = await _api.get(
      '/order/list?no_paginate=1&sort=-created_at,-id',
    );
    var highest = 0;
    for (final order in _asMapList(response)) {
      final number = (order['invoice_number'] ?? order['invoiceNumber'] ?? '')
          .toString();
      final match = pattern.firstMatch(number);
      final sequence = match == null ? null : int.tryParse(match.group(1)!);
      if (sequence != null && sequence > highest) highest = sequence;
    }
    final serial = (highest + 1).toString().padLeft(3, '0');
    return '$datePrefix-001/$serial/01';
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
                                subtitle: register.isEmpty
                                    ? null
                                    : Text(register),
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

  List<_ProductGroup> get visibleGroups {
    final query = searchQuery.toLowerCase();
    return productGroups.where((group) {
      final p = group.product;
      return (selectedCategory == 'Бүх бараа' ||
              p.categoryCode == selectedCategory ||
              p.categoryName.toLowerCase() == selectedCategory.toLowerCase()) &&
          group.matches(query);
    }).toList();
  }

  Future<void> _chooseSaleLine(_ProductGroup group) async {
    if (apiBusy) return;
    final options = group.choices(searchQuery.toLowerCase());
    final product = options.length == 1
        ? options.single
        : await showDialog<Product>(
            context: context,
            builder: (_) => _StockOptions(group: group, query: searchQuery),
          );
    if (mounted && product != null && products.contains(product))
      _addToCart(product);
  }

  void _highlightScan(Product product) {
    scanTimer?.cancel();
    setState(() => recentScan = product);
    scanTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => recentScan = null);
    });
  }

  int get count => cart.values.fold(0, (a, b) => a + b);

  void _addToCart(Product product) {
    final productIndex = products.indexOf(product);
    if (apiBusy || productIndex < 0) return;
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
    scanTimer?.cancel();
    _searchDebounce?.cancel();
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
        page = next;
        loanCompanyFilter = null;
      });
    }

    return Container(
      width: 220,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [deepSpace, deepSpaceMid, inputSurface],
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x220A1424),
            blurRadius: 24,
            offset: Offset(8, 0),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(22, 26, 16, 34),
            child: _Brand(),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (apiBranches.isNotEmpty) ...[
                  const Text(
                    'САЛБАР / АГУУЛАХ',
                    style: TextStyle(
                      color: aquaGlow,
                      fontSize: 9,
                      letterSpacing: 1.1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 7),
                  _ReferenceDropdown(
                    key: ValueKey('$selectedBranchId:$branchPickerRevision'),
                    initialValue: selectedBranchId,
                    dropdownColor: deepSpaceMid,
                    style: const TextStyle(color: ink, fontSize: 11),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: panelColor,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 1,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    items: apiBranches
                        .map(
                          (branch) => DropdownMenuItem(
                            value: branch['id']?.toString(),
                            child: Text(
                              _refName(branch),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: apiBusy ? null : _selectApiBranch,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    currentWarehouse,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, fontSize: 9),
                  ),
                ],
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(22, 0, 0, 12),
            child: Text(
              'ҮНДСЭН ЦЭС',
              style: TextStyle(
                color: aquaGlow,
                fontSize: 10,
                letterSpacing: 1.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                _NavItem(
                  icon: Icons.point_of_sale_outlined,
                  label: _t('Борлуулалт', 'Point of sale'),
                  selected: page == _PosPage.sales,
                  onTap: () => selectPage(_PosPage.sales),
                ),
                _NavItem(
                  icon: Icons.receipt_long_outlined,
                  label: _t('Зарлага', 'Stock out'),
                  selected: page == _PosPage.invoices,
                  onTap: () => selectPage(_PosPage.invoices),
                ),
                _NavItem(
                  icon: Icons.account_balance_wallet_outlined,
                  label: _t('Зээл', 'Loans'),
                  selected: page == _PosPage.loans,
                  onTap: () => selectPage(_PosPage.loans),
                ),
                for (final tab in _FinanceTab.values)
                  _NavItem(
                    icon: tab.icon,
                    label: _t(tab.label, switch (tab) {
                      _FinanceTab.receipts => 'Payments',
                      _FinanceTab.bank => 'Bank matching',
                      _FinanceTab.customers => 'Customers',
                      _FinanceTab.closing => 'Daily closing',
                    }),
                    selected: page == _PosPage.finance && financeTab == tab,
                    onTap: () {
                      financeTab = tab;
                      selectPage(_PosPage.finance);
                    },
                  ),
              ],
            ),
          ),

          _profileMenu(
            child: Container(
              margin: const EdgeInsets.all(14),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: panelColor,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 17,
                    backgroundColor: aquaGlow,
                    child: Text(
                      'OY',
                      style: TextStyle(
                        color: deepSpace,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.userName,
                          style: TextStyle(
                            color: ink,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          isApiConnected
                              ? currentWarehouse
                              : 'Холбогдож байна…',
                          style: TextStyle(color: muted, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 1060;
    final lowStock = lowStockProducts;
    return AbsorbPointer(
      absorbing: checkoutBusy,
      child: Scaffold(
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
                toolbarHeight: 44,
                title: _shortWindow && page == _PosPage.sales
                    ? Text(currentWarehouse, overflow: TextOverflow.ellipsis)
                    : const _Brand(),
                actions: [
                  if (_shortWindow && page == _PosPage.sales) _salesActions(),
                ],
              )
            : null,
        body: Row(
          children: [
            if (!compact) _sidebar(context, drawer: false),
            Expanded(
              child: Column(
                children: [
                  if (page != _PosPage.loans &&
                      page != _PosPage.finance &&
                      lowStock.isNotEmpty)
                    _GlobalStockWarning(
                      company: currentBusinessName,
                      warehouse: currentWarehouse,
                      count: lowStock.length,
                      onTap: _showLowStockDetails,
                    ),
                  Expanded(
                    child: switch (page) {
                      _PosPage.sales => _salesPage(),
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
                      ),
                      _PosPage.invoices => ZarlagaInvoicePage(
                        key: ValueKey(activeDraftUser),
                        accountId: activeDraftUser,
                        directory: widget.draftDirectory,
                        apiToken: apiToken,
                        branches: apiBranches,
                      ),
                      _PosPage.loans => _LoanWorkspace(
                        key: ValueKey(activeDraftUser),
                        access: access,
                        api: _api,
                        showLocal: loanCompanyFilter != null,
                        local: _PosLoans(
                          book: loanBook,
                          available: activeDraftUser?.isNotEmpty == true,
                          readError: loanReadError,
                          companies: apiCompanies,
                          chooseCompany: _chooseCompany,
                          initialCompany: loanCompanyFilter,
                          save: _storeLoans,
                        ),
                      ),
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _shortWindow =>
      MediaQuery.sizeOf(context).width < 1060 &&
      MediaQuery.sizeOf(context).height < 540;

  Widget _salesActions() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      TextButton(
        onPressed: () => setState(() => _mongolian = !_mongolian),
        child: Text(_t('English', 'Монгол')),
      ),
      if (availableUpdate != null)
        IconButton(
          icon: const Icon(Icons.download),
          tooltip: 'Шинэ хувилбар татах',
          onPressed: () => _showPosUpdate(context, release: availableUpdate),
        ),
      _ConnectionPill(
        connected: isApiConnected,
        mongolian: _mongolian,
        loading: apiBusy,
        onTap: _showApiConnection,
      ),
      const SizedBox(width: 15),

      _profileMenu(
        child: const CircleAvatar(
          radius: 16,
          backgroundColor: activeSurface,
          child: Text(
            'O',
            style: TextStyle(
              color: green,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    ],
  );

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
        if (!_shortWindow)
          _TopBar(
            title: _t('Борлуулалт', 'Point of sale'),
            subtitle: currentBusinessName == currentWarehouse
                ? currentWarehouse
                : '$currentBusinessName · $currentWarehouse',
            trailing: _salesActions(),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 740 && constraints.maxHeight >= 390) {
                return Row(
                  children: [
                    Expanded(child: _salesCatalog()),
                    SizedBox(
                      width: MediaQuery.sizeOf(context).width >= 1150
                          ? 375
                          : 318,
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
    final visible = visibleGroups;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 50,
                  decoration: BoxDecoration(
                    color: panelColor,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: TextField(
                    controller: searchController,
                    focusNode: scanFocus,
                    onEditingComplete: () {}, // Keep focus between scans.
                    onSubmitted: _scanSale,
                    autofocus: true,
                    onChanged: _searchChanged,
                    decoration: InputDecoration(
                      hintText: _t(
                        'Барааны нэр, код эсвэл баркод',
                        'Product, code or barcode',
                      ),
                      prefixIcon: Icon(Icons.search, size: 19),
                      suffixIcon: searchQuery.isEmpty
                          ? null
                          : IconButton(
                              tooltip: _t('Хайлтыг арилгах', 'Clear search'),
                              onPressed: _resetSaleSearch,
                              icon: const Icon(Icons.close, size: 17),
                            ),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (recentScan != null &&
              cart.containsKey(products.indexOf(recentScan!)))
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Уншуулсан: ${recentScan!.name} · Сагсанд ${cart[products.indexOf(recentScan!)]} ш',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: green,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          _categoryChips(),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                searchQuery.isNotEmpty
                    ? _t('Хайлтын үр дүн', 'Search results')
                    : selectedCategory == 'Бүх бараа'
                    ? _t('Бүх бараа', 'All items')
                    : selectedCategory,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const Spacer(),
              Text(
                _t('${visible.length} бараа', '${visible.length} products'),
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      apiBusy
                          ? _t('Ачаалж байна…', 'Loading…')
                          : !isApiConnected
                          ? _t(
                              'Салбарын бараа ачаалагдаагүй байна.',
                              'Branch stock unavailable.',
                            )
                          : _t(
                              'Тохирох бараа олдсонгүй',
                              'No matching products',
                            ),
                      style: TextStyle(color: muted, fontSize: 13),
                    ),
                  )
                : GridView.builder(
                    itemCount: visible.length,
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 230,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          mainAxisExtent: 190,
                        ),
                    itemBuilder: (context, i) => _ProductCard(
                      group: visible[i],
                      mongolian: _mongolian,
                      onTap: () => _chooseSaleLine(visible[i]),
                    ),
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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _t('Одоогийн захиалга', 'Current order'),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: ink,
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
                icon: const Icon(Icons.delete_outline, color: muted, size: 19),
                tooltip: _t('Захиалга цэвэрлэх', 'Clear order'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: CustomScrollView(
            slivers: [
              _cartContents(),
              if (cart.isNotEmpty)
                SliverToBoxAdapter(
                  child: TextButton.icon(
                    onPressed: apiBusy ? null : _suggest,
                    icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                    label: Text(_t('Хамт санал болгох', 'Suggest products')),
                  ),
                ),
              SliverToBoxAdapter(
                child: Material(color: panelColor, child: _orderTotals()),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        _checkoutFooter(),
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

  Widget _categoryChips() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: categoryOptions
          .map(
            (option) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _CategoryChip(
                label: option.key == 'Бүх бараа'
                    ? _t('Бүх бараа', 'All items')
                    : option.value,
                active: selectedCategory == option.key,
                onTap: () => setState(() => selectedCategory = option.key),
              ),
            ),
          )
          .toList(),
    ),
  );

  Widget _cartContents() {
    if (cart.isEmpty)
      return SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.shopping_bag_outlined, color: muted),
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
            highlighted: identical(recentScan, products[e.key]),
            product: products[e.key],
            quantity: e.value,
            withVat: withVat,
            price: withVat ? _salePrice(e.key) * 1.1 : _salePrice(e.key),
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
            onPlus: () => _addToCart(products[e.key]),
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
    padding: const EdgeInsets.all(18),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _t('Худалдан авагч байгууллага', 'Customer'),
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ),
            IconButton(
              tooltip: _t('Байгууллага нэмэх', 'Add company'),
              visualDensity: VisualDensity.compact,
              onPressed: apiBusy ? null : _showAddCompanyDialog,
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 17),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (apiCompanies.isNotEmpty)
          OutlinedButton.icon(
            onPressed: apiBusy ? null : _pickCompany,
            icon: const Icon(Icons.search, size: 18),
            label: Text(
              apiCompanies
                      .where(
                        (row) => row['id']?.toString() == selectedApiCompanyId,
                      )
                      .map(_refName)
                      .firstOrNull ??
                  _t('Байгууллага сонгох', 'Select customer'),
              overflow: TextOverflow.ellipsis,
            ),
          )
        else
          Text(
            _t(
              'Байгууллага олдсонгүй. + товчоор нэмнэ үү.',
              'No companies found. Use + to add one.',
            ),
          ),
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
          title: Text(_t('Баримтын дэлгэрэнгүй', 'Invoice details')),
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
            if (isApiConnected) ...[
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
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              _t('Завсрын дүн', 'Subtotal'),
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const Spacer(),
            Text(
              '₮${_receiptMoney(total)}',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              _t('НӨАТ (10%)', 'VAT (10%)'),
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const Spacer(),
            Text(
              '₮${_receiptMoney(vat)}',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(
              value: false,
              label: Text(_t('Төлбөрийн баримт', 'Receipt')),
            ),
            ButtonSegment(value: true, label: Text(_t('Нэхэмжлэх', 'Invoice'))),
          ],
          selected: {invoiceDocument},
          showSelectedIcon: false,
          onSelectionChanged: (v) =>
              _editCart(() => invoiceDocument = v.single),
        ),
      ],
    ),
  );

  Widget _checkoutFooter() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 5,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _VatChoice(
              label: _t('НӨАТ-тай', 'With VAT'),
              selected: withVat,
              onTap: () => _editCart(() => withVat = true),
            ),

            _VatChoice(
              label: _t('НӨАТ-гүй', 'Without VAT'),
              selected: !withVat,
              onTap: () => _editCart(() => withVat = false),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                _t('Нийт төлөх', 'Total due'),
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (count > 0)
              Padding(
                padding: EdgeInsets.only(right: 8),
                child: Text(
                  _t('Ноорог', 'Draft'),
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ),
            Text(
              '₮${_receiptMoney(total + vat)}',
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          height: 42,
          child: FilledButton.icon(
            onPressed: !isApiConnected || count == 0 || apiBusy || checkoutBusy
                ? null
                : () => _checkout(
                    context,
                    includeVat: withVat,
                    documentTitle: invoiceDocument
                        ? (withVat
                              ? 'НӨАТ-тай нэхэмжлэх'
                              : 'НӨАТ-гүй нэхэмжлэх')
                        : _t('Төлбөрийн баримт', 'Receipt'),
                  ),
            icon: const Icon(Icons.receipt_long_outlined),
            label: Text(_t('Баримт шалгах', 'Review order')),
          ),
        ),
      ],
    ),
  );

  Future<void> _checkout(
    BuildContext context, {
    required bool includeVat,
    required String documentTitle,
  }) async {
    if (!isApiConnected ||
        selectedBranchId == null ||
        apiBusy ||
        checkoutBusy ||
        printedOrder != null ||
        cart.isEmpty)
      return;
    setState(() => checkoutBusy = true);
    try {
      _saveDraft(strict: true);
      if (recoveredDraft) {
        final branch = selectedBranchId!;
        final rows = await _branchStocks(_api, branch);
        if (!mounted || branch != selectedBranchId) return;
        for (final entry in cart.entries) {
          final product = products[entry.key];
          final key = _stockLineKey(product.apiStock);
          final matches = rows.where((r) => _stockLineKey(r) == key).toList();
          if (matches.length != 1 ||
              (num.tryParse('${matches.first['quantity']}') ?? 0) <
                  entry.value ||
              Product.fromApi({...product.apiStock, ...matches.first}).price !=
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
          'variant': _receiptVariant(stock),
          'unit': stock['unit_name'] ?? stock['unit_of_measure'],
          'code': product.reference,
          'lot': lineDispatchFields[entry.key]?.lot ?? _stockLot(stock),
          'expiry': lineDispatchFields[entry.key]?.expiry ?? _lotExpiry(stock),
          'quantity': entry.value,
          'unitPrice': _salePrice(entry.key),
        };
      }).toList();
      final receiptSubtotal = total;
      final receiptTax = _taxFor(includeVat);
      final receiptTotal = receiptSubtotal + receiptTax;
      final company = apiCompanies.cast<Map<String, dynamic>?>().firstWhere(
        (item) => item?['id']?.toString() == selectedApiCompanyId,
        orElse: () => null,
      );
      final companyName = company == null ? '—' : _refName(company);
      final seller = _receiptSeller(currentBranch);
      final buyerPhone = await _buyerPhone(
        _api,
        company: company,
        buyerId: selectedApiCompanyId,
      );
      if (!mounted) return;
      final number = await _nextOutgoingInvoiceNumber(invoiceDate);
      if (!mounted) return;
      final body = _orderBody(number, includeVat: includeVat);
      final receipt = _Receipt(
        title: documentTitle,
        number: number,
        seller: seller,
        buyer: companyName,
        phone: buyerPhone,
        register:
            (company?['register_number'] ??
                    company?['company_register_number'] ??
                    '')
                .toString(),
        date: _displayApiDate(_formatInvoiceDate(invoiceDate)),
        account:
            (includeVat ? vatAccountController : noVatAccountController).text,
        lines: receiptItems,
        tax: receiptTax,
        total: receiptTotal,
        note: noteController.text,
      );
      final printed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReceiptPreview(receipt, checkout: true),
      );
      if (printed != true || !mounted) return;
      printedOrder = body;
      _saveDraft(strict: true);
      late final String savedNumber;
      try {
        savedNumber = await _sendPrintedOrder(body);
      } on OyudentApiException catch (error) {
        if (error.status == 422 && mounted) {
          setState(() => printedOrder = null);
          _saveDraft(strict: true);
        }
        rethrow;
      }
      if (mounted) await _completeSale(savedNumber);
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
        if (_samePrintedOrder(body, row)) {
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

  bool _samePrintedOrder(Map<String, dynamic> body, Map<String, dynamic> row) {
    String signature(Map line, bool saved) {
      final lot = saved
          ? _orderInvoiceId(Map<String, dynamic>.from(line))
          : line['inInvoiceId'];
      return jsonEncode([
        for (final key
            in saved
                ? ['product_id', 'variant_id', 'warehouse_id']
                : ['productId', 'variantId', 'warehouseId'])
          line[key]?.toString(),
        lot?.toString() ?? '',
        _readDispatchNote(line['note']).fields.expiry,
        _readDispatchNote(line['note']).fields.lot,
        _orderNumber(line['quantity']),
        _orderNumber(
          saved
              ? (line['gross_unit_price'] ?? line['unit_price'])
              : line['grossUnitPrice'],
        ).toStringAsFixed(2),
      ]);
    }

    final expected = [for (final l in body['items']) signature(l, false)]
      ..sort();
    final actual = [
      for (final l in _asMapList(row['items'])) signature(l, true),
    ]..sort();
    return row['branch_id']?.toString() == body['branchId']?.toString() &&
        row['company_id']?.toString() == body['companyId']?.toString() &&
        (_orderNumber(
                      row['total_gross'] ?? row['total_amount'] ?? row['total'],
                    ) -
                    _orderNumber(body['total']))
                .abs() <
            0.01 &&
        jsonEncode(expected) == jsonEncode(actual);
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
