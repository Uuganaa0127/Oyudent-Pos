part of '../main.dart';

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
    this.initialToken = '',
    this.userName = 'Оюудентийн хэрэглэгч',
  });
  @override
  State<PosShell> createState() => _PosShellState();
}

class _PosShellState extends State<PosShell> {
  static const lowStockThreshold = 5;
  OyudentApi get _api => OyudentApi(apiToken);
  void _resetSaleSearch() {
    searchController.clear();
    setState(() => searchQuery = '');
  }

  _PosRelease? availableUpdate;
  int page = 0;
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

  final scanFocus = FocusNode();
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

  String selectedCompany = 'Oyudent';
  String selectedCategory = 'Бүх бараа';
  String searchQuery = '';
  bool withVat = true;
  bool apiBusy = false;
  String apiToken = '';
  late String userName = widget.userName;
  String? selectedBranchId;
  int branchPickerRevision = 0;
  String? selectedApiCompanyId;
  String? apiError;
  List<Map<String, dynamic>> apiBranches = [];
  List<Map<String, dynamic>> apiCompanies = [];
  List<Map<String, dynamic>> apiCategories = [];
  List<Map<String, dynamic>> apiCatalog = [];
  List<Map<String, dynamic>> apiStockRows = [];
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
  final Map<String, Map<int, int>> stockAdjustments = {
    'Oyudent': {},
    'Centech': {},
  };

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
    apiToken = widget.initialToken;
    if (apiToken.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _connectApi(apiToken);
      });
    }
  }

  final demoProducts = const [
    Product(
      'Americano',
      'Кофе · Халуун',
      6500,
      '☕',
      warningSurface,
      reference: 'REF-10001',
      lotNumber: 'LOT-2611-01',
      barcode: '10001001',
      oyudentStock: 4,
      centechStock: 18,
    ),
    Product(
      'Cappuccino',
      'Кофе · Халуун',
      8500,
      '🥛',
      deepSpaceMid,
      reference: 'REF-10002',
      lotNumber: 'LOT-2611-02',
      barcode: '10001002',
      oyudentStock: 24,
      centechStock: 3,
    ),
    Product(
      'Iced latte',
      'Кофе · Хүйтэн',
      9500,
      '🧋',
      deepSpaceMid,
      reference: 'REF-10003',
      lotNumber: 'LOT-2611-03',
      barcode: '10001003',
      oyudentStock: 12,
      centechStock: 16,
    ),
    Product(
      'Blueberry muffin',
      'Нарийн боов',
      7000,
      '🫐',
      errorSurface,
      reference: 'REF-20001',
      lotNumber: 'LOT-2611-04',
      barcode: '20001001',
      oyudentStock: 2,
      centechStock: 7,
    ),
    Product(
      'Matcha latte',
      'Цай · Хүйтэн',
      11000,
      '🍵',
      activeSurface,
      reference: 'REF-30001',
      lotNumber: 'LOT-2611-05',
      barcode: '30001001',
      oyudentStock: 9,
      centechStock: 1,
    ),
    Product(
      'Butter croissant',
      'Нарийн боов',
      7500,
      '🥐',
      warningSurface,
      reference: 'REF-20002',
      lotNumber: 'LOT-2611-06',
      barcode: '20001002',
      oyudentStock: 7,
      centechStock: 13,
    ),
    Product(
      'Flat white',
      'Кофе · Халуун',
      8000,
      '☕',
      deepSpaceMid,
      reference: 'REF-10004',
      lotNumber: 'LOT-2611-07',
      barcode: '10001004',
      oyudentStock: 3,
      centechStock: 22,
    ),
    Product(
      'Lemon tea',
      'Цай · Халуун',
      6000,
      '🍋',
      activeSurface,
      reference: 'REF-30002',
      lotNumber: 'LOT-2611-08',
      barcode: '30001002',
      oyudentStock: 15,
      centechStock: 4,
    ),
  ];
  List<Product> get products => apiProducts ?? demoProducts;
  List<Product>? _groupedSource;
  List<_ProductGroup> _groups = [];
  List<_ProductGroup> get productGroups {
    if (!identical(_groupedSource, products)) {
      _groupedSource = products;
      _groups = _ProductGroup.byProduct(products);
    }
    return _groups;
  }

  num _groupStock(_ProductGroup group) => group.product.apiStock == null
      ? _stockFor(group.product)
      : group.branchQuantity;

  List<MapEntry<String, String>> get categoryOptions {
    if (apiProducts == null) {
      return const [
        MapEntry('Бүх бараа', 'Бүх бараа'),
        MapEntry('Кофе', 'Кофе'),
        MapEntry('Цай', 'Цай'),
        MapEntry('Нарийн боов', 'Нарийн боов'),
      ];
    }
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
  String get currentWarehouse {
    final branch = apiBranches.cast<Map<String, dynamic>?>().firstWhere(
      (b) => b?['id']?.toString() == selectedBranchId,
      orElse: () => null,
    );
    if (branch != null) return _refName(branch);
    return selectedCompany == 'Centech'
        ? 'Сентекийн төв агуулах'
        : 'Оюудентийн үндсэн агуулах';
  }

  String get currentBusinessName {
    final branch = apiBranches.cast<Map<String, dynamic>?>().firstWhere(
      (b) => b?['id']?.toString() == selectedBranchId,
      orElse: () => null,
    );
    final nestedCompany = branch?['company'];
    if (nestedCompany is Map)
      return _refName(Map<String, dynamic>.from(nestedCompany));
    return (branch?['company_name'] ??
            branch?['companyName'] ??
            selectedCompany)
        .toString();
  }

  bool get isApiConnected => apiToken.isNotEmpty && apiProducts != null;
  num _stockFor(Product product) {
    if (product.apiStock != null) {
      return product.oyudentStock;
    }
    if (apiProducts != null) return 0;
    final index = products.indexOf(product);
    final baseStock = selectedCompany == 'Centech'
        ? product.centechStock
        : product.oyudentStock;
    return baseStock + (stockAdjustments[selectedCompany]?[index] ?? 0);
  }

  List<_ProductGroup> get lowStockProducts => productGroups
      .where((group) => _groupStock(group) <= lowStockThreshold)
      .toList();

  void _selectCompany(String? company) {
    if (company == null) return;
    setState(() => selectedCompany = company);
  }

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
      apiStockRows = [];
      selectedBranchId = null;
      selectedApiCompanyId = null;
      apiBusy = true;
      apiError = null;
    });
    try {
      if (activeDraftUser == null) {
        final profile = (await _apiGet('/admin-user/info'))['data'];
        if (profile is LoanRow) access = LoanAccess(profile);
        if (profile is Map)
          activeDraftUser =
              (profile['id'] ?? profile['username'] ?? profile['email'])
                  ?.toString();
        if (mounted) setState(_restoreLoans);
      }
      final responses = await Future.wait([
        _apiGet('/company/ref'),
        _apiGet('/branch/ref'),
        _apiGet('/ref-data/PRODUCT_CATEGORY'),
        _apiGet('/product/list?no_paginate=1&sort=-created_at,-id'),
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
        setState(() => apiError = '$error');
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
        child: Text('Нэвтэрсэн хэрэглэгч: $userName'),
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
    apiStockRows.clear();
    _clearCart();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (_) => false,
    );
  }

  Future<Map<String, dynamic>> _apiGet(String path) => _api.get(path);

  Future<void> _loadApiStock() async {
    if (selectedBranchId == null) return;
    final response = await _apiGet(
      '/order/get-available-stocks?branch_id=$selectedBranchId',
    );
    apiStockRows = _asMapList(response['data']);
    _rebuildApiProducts();
    _clearCart();
  }

  void _rebuildApiProducts() {
    apiProducts = _mergeWarehouseStock(apiCatalog, apiStockRows);
  }

  Future<void> _refreshProductsWithoutClearingCart() async {
    if (apiToken.isEmpty) return;
    final branch = selectedBranchId;
    final token = apiToken;
    final results = await Future.wait([
      _apiGet('/product/list?no_paginate=1&sort=-created_at,-id'),
      if (selectedBranchId != null)
        _apiGet('/order/get-available-stocks?branch_id=$selectedBranchId'),
    ]);
    if (!mounted || selectedBranchId != branch || apiToken != token) return;
    apiCatalog = _asMapList(results.first);
    if (selectedBranchId != null && results.length > 1) {
      _replaceStockRows(_asMapList(results[1]));
    } else {
      _replaceStockRows(apiStockRows);
    }
  }

  bool _showReceivedStock(String branch, List<Map<String, dynamic>> rows) {
    if (!mounted || apiBusy) return false;
    if (branch != selectedBranchId) {
      if (cart.isNotEmpty ||
          !apiBranches.any((b) => b['id']?.toString() == branch))
        return false;
      draftReady = false;
      recoveredDraft = false;
      selectedBranchId = branch;
      branchPickerRevision++;
      selectedCategory = 'Бүх бараа';
      searchController.clear();
      searchQuery = '';
    }
    _replaceStockRows(rows);
    if (!draftReady)
      _offerDraft().then((_) {
        if (mounted) setState(() {});
      });
    return true;
  }

  void _replaceStockRows(List<Map<String, dynamic>> rows) {
    final previous = <String, int>{};
    final previousFields = <String, _DispatchFields>{};
    final previousNotes = <String, String>{};
    final previousPrices = <String, double>{};
    for (final entry in cart.entries) {
      final product = products[entry.key];
      final key = _stockLineKey(product.apiStock ?? {});
      previous[key] = entry.value;
      final price = salePrices[entry.key];
      if (price != null) previousPrices[key] = price;
      final fields = lineDispatchFields[entry.key];
      if (fields != null) previousFields[key] = fields;
      final note = lineNotes[entry.key];
      if (note != null) previousNotes[key] = note;
    }
    apiStockRows = rows;
    _rebuildApiProducts();
    _clearCart();
    for (var index = 0; index < products.length; index++) {
      final product = products[index];
      final key = _stockLineKey(product.apiStock ?? {});
      final quantity = previous.remove(key);
      if (quantity != null) {
        cart[index] = quantity;
        final price = previousPrices[key];
        if (price != null) salePrices[index] = price;
        final fields = previousFields[key];
        if (fields != null) lineDispatchFields[index] = fields;
        final note = previousNotes[key];
        if (note != null) lineNotes[index] = note;
      }
    }
    if (mounted) setState(() {});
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
      apiError = null;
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
          apiError = '$error';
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
        'productId': stock!['product_id'],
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

  Future<void> _sendPrintedOrder(Map<String, dynamic> body) async {
    final response = await _api.post('/order/', body);
    if (response['status'] != 'success' && response['data'] is! Map) {
      throw const FormatException('Сервер захиалгыг баталгаажуулаагүй байна.');
    }
  }

  Future<void> _completeSale(String number) async {
    printedOrder = null;
    recoveredDraft = false;
    setState(() {
      _clearCart();
      noteController.clear();
    });
    _saveDraft(strict: true);
    _notice(context, 'Захиалга хадгалагдлаа · № $number');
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
    final response = await _apiGet(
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
      final companyResponse = await _apiGet('/company/ref');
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
              trailing: Text('Үлдэгдэл: ${_stockText(_groupStock(groups[i]))}'),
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
              p.categoryName.toLowerCase() == selectedCategory.toLowerCase() ||
              (apiProducts == null &&
                  p.detail.toLowerCase().contains(
                    selectedCategory.toLowerCase(),
                  ))) &&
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
            builder: (_) => _StockOptions(
              group: group,
              query: searchQuery,
              stockFor: _stockFor,
            ),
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
    if (isApiConnected && !_hasOrderIds(product.apiStock)) {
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
    scanFocus.dispose();
    searchController.dispose();
    noteController.dispose();
    vatAccountController.dispose();
    noVatAccountController.dispose();
    super.dispose();
  }

  Widget _sidebar(BuildContext context, {required bool drawer}) {
    void selectPage(int next) {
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
                if (apiBranches.isEmpty) ...[
                  const Text(
                    'БАЙГУУЛЛАГА',
                    style: TextStyle(
                      color: aquaGlow,
                      fontSize: 9,
                      letterSpacing: 1.3,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _ReferenceDropdown(
                    initialValue: selectedCompany,
                    dropdownColor: deepSpaceMid,
                    style: const TextStyle(color: ink, fontSize: 12),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: panelColor,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    items: ['Oyudent', 'Centech']
                        .map(
                          (name) =>
                              DropdownMenuItem(value: name, child: Text(name)),
                        )
                        .toList(),
                    onChanged: count == 0 ? _selectCompany : null,
                  ),
                  if (count > 0)
                    const Padding(
                      padding: EdgeInsets.only(top: 5),
                      child: Text(
                        'Солихын өмнө захиалгаа дуусгана уу',
                        style: TextStyle(color: muted, fontSize: 8),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    currentWarehouse,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, fontSize: 9),
                  ),
                ],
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
                  label: 'Борлуулалт',
                  selected: page == 0,
                  onTap: () => selectPage(0),
                ),
                _NavItem(
                  icon: Icons.receipt_long_outlined,
                  label: 'Зарлага',
                  selected: page == 1,
                  onTap: () => selectPage(1),
                ),
                _NavItem(
                  icon: Icons.inventory_2_outlined,
                  label: 'Бараа',
                  selected: page == 2,
                  onTap: () => selectPage(2),
                ),
                _NavItem(
                  icon: Icons.move_to_inbox_outlined,
                  label: 'Орлого',
                  selected: page == 3,
                  onTap: () => selectPage(3),
                ),
                _NavItem(
                  icon: Icons.list_alt,
                  label: "Туслах утга",
                  selected: page == 4,
                  onTap: () => selectPage(4),
                ),
                _NavItem(
                  icon: Icons.account_balance_wallet_outlined,
                  label: 'Зээл',
                  selected: page == 5,
                  onTap: () => selectPage(5),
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
                          userName,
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
            ? AppBar(toolbarHeight: 44, title: const _Brand())
            : null,
        body: Row(
          children: [
            if (!compact) _sidebar(context, drawer: false),
            Expanded(
              child: Column(
                children: [
                  if (page != 5 && lowStock.isNotEmpty)
                    _GlobalStockWarning(
                      company: currentBusinessName,
                      warehouse: currentWarehouse,
                      count: lowStock.length,
                      onTap: _showLowStockDetails,
                    ),
                  Expanded(
                    child: page == 0
                        ? _salesPage()
                        : page == 1
                        ? apiToken.isEmpty
                              ? const ExpensePage()
                              : ZarlagaInvoicePage(
                                  apiToken: apiToken,
                                  branches: apiBranches,
                                )
                        : page == 2
                        ? ProductsPage(
                            groups: productGroups,
                            warehouse: currentWarehouse,
                            stockFor: _stockFor,
                            apiToken: apiToken,
                            onReload: _refreshProductsWithoutClearingCart,
                          )
                        : page == 5
                        ? _LoanWorkspace(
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
                          )
                        : page == 4
                        ? _ReferencePage(apiToken: apiToken)
                        : IncomingInvoicesPage(
                            branches: apiBranches,
                            onStock: _showReceivedStock,
                            apiToken: apiToken,
                            initialBranchId: selectedBranchId,
                            onReload: _refreshProductsWithoutClearingCart,
                          ),
                  ),
                ],
              ),
            ),
          ],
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

    final visible = visibleGroups;
    return Column(
      children: [
        _TopBar(
          title: 'Зарлага',
          subtitle: currentBusinessName == currentWarehouse
              ? currentWarehouse
              : '$currentBusinessName · $currentWarehouse',
          trailing: Row(
            children: [
              if (availableUpdate != null)
                IconButton(
                  icon: const Icon(Icons.download),
                  tooltip: 'Шинэ хувилбар татах',
                  onPressed: () =>
                      _showPosUpdate(context, release: availableUpdate),
                ),
              _ConnectionPill(
                connected: isApiConnected,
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
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(26, 23, 18, 24),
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
                                onSubmitted: _scanSale,
                                autofocus: true,
                                onChanged: (value) =>
                                    setState(() => searchQuery = value.trim()),
                                decoration: InputDecoration(
                                  hintText: 'Барааны нэр, код эсвэл баркод',
                                  prefixIcon: Icon(Icons.search, size: 19),
                                  suffixIcon: searchQuery.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Хайлтыг арилгах',
                                          onPressed: () {
                                            searchController.clear();
                                            setState(() => searchQuery = '');
                                          },
                                          icon: const Icon(
                                            Icons.close,
                                            size: 17,
                                          ),
                                        ),
                                  border: InputBorder.none,
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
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
                      const SizedBox(height: 21),
                      Row(
                        children: [
                          Text(
                            searchQuery.isNotEmpty
                                ? 'Хайлтын үр дүн'
                                : '$selectedCategory',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: ink,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${visible.length} бараа',
                            style: const TextStyle(color: muted, fontSize: 12),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Expanded(
                        child: visible.isEmpty
                            ? const Center(
                                child: Text(
                                  'Тохирох бараа олдсонгүй',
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
                                  stock: _groupStock(visible[i]),
                                  onTap: () => _chooseSaleLine(visible[i]),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                width: MediaQuery.sizeOf(context).width >= 1150 ? 375 : 318,
                decoration: const BoxDecoration(
                  color: panelColor,
                  border: Border(left: BorderSide(color: lineColor)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Зарлагын сагс',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: ink,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: activeSurface,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '$count ш',
                              style: const TextStyle(
                                color: green,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          IconButton(
                            onPressed: () => _editCart(_clearCart),
                            icon: const Icon(
                              Icons.delete_outline,
                              color: muted,
                              size: 19,
                            ),
                            tooltip: 'Захиалга цэвэрлэх',
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: CustomScrollView(
                        slivers: [
                          _cartContents(),
                          SliverToBoxAdapter(
                            child: Material(
                              color: panelColor,
                              child: _orderTotals(),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    _checkoutFooter(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _categoryChips() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: categoryOptions
          .map(
            (option) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _CategoryChip(
                label: option.value,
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
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.shopping_bag_outlined, color: muted),
              SizedBox(width: 8),
              Flexible(child: Text('Захиалга хоосон байна')),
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
            stock: _stockFor(products[e.key]),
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
        if (apiToken.isNotEmpty) ...[
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Худалдан авагч байгууллага',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
              ),
              IconButton(
                tooltip: 'Байгууллага нэмэх',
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
                          (row) =>
                              row['id']?.toString() == selectedApiCompanyId,
                        )
                        .map(_refName)
                        .firstOrNull ??
                    'Байгууллага сонгох',
                overflow: TextOverflow.ellipsis,
              ),
            )
          else
            const Text('Байгууллага олдсонгүй. + товчоор нэмнэ үү.'),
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
                    : 'Зээлээр борлуулах',
              ),
            ),
          if (loanBook.forCompany(selectedApiCompanyId).isNotEmpty)
            _BuyerLoans(
              loans: loanBook.forCompany(selectedApiCompanyId),
              onTap: () => setState(() {
                loanCompanyFilter = selectedApiCompanyId;
                page = 5;
              }),
            ),
          const SizedBox(height: 9),
        ],
        ExpansionTile(
          dense: true,
          tilePadding: EdgeInsets.zero,
          title: const Text('Баримтын дэлгэрэнгүй'),
          children: [
            TextField(
              controller: noteController,
              minLines: 1,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Захиалгын тэмдэглэл',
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
                  labelText: 'Баримтын огноо',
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
                decoration: const InputDecoration(
                  labelText: 'НӨАТ-тай төлбөрийн данс',
                ),
              ),
              const SizedBox(height: 7),
              TextField(
                controller: noVatAccountController,
                decoration: const InputDecoration(
                  labelText: 'НӨАТ-гүй төлбөрийн данс',
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Text(
              'Завсрын дүн',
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
            const Text(
              'НӨАТ (10%)',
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
          segments: const [
            ButtonSegment(value: false, label: Text('Төлбөрийн баримт')),
            ButtonSegment(value: true, label: Text('Нэхэмжлэх')),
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
              label: 'НӨАТ-тай',
              selected: withVat,
              onTap: () => _editCart(() => withVat = true),
            ),

            _VatChoice(
              label: 'НӨАТ-гүй',
              selected: !withVat,
              onTap: () => _editCart(() => withVat = false),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Нийт төлөх',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (count > 0)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Text(
                  'Ноорог',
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
            onPressed: count == 0 || apiBusy || checkoutBusy
                ? null
                : () => _checkout(
                    context,
                    includeVat: withVat,
                    documentTitle: invoiceDocument
                        ? (withVat
                              ? 'НӨАТ-тай нэхэмжлэх'
                              : 'НӨАТ-гүй нэхэмжлэх')
                        : 'Төлбөрийн баримт',
                  ),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Баримт шалгах'),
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
    if (apiBusy || checkoutBusy || printedOrder != null || cart.isEmpty) return;
    setState(() => checkoutBusy = true);
    try {
      if (isApiConnected) {
        _saveDraft(strict: true);
      }
      if (isApiConnected && recoveredDraft) {
        final branch = selectedBranchId;
        final rows = _asMapList(
          await _apiGet('/order/get-available-stocks?branch_id=$branch'),
        );
        if (!mounted || branch != selectedBranchId) return;
        for (final entry in cart.entries) {
          final product = products[entry.key];
          final key = _stockLineKey(product.apiStock!);
          final matches = rows.where((r) => _stockLineKey(r) == key).toList();
          if (matches.length != 1 ||
              (num.tryParse('${matches.first['quantity']}') ?? 0) <
                  entry.value ||
              Product.fromApi({...?product.apiStock, ...matches.first}).price !=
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
        final stock = product.apiStock ?? const <String, dynamic>{};
        return {
          'name': product.name,
          'variant': product.apiStock == null
              ? product.detail
              : _receiptVariant(stock),
          'unit': stock['unit_name'] ?? stock['unit_of_measure'],
          'code': product.reference,
          'lot':
              lineDispatchFields[entry.key]?.lot ??
              (product.apiStock == null ? product.lotNumber : _stockLot(stock)),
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
      final sellerBranch = apiBranches
          .where((b) => b['id']?.toString() == selectedBranchId)
          .firstOrNull;
      final seller = _receiptSeller(
        sellerBranch,
        fallback: isApiConnected ? '' : selectedCompany,
      );
      final buyerPhone = await _buyerPhone(
        _api,
        company: company,
        buyerId: selectedApiCompanyId,
      );
      if (!mounted) return;
      final number = isApiConnected
          ? await _nextOutgoingInvoiceNumber(invoiceDate)
          : 'DEMO';
      if (!mounted) return;
      final body = isApiConnected
          ? _orderBody(number, includeVat: includeVat)
          : null;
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
      if (body != null) {
        printedOrder = body;
        _saveDraft(strict: true);
        await _sendPrintedOrder(body);
        if (mounted) await _completeSale(number);
      } else {
        setState(() {
          for (final e in cart.entries) {
            final adjustments = stockAdjustments[selectedCompany]!;
            adjustments[e.key] = (adjustments[e.key] ?? 0) - e.value;
          }
          _clearCart();
        });
        _notice(context, 'Туршилтын борлуулалт дууслаа.');
      }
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
        await _apiGet('/order/list?no_paginate=1&sort=-created_at,-id'),
      );
      final matches = rows
          .where((r) => (r['invoice_number'] ?? r['invoiceNumber']) == number)
          .toList();
      if (!mounted) return;
      if (matches.length == 1) {
        final details = await _api.orderDetails(
          matches.single['id'].toString(),
        );
        final row = {...matches.single, ...details};
        if (_samePrintedOrder(body, row)) {
          if (mounted) await _completeSale(number);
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
        await _sendPrintedOrder(body);
        if (mounted) await _completeSale(number);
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
