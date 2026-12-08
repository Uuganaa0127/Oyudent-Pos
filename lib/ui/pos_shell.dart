part of '../main.dart';

class PosShell extends StatefulWidget {
  final String initialToken;
  final String userName;
  const PosShell({
    super.key,
    this.initialToken = '',
    this.userName = 'Oyudent user',
  });
  @override
  State<PosShell> createState() => _PosShellState();
}

class _PosShellState extends State<PosShell> {
  static const lowStockThreshold = 5;
  OyudentApi get _api => OyudentApi(apiToken);
  int page = 0;
  String selectedCompany = 'Oyudent';
  bool _mongolian = true;
  bool _showCompactOrder = false;

  String _t(String mongolian, String english) =>
      _mongolian ? mongolian : english;

  String selectedCategory = 'All items';
  String searchQuery = '';
  bool withVat = true;
  bool apiBusy = false;
  String apiToken = '';
  late String userName = widget.userName;
  String? selectedBranchId;
  int branchPickerRevision = 0;
  String? selectedApiCompanyId;
  String? apiError;
  String? _pendingOrderId;
  String? _pendingOrderPayload;
  List<Map<String, dynamic>> apiBranches = [];
  List<Map<String, dynamic>> apiCompanies = [];
  List<Map<String, dynamic>> apiCategories = [];
  List<Map<String, dynamic>> apiCatalog = [];
  List<Map<String, dynamic>> apiStockRows = [];
  List<Product>? apiProducts;
  final noteController = TextEditingController();
  final searchController = TextEditingController();
  final Map<int, int> cart = {};
  final Map<int, String> lineNotes = {};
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
      'Coffee · Hot',
      6500,
      '☕',
      Color(0xFFF5E9DF),
      reference: 'REF-10001',
      lotNumber: 'LOT-2611-01',
      barcode: '10001001',
      oyudentStock: 4,
      centechStock: 18,
    ),
    Product(
      'Cappuccino',
      'Coffee · Hot',
      8500,
      '🥛',
      Color(0xFFE9EFE4),
      reference: 'REF-10002',
      lotNumber: 'LOT-2611-02',
      barcode: '10001002',
      oyudentStock: 24,
      centechStock: 3,
    ),
    Product(
      'Iced latte',
      'Coffee · Cold',
      9500,
      '🧋',
      Color(0xFFE6EDF4),
      reference: 'REF-10003',
      lotNumber: 'LOT-2611-03',
      barcode: '10001003',
      oyudentStock: 12,
      centechStock: 16,
    ),
    Product(
      'Blueberry muffin',
      'Bakery',
      7000,
      '🫐',
      Color(0xFFF2E9F0),
      reference: 'REF-20001',
      lotNumber: 'LOT-2611-04',
      barcode: '20001001',
      oyudentStock: 2,
      centechStock: 7,
    ),
    Product(
      'Matcha latte',
      'Tea · Cold',
      11000,
      '🍵',
      Color(0xFFE7F0E1),
      reference: 'REF-30001',
      lotNumber: 'LOT-2611-05',
      barcode: '30001001',
      oyudentStock: 9,
      centechStock: 1,
    ),
    Product(
      'Butter croissant',
      'Bakery',
      7500,
      '🥐',
      Color(0xFFF7EFDE),
      reference: 'REF-20002',
      lotNumber: 'LOT-2611-06',
      barcode: '20001002',
      oyudentStock: 7,
      centechStock: 13,
    ),
    Product(
      'Flat white',
      'Coffee · Hot',
      8000,
      '☕',
      Color(0xFFF2E7DD),
      reference: 'REF-10004',
      lotNumber: 'LOT-2611-07',
      barcode: '10001004',
      oyudentStock: 3,
      centechStock: 22,
    ),
    Product(
      'Lemon tea',
      'Tea · Hot',
      6000,
      '🍋',
      Color(0xFFF3F1DB),
      reference: 'REF-30002',
      lotNumber: 'LOT-2611-08',
      barcode: '30001002',
      oyudentStock: 15,
      centechStock: 4,
    ),
  ];
  List<Product> get products => apiProducts ?? demoProducts;
  List<MapEntry<String, String>> get categoryOptions {
    if (apiProducts == null) {
      return const [
        MapEntry('All items', 'All items'),
        MapEntry('Coffee', 'Coffee'),
        MapEntry('Tea', 'Tea'),
        MapEntry('Bakery', 'Bakery'),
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
    return [const MapEntry('All items', 'All items'), ...options];
  }

  double get total =>
      cart.entries.fold(0, (sum, e) => sum + products[e.key].price * e.value);
  double get vat => withVat ? total * .1 : 0;
  String get currentWarehouse {
    final branch = apiBranches.cast<Map<String, dynamic>?>().firstWhere(
      (b) => b?['id']?.toString() == selectedBranchId,
      orElse: () => null,
    );
    if (branch != null) return _refName(branch);
    return selectedCompany == 'Centech'
        ? 'Centech Central Warehouse'
        : 'Oyudent Main Warehouse';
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
  int _stockFor(Product product) {
    if (product.apiStock != null) {
      return _asInt(product.apiStock!['quantity']);
    }
    if (apiProducts != null) return 0;
    final index = products.indexOf(product);
    final baseStock = selectedCompany == 'Centech'
        ? product.centechStock
        : product.oyudentStock;
    return baseStock + (stockAdjustments[selectedCompany]?[index] ?? 0);
  }

  List<Product> get lowStockProducts => products
      .where(
        (product) =>
            (apiProducts == null || product.apiStock != null) &&
            _stockFor(product) <= lowStockThreshold,
      )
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
        title: const Text('Connect to Oyudent'),
        content: SizedBox(
          width: 410,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Paste an Oyudent API Bearer token to load branches, companies, warehouse stock, and prices.',
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'API access token',
                  hintText: 'Bearer token',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'The token is kept only in memory while this app is open.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: green),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (token == null || token.isEmpty) return;
    await _connectApi(token);
  }

  Future<void> _connectApi(String token) async {
    setState(() {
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
      selectedCategory = 'All items';
      if (selectedBranchId != null) await _loadApiStock();
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        setState(() => apiError = '$error');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not connect to Oyudent: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => apiBusy = false);
    }
  }

  Widget _profileMenu({required Widget child}) => PopupMenuButton<String>(
    tooltip: 'Profile',
    onSelected: (value) {
      if (value == 'sign_out') _signOut();
    },
    itemBuilder: (context) => [
      PopupMenuItem<String>(
        enabled: false,
        child: Text('Signed in as $userName'),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem<String>(
        value: 'sign_out',
        child: Row(
          children: [
            Icon(Icons.logout, size: 18),
            SizedBox(width: 10),
            Text('Sign out'),
          ],
        ),
      ),
    ],
    child: child,
  );

  void _signOut() {
    apiToken = '';
    apiProducts = null;
    apiBranches.clear();
    apiCompanies.clear();
    apiCategories.clear();
    apiCatalog.clear();
    apiStockRows.clear();
    cart.clear();
    lineNotes.clear();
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
    cart.clear();
  }

  void _rebuildApiProducts() {
    final catalogById = <String, Map<String, dynamic>>{};
    for (final item in apiCatalog) {
      final id = (item['id'] ?? item['product_id'] ?? '').toString();
      if (id.isNotEmpty) catalogById[id] = item;
    }
    final productsWithStock = <Product>[];
    final stockedIds = <String>{};
    for (final stock in apiStockRows) {
      final productId = (stock['product_id'] ?? stock['id'] ?? '').toString();
      final catalog = catalogById[productId];
      if (productId.isNotEmpty) stockedIds.add(productId);
      productsWithStock.add(Product.fromApi({...?catalog, ...stock}));
    }
    for (final catalog in apiCatalog) {
      final id = (catalog['id'] ?? catalog['product_id'] ?? '').toString();
      if (id.isEmpty || !stockedIds.contains(id)) {
        productsWithStock.add(Product.fromCatalog(catalog));
      }
    }
    apiProducts = productsWithStock;
  }

  String? _stockIdentity(Product product) {
    final stock = product.apiStock;
    if (stock == null) return null;
    return jsonEncode([
      stock['id'],
      stock['product_id'],
      stock['variant_id'],
      stock['warehouse_id'],
      stock['in_invoice_id'],
    ]);
  }

  Future<void> _refreshProductsWithoutClearingCart() async {
    if (apiToken.isEmpty) return;
    final branch = selectedBranchId;
    final token = apiToken;
    final results = await Future.wait([
      _apiGet('/product/list?no_paginate=1&sort=-created_at,-id'),
      if (branch != null)
        _apiGet('/order/get-available-stocks?branch_id=$branch'),
    ]);
    if (!mounted || selectedBranchId != branch || apiToken != token) return;

    final previous = <String, (int, String?)>{
      for (final entry in cart.entries)
        if (_stockIdentity(products[entry.key]) case final String key)
          key: (entry.value, lineNotes[entry.key]),
    };
    var changed = false;
    setState(() {
      apiCatalog = _asMapList(results.first);
      if (branch != null) apiStockRows = _asMapList(results[1]['data']);
      _rebuildApiProducts();
      cart.clear();
      lineNotes.clear();
      for (var index = 0; index < products.length; index++) {
        final product = products[index];
        final entry = previous.remove(_stockIdentity(product));
        if (entry == null) continue;
        final (quantity, note) = entry;
        final available = min(quantity, max(0, _stockFor(product)));
        if (quantity != available) changed = true;
        if (available == 0) continue;
        cart[index] = available;
        if (note != null) lineNotes[index] = note;
      }
    });
    if (changed || previous.isNotEmpty) {
      _notice(
        context,
        'Үлдэгдэл өөрчлөгдсөн тул сагсны тоо хэмжээг шинэчиллээ.',
      );
    }
  }

  Future<void> _selectApiBranch(String? id) async {
    if (id == null || id == selectedBranchId || apiBusy) return;
    final previousBranchId = selectedBranchId;
    if (count > 0) {
      final clearCurrentOrder = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Switch branch?'),
          content: const Text(
            'Changing branch clears the current order so items from different warehouses are not mixed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep current order'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Switch branch'),
            ),
          ],
        ),
      );
      if (clearCurrentOrder != true || !mounted) {
        if (mounted) setState(() => branchPickerRevision++);
        return;
      }
    }
    setState(() {
      selectedBranchId = id;
      apiBusy = true;
      apiError = null;
    });
    try {
      await _loadApiStock();
    } catch (error) {
      if (mounted) {
        setState(() {
          selectedBranchId = previousBranchId;
          apiError = '$error';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load this branch: $error')),
        );
      }
    }
    if (mounted) {
      setState(() {
        apiBusy = false;
        if (selectedBranchId == id) lineNotes.clear();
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
      setState(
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

  Future<Map<String, dynamic>> _submitApiOrder({
    required bool includeVat,
  }) async {
    if (selectedBranchId == null || selectedApiCompanyId == null) {
      throw Exception('Select a branch and company before saving the order.');
    }
    final items = cart.entries.map((entry) {
      final product = products[entry.key];
      final stock = product.apiStock;
      if (stock == null)
        throw Exception('Refresh live stock before placing this order.');
      final netPrice = product.price.toDouble();
      final lineVat = includeVat ? netPrice * .1 * entry.value : 0.0;
      return {
        'productId': stock['product_id'],
        'variantId': stock['variant_id'],
        'warehouseId': stock['warehouse_id'],
        'inInvoiceId': stock['in_invoice_id'],
        'netUnitPrice': netPrice,
        'grossUnitPrice': netPrice + (includeVat ? netPrice * .1 : 0),
        'quantity': entry.value,
        'discount': 0,
        'tax': lineVat,
        'note': lineNotes[entry.key] ?? '',
      };
    }).toList();
    final invoiceTax = includeVat ? total * .1 : 0.0;
    final orderBody = {
      'branchId': selectedBranchId,
      'id': '',
      'companyId': selectedApiCompanyId,
      'isVat': includeVat,
      'tax': invoiceTax,
      'discount': 0,
      'invoiceDate': _formatInvoiceDate(invoiceDate),
      'dueDate': _formatInvoiceDate(invoiceDate).substring(0, 10),
      'total': total + invoiceTax,
      'note': noteController.text.trim(),
      'items': items,
      'vatBankAccountNumber': vatAccountController.text.trim(),
      'noVatBankAccountNumber': noVatAccountController.text.trim(),
      'isLoan': false,
      'loanMonths': 0,
      'loanStart': '',
    };
    final payload = jsonEncode(orderBody);
    if (_pendingOrderPayload != null && _pendingOrderPayload != payload) {
      throw Exception(
        'Өмнөх хадгалалтын төлөв тодорхойгүй байна. Ижил сагс, нөхцөлөөр дахин оролдоно уу.',
      );
    }
    _pendingOrderPayload = payload;
    final requestId = _pendingOrderId ??= _newOrderRequestId();
    late final Map<String, dynamic> decoded;
    try {
      decoded = await _api.post('/order/', {
        ...orderBody,
        'requestId': requestId,
      });
    } on OyudentApiException catch (error) {
      // Only a validation failure from the POS create handler proves rollback.
      if (error.status == 422) {
        _pendingOrderId = null;
        _pendingOrderPayload = null;
      }
      rethrow;
    }
    final data = decoded['data'];
    if (data is! Map ||
        data['id'] != requestId ||
        data['invoiceNumber'] is! String) {
      throw const FormatException(
        'Сервер захиалгын дугаарыг баталгаажуулсангүй. Захиалгын жагсаалтыг шалгана уу.',
      );
    }
    _pendingOrderId = null;
    _pendingOrderPayload = null;
    if (!mounted) return decoded;
    setState(() {
      cart.clear();
      lineNotes.clear();
      noteController.clear();
    });
    try {
      await _loadApiStock();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Invoice saved; stock refresh failed: $error'),
          ),
        );
      }
    }
    if (mounted) setState(() {});
    return decoded;
  }

  String _newOrderRequestId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<void> _showAddCompanyDialog() async {
    final registerController = TextEditingController();
    final nameController = TextEditingController();
    final addressController = TextEditingController();
    final phoneController = TextEditingController();
    final emailController = TextEditingController();
    var isPerson = false;
    var allowLoan = true;
    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add new company'),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: registerController,
                    decoration: const InputDecoration(
                      labelText: 'Register number',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Company name *',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: addressController,
                    decoration: const InputDecoration(labelText: 'Address'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: phoneController,
                    decoration: const InputDecoration(
                      labelText: 'Contact phone',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: emailController,
                    decoration: const InputDecoration(
                      labelText: 'Email (optional)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Individual customer'),
                    value: isPerson,
                    onChanged: (value) =>
                        setDialogState(() => isPerson = value ?? false),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Allow credit sales'),
                    value: allowLoan,
                    onChanged: (value) =>
                        setDialogState(() => allowLoan = value ?? false),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (nameController.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Company name is required.')),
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
              child: const Text('Save company'),
            ),
          ],
        ),
      ),
    );
    registerController.dispose();
    nameController.dispose();
    addressController.dispose();
    phoneController.dispose();
    emailController.dispose();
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
        setState(() {
          apiCompanies = companies;
          selectedApiCompanyId = match?['id']?.toString() ?? createdId;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Company "$companyName" added.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add company: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => apiBusy = false);
    }
  }

  void _showLowStockDetails() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Low stock · $currentWarehouse'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: lowStockProducts
                .map(
                  (product) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(child: Text(product.name)),
                        Text(
                          '${_stockFor(product)} left',
                          style: const TextStyle(
                            color: Color(0xFFB45309),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  List<Product> get visibleProducts => products.where((product) {
    final matchesQuery =
        searchQuery.isEmpty ||
        product.searchText.contains(searchQuery.toLowerCase());
    final matchesCategory =
        selectedCategory == 'All items' ||
        product.categoryCode == selectedCategory ||
        product.categoryName.toLowerCase() == selectedCategory.toLowerCase() ||
        (apiProducts == null &&
            product.detail.toLowerCase().contains(
              selectedCategory.toLowerCase(),
            ));
    return matchesQuery && matchesCategory;
  }).toList();
  int get count => cart.values.fold(0, (a, b) => a + b);

  void _addToCart(Product product) {
    final productIndex = products.indexOf(product);
    final alreadyInCart = cart[productIndex] ?? 0;
    if (alreadyInCart >= _stockFor(product)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              '$currentWarehouse агуулахад ${product.name} барааны нөөц хүрэлцэхгүй байна.',
              'No more ${product.name} left in $currentWarehouse.',
            ),
          ),
        ),
      );
      return;
    }
    setState(() => cart[productIndex] = alreadyInCart + 1);
  }

  @override
  void dispose() {
    searchController.dispose();
    noteController.dispose();
    vatAccountController.dispose();
    noVatAccountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Row(
      children: [
        Container(
          width: MediaQuery.sizeOf(context).width < 1000 ? 174 : 220,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [deepSpace, deepSpaceMid, Color(0xFF102D3B)],
            ),
            boxShadow: [
              BoxShadow(
                color: Color(0x220A1424),
                blurRadius: 24,
                offset: Offset(8, 0),
              ),
            ],
          ),
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(22, 26, 16, 34),
                child: _Brand(inverse: true),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (apiBranches.isEmpty) ...[
                      Text(
                        _t('КОМПАНИ', 'COMPANY'),
                        style: TextStyle(
                          color: Color(0xFF93B0A0),
                          fontSize: 9,
                          letterSpacing: 1.3,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _ReferenceDropdown(
                        initialValue: selectedCompany,
                        dropdownColor: deepSpaceMid,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: Colors.white.withValues(alpha: .08),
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
                              (name) => DropdownMenuItem(
                                value: name,
                                child: Text(name),
                              ),
                            )
                            .toList(),
                        onChanged: count == 0 ? _selectCompany : null,
                      ),
                      if (count > 0)
                        Padding(
                          padding: EdgeInsets.only(top: 5),
                          child: Text(
                            _t(
                              'Захиалгаа дуусгаад солино уу',
                              'Finish current sale to switch',
                            ),
                            style: TextStyle(
                              color: Color(0xFFAFC4B6),
                              fontSize: 8,
                            ),
                          ),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        currentWarehouse,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFAFC4B6),
                          fontSize: 9,
                        ),
                      ),
                    ],
                    if (apiBranches.isNotEmpty) ...[
                      Text(
                        _t('САЛБАР / АГУУЛАХ', 'BRANCH / WAREHOUSE'),
                        style: TextStyle(
                          color: Color(0xFF93B0A0),
                          fontSize: 9,
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 7),
                      _ReferenceDropdown(
                        key: ValueKey(
                          '$selectedBranchId:$branchPickerRevision',
                        ),
                        initialValue: selectedBranchId,
                        dropdownColor: deepSpaceMid,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: Colors.white.withValues(alpha: .08),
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
                        style: const TextStyle(
                          color: Color(0xFFAFC4B6),
                          fontSize: 9,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(22, 0, 0, 12),
                child: Text(
                  _t('ЦЭС', 'WORKSPACE'),
                  style: TextStyle(
                    color: Color(0xFF93B0A0),
                    fontSize: 10,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _NavItem(
                icon: Icons.point_of_sale_outlined,
                label: _t('Борлуулалт', 'Point of sale'),
                selected: page == 0,
                onTap: () => setState(() => page = 0),
              ),
              _NavItem(
                icon: Icons.receipt_long_outlined,
                label: _t('Зарлага', 'Stock out'),
                selected: page == 1,
                onTap: () => setState(() => page = 1),
              ),
              _NavItem(
                icon: Icons.inventory_2_outlined,
                label: _t('Бүтээгдэхүүн', 'Products'),
                selected: page == 2,
                onTap: () => setState(() => page = 2),
              ),
              _NavItem(
                icon: Icons.move_to_inbox_outlined,
                label: _t('Орлого', 'Stock in'),
                selected: page == 3,
                onTap: () => setState(() => page = 3),
              ),
              _NavItem(
                icon: Icons.list_alt,
                label: _t('Туслах утга', 'Reference data'),
                selected: page == 4,
                onTap: () => setState(() => page = 4),
              ),

              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Wrap(
                  spacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('Монгол'),
                      selected: _mongolian,
                      onSelected: (_) => setState(() => _mongolian = true),
                    ),
                    ChoiceChip(
                      label: const Text('English'),
                      selected: !_mongolian,
                      onSelected: (_) => setState(() => _mongolian = false),
                    ),
                  ],
                ),
              ),
              _profileMenu(
                child: Container(
                  margin: const EdgeInsets.all(14),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 17,
                        backgroundColor: Color(0xFFB9D5C2),
                        child: Text(
                          'OY',
                          style: TextStyle(
                            color: Color(0xFF123E31),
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
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              isApiConnected
                                  ? currentWarehouse
                                  : _t('Холбогдож байна…', 'Connecting…'),
                              style: TextStyle(
                                color: Color(0xFFAFC4B6),
                                fontSize: 10,
                              ),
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
        ),
        Expanded(
          child: Column(
            children: [
              if (lowStockProducts.isNotEmpty)
                _GlobalStockWarning(
                  company: currentBusinessName,
                  warehouse: currentWarehouse,
                  count: lowStockProducts.length,
                  mongolian: _mongolian,
                  onTap: _showLowStockDetails,
                ),
              Expanded(
                child: page == 0
                    ? _salesPage()
                    : page == 1
                    ? apiToken.isEmpty
                          ? const ExpensePage()
                          : ZarlagaInvoicePage(apiToken: apiToken)
                    : page == 2
                    ? ProductsPage(
                        products: products,
                        warehouse: currentWarehouse,
                        stockFor: _stockFor,
                        apiToken: apiToken,
                        onReload: _refreshProductsWithoutClearingCart,
                      )
                    : page == 4
                    ? _ReferencePage(apiToken: apiToken)
                    : IncomingInvoicesPage(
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
  );

  Widget _salesPage() => Column(
    children: [
      _TopBar(
        title: _t('Борлуулалт', 'Point of sale'),
        subtitle: _formatInvoiceDate(DateTime.now()),
        trailing: Row(
          children: [
            _ConnectionPill(
              connected: isApiConnected,
              loading: apiBusy,
              onTap: _showApiConnection,
              mongolian: _mongolian,
            ),
            const SizedBox(width: 10),
            _profileMenu(
              child: const CircleAvatar(
                radius: 16,
                backgroundColor: Color(0xFFE3EBE5),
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
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 545) {
              return Row(
                children: [
                  Expanded(child: _salesCatalog()),
                  SizedBox(
                    width: constraints.maxWidth >= 760 ? 318 : 275,
                    child: _salesOrder(),
                  ),
                ],
              );
            }
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                        value: false,
                        label: Text(_t('Бараа', 'Products')),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text(_t('Захиалга ($count)', 'Order ($count)')),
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

  void _resetProductSearch() {
    searchController.clear();
    setState(() => searchQuery = '');
  }

  Widget _salesCatalog() {
    final matchingProducts = visibleProducts;
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 23, 18, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: searchController,
            onChanged: (value) => setState(() => searchQuery = value.trim()),
            decoration: InputDecoration(
              hintText: _t('Бараа хайх…', 'Search products…'),
              prefixIcon: const Icon(Icons.search, size: 19),
              suffixIcon: searchController.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: _t('Хайлтыг арилгах', 'Clear search'),
                      onPressed: _resetProductSearch,
                      icon: const Icon(Icons.close, size: 17),
                    ),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: lineColor),
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
          const SizedBox(height: 20),
          _categoryChips(),
          const SizedBox(height: 21),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                searchQuery.isNotEmpty
                    ? _t('Хайлтын үр дүн', 'Search results')
                    : selectedCategory == 'All items'
                    ? _t('Бүх бараа', 'All products')
                    : selectedCategory,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              Text(
                _t(
                  '${matchingProducts.length} бараа',
                  '${matchingProducts.length} found',
                ),
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: matchingProducts.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.search_off, color: muted, size: 28),
                          const SizedBox(height: 8),
                          Text(
                            _t(
                              'Тохирох бараа олдсонгүй',
                              'No matching products',
                            ),
                            textAlign: TextAlign.center,
                          ),
                          if (searchQuery.isNotEmpty ||
                              selectedCategory != 'All items')
                            TextButton(
                              onPressed: () {
                                _resetProductSearch();
                                setState(() => selectedCategory = 'All items');
                              },
                              child: Text(
                                _t('Бүх бараа харах', 'Show all products'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                : GridView.builder(
                    itemCount: matchingProducts.length,
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 200,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          mainAxisExtent: 155,
                        ),
                    itemBuilder: (context, i) => _ProductCard(
                      product: matchingProducts[i],
                      stock: _stockFor(matchingProducts[i]),
                      mongolian: _mongolian,
                      onTap: () => _addToCart(matchingProducts[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _salesOrder() => Container(
    color: Colors.white,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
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
                  color: const Color(0xFFEAF2EC),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _t('$count бараа', count == 1 ? '1 item' : '$count items'),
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
                icon: const Icon(Icons.delete_outline, size: 19),
                tooltip: _t('Захиалгыг цэвэрлэх', 'Clear order'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              _cartContents(),
              const Divider(height: 1),
              _orderTotals(),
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
    setState(() {
      cart.clear();
      lineNotes.clear();
    });
  }

  Widget _categoryChips() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: categoryOptions
          .map(
            (option) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _CategoryChip(
                label: option.key == 'All items'
                    ? _t('Бүгд', 'All items')
                    : option.value,
                active: selectedCategory == option.key,
                onTap: () => setState(() => selectedCategory = option.key),
              ),
            ),
          )
          .toList(),
    ),
  );

  Widget _cartContents() => cart.isEmpty
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.shopping_bag_outlined,
                size: 34,
                color: Color(0xFFCAD3CC),
              ),
              SizedBox(height: 12),
              Text(
                _t('Захиалга хоосон байна', 'Your order is empty'),
                style: TextStyle(color: muted, fontSize: 13),
              ),
              SizedBox(height: 4),
              Text(
                _t('Бараа сонгож нэмнэ үү', 'Select an item to get started'),
                style: TextStyle(color: Color(0xFFA3ADA6), fontSize: 11),
              ),
            ],
          ),
        )
      : ListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: cart.entries
              .map(
                (e) => _CartLine(
                  product: products[e.key],
                  quantity: e.value,
                  onMinus: () => setState(() {
                    if (e.value <= 1) {
                      cart.remove(e.key);
                      lineNotes.remove(e.key);
                    } else {
                      cart[e.key] = e.value - 1;
                    }
                  }),
                  onPlus: () => _addToCart(products[e.key]),
                  note: lineNotes[e.key] ?? '',
                  onNoteChanged: (value) =>
                      setState(() => lineNotes[e.key] = value),
                ),
              )
              .toList(),
        );

  Widget _orderTotals() => Padding(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (apiToken.isNotEmpty) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  _t('Харилцагч', 'Customer'),
                  style: TextStyle(color: muted, fontSize: 11),
                ),
              ),
              IconButton(
                tooltip: _t('Харилцагч нэмэх', 'Add company'),
                visualDensity: VisualDensity.compact,
                onPressed: apiBusy ? null : _showAddCompanyDialog,
                icon: const Icon(Icons.person_add_alt_1_outlined, size: 17),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (apiCompanies.isNotEmpty)
            _ReferenceDropdown(
              key: ValueKey(selectedApiCompanyId),
              initialValue:
                  apiCompanies.any(
                    (item) => item['id']?.toString() == selectedApiCompanyId,
                  )
                  ? selectedApiCompanyId
                  : null,
              decoration: InputDecoration(
                hintText: _t('Харилцагч сонгох', 'Select customer'),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              items: apiCompanies
                  .map(
                    (company) => DropdownMenuItem(
                      value: company['id']?.toString(),
                      child: Text(
                        _refName(company),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (id) => setState(() => selectedApiCompanyId = id),
            )
          else
            Text(
              _t(
                'Харилцагч байхгүй. + товчоор нэмнэ үү.',
                'No companies loaded. Use + to add one.',
              ),
            ),
          const SizedBox(height: 9),
        ],
        TextField(
          controller: noteController,
          minLines: 1,
          maxLines: 2,
          decoration: InputDecoration(
            labelText: _t('Захиалгын тэмдэглэл', 'Order note'),
            prefixIcon: Icon(Icons.notes_outlined, size: 17),
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ),
        const SizedBox(height: 9),
        if (isApiConnected)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: Text(
              _t('Нэхэмжлэхийн мэдээлэл', 'Invoice details'),
              style: TextStyle(fontSize: 11, color: muted),
            ),
            children: [
              TextField(
                readOnly: true,
                onTap: _pickInvoiceDate,
                decoration: InputDecoration(
                  labelText: _t('Нэхэмжлэхийн огноо', 'Invoice date'),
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
                    'НӨАТ-тай дансны дугаар',
                    'VAT bank account number',
                  ),
                ),
              ),
              const SizedBox(height: 7),
              TextField(
                controller: noVatAccountController,
                decoration: InputDecoration(
                  labelText: _t(
                    'НӨАТ-гүй дансны дугаар',
                    'No-VAT bank account number',
                  ),
                ),
              ),
            ],
          ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              _t('Дүн', 'Subtotal'),
              style: TextStyle(color: muted, fontSize: 12),
            ),

            Text(
              '₮${_money(total)}',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              _t('НӨАТ (10%)', 'VAT (10%)'),
              style: TextStyle(color: muted, fontSize: 12),
            ),

            Text(
              '₮${_money(vat)}',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _t('НӨАТ-ын төрөл', 'VAT type'),
              style: TextStyle(color: muted, fontSize: 11),
            ),
            _VatChoice(
              label: _t('НӨАТ-тай', 'With VAT'),
              selected: withVat,
              onTap: () {
                if (!apiBusy) setState(() => withVat = true);
              },
            ),
            _VatChoice(
              label: _t('НӨАТ-гүй', 'Without VAT'),
              selected: !withVat,
              onTap: () {
                if (!apiBusy) setState(() => withVat = false);
              },
            ),
          ],
        ),
        if (apiToken.isNotEmpty && !isApiConnected)
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              _t(
                'Нөөц ачаалагдсаны дараа захиалга хадгална.',
                'Orders can be saved after stock loads.',
              ),
            ),
          ),
      ],
    ),
  );

  Widget _checkoutFooter() => Container(
    color: const Color(0xFFF5F8FC),
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              _t('Нийт төлөх', 'Total due'),
              style: TextStyle(
                color: ink,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),

            Text(
              '₮${_money(total + vat)}',
              style: const TextStyle(
                color: ink,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          height: 43,
          child: FilledButton(
            onPressed:
                count == 0 ||
                    apiBusy ||
                    (apiToken.isNotEmpty &&
                        (!isApiConnected || selectedApiCompanyId == null))
                ? null
                : () => _checkout(context, includeVat: withVat),
            style: FilledButton.styleFrom(
              backgroundColor: green,
              disabledBackgroundColor: const Color(0xFFDDE3DE),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.receipt_long_outlined, size: 17),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    apiToken.isEmpty
                        ? _t('Демо захиалга', 'Demo order')
                        : _t('Захиалга хадгалах', 'Save order'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 6),
                if (apiBusy)
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                else
                  const Icon(Icons.arrow_forward, size: 16),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _checkout(
    BuildContext context, {
    required bool includeVat,
  }) async {
    if (apiBusy || cart.isEmpty) return;
    if (apiToken.isEmpty) {
      final demoTotal = total + (includeVat ? total * .1 : 0);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Демо захиалга'),
          content: Text(
            'Нийт дүн ₮${_money(demoTotal)}. Зөвхөн демо нөөцөд бүртгэнэ.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Цуцлах'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Дуусгах'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      setState(() {
        final adjustments = stockAdjustments[selectedCompany]!;
        for (final entry in cart.entries) {
          adjustments[entry.key] = (adjustments[entry.key] ?? 0) - entry.value;
        }
        cart.clear();
        lineNotes.clear();
      });
      return;
    }
    if (!isApiConnected || selectedApiCompanyId == null) return;

    setState(() {
      apiBusy = true;
      apiError = null;
    });
    try {
      final response = await _submitApiOrder(includeVat: includeVat);
      final data = response['data'] as Map;
      final id = data['id'] as String;
      final number = data['invoiceNumber'] as String;
      if (mounted) await _showSavedOrder(id, number, includeVat);
    } catch (error) {
      if (mounted) {
        setState(() => apiError = '$error');
        _notice(context, 'Захиалга баталгаажсангүй. $error', failed: true);
      }
    } finally {
      if (mounted) setState(() => apiBusy = false);
    }
  }

  Future<void> _showSavedOrder(String id, String number, bool includeVat) {
    Future<Map<String, dynamic>> details = _api.orderDetails(id);
    bool exporting = false;
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => FutureBuilder<Map<String, dynamic>>(
          future: details,
          builder: (context, snapshot) {
            final order = snapshot.data;
            final paid = order?['is_paid'] == true;
            Future<void> export({required bool print}) async {
              if (order == null || exporting) return;
              update(() => exporting = true);
              try {
                final name =
                    'Oyudent-${number.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '-')}.pdf';
                if (print) {
                  await Printing.layoutPdf(
                    name: name,
                    format: PdfPageFormat.a4,
                    onLayout: (format) => buildOrderPdf(
                      order,
                      format: format,
                      includeVat: includeVat,
                    ),
                  );
                } else {
                  final bytes = await buildOrderPdf(
                    order,
                    format: PdfPageFormat.a4,
                    includeVat: includeVat,
                  );
                  await FilePicker.platform.saveFile(
                    dialogTitle: 'Нэхэмжлэл хадгалах',
                    fileName: name,
                    type: FileType.custom,
                    allowedExtensions: ['pdf'],
                    bytes: bytes,
                  );
                }
              } catch (error) {
                if (mounted) {
                  _notice(
                    this.context,
                    'Нэхэмжлэлийг гаргаж чадсангүй. $error',
                    failed: true,
                  );
                }
              } finally {
                if (dialogContext.mounted) update(() => exporting = false);
              }
            }

            return AlertDialog(
              title: const Text('Захиалга хадгалагдлаа'),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText('Нэхэмжлэлийн дугаар $number'),
                    const SizedBox(height: 8),
                    if (order != null) ...[
                      Text('Төлбөр: ${paid ? 'Төлөгдсөн' : 'Төлөгдөөгүй'}'),
                      if (order['status_name'] case final String status
                          when status.isNotEmpty)
                        Text('Захиалгын төлөв: $status'),
                      const SizedBox(height: 6),
                      Text(
                        'Нийт дүн ${_orderMoney(_orderNumber(order['total']))}',
                      ),
                    ] else if (snapshot.hasError) ...[
                      const Text(
                        'Захиалга бүртгэгдсэн. Нэхэмжлэлийн дэлгэрэнгүйг татаж чадсангүй.',
                      ),
                      TextButton(
                        onPressed: () {
                          final next = _api.orderDetails(id);
                          update(() {
                            details = next;
                          });
                        },
                        child: const Text('Дахин ачаалах'),
                      ),
                    ] else
                      const LinearProgressIndicator(),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: exporting
                      ? null
                      : () => Navigator.pop(dialogContext),
                  child: const Text('Хаах'),
                ),
                OutlinedButton.icon(
                  onPressed: order == null || exporting
                      ? null
                      : () => export(print: false),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('PDF хадгалах'),
                ),
                FilledButton.icon(
                  onPressed: order == null || exporting
                      ? null
                      : () => export(print: true),
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Хэвлэх'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
