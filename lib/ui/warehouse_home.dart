part of '../main.dart';

class WarehouseHome extends StatefulWidget {
  const WarehouseHome({super.key, required this.token, required this.userName});
  final String token, userName;
  @override
  State<WarehouseHome> createState() => _WarehouseHomeState();
}

class _WarehouseHomeState extends State<WarehouseHome> {
  static const labels = ['Бараа', 'Орлого', 'Туслах утга'];
  static const icons = [
    Icons.inventory_2_outlined,
    Icons.move_to_inbox_outlined,
    Icons.tune,
  ];
  late final api = OyudentApi(widget.token);
  List<Map<String, dynamic>> branches = [], catalog = [];
  List<_ProductGroup> groups = [];
  String? branch, issue;
  int tab = 0, revision = 0;
  bool busy = true;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({String? selected}) async {
    final version = ++revision;
    setState(() {
      busy = true;
      issue = null;
      branch = selected ?? branch;
      groups = [];
    });
    try {
      final data = await Future.wait([
        api.get('/branch/ref'),
        api.get('/product/list?no_paginate=1&sort=-created_at,-id'),
      ]);
      if (!mounted || version != revision) return;
      final locations = _asMapList(data.first)
          .where((b) => b['id'] != null)
          .toList();
      final products = _asMapList(data.last);
      final id = locations.any((b) => b['id'].toString() == branch)
          ? branch
          : locations.isEmpty
          ? null
          : locations.first['id'].toString();
      final stock = id == null
          ? <Map<String, dynamic>>[]
          : await _incomingStocks(api, id);
      if (!mounted || version != revision) return;
      setState(() {
        branches = locations;
        branch = id;
        catalog = products;
        groups = _ProductGroup.byProduct(_mergeWarehouseStock(products, stock));
        busy = false;
      });
    } catch (e) {
      if (mounted && version == revision)
        setState(() {
          issue = e.toString();
          busy = false;
        });
    }
  }

  String branchName(Map<String, dynamic> b) =>
      (b['name'] ?? b['branch_name'] ?? b['id']).toString();

  Widget page() {
    if (tab == 2) return _ReferencePage(apiToken: widget.token);
    if (busy) return const Center(child: CircularProgressIndicator());
    if (issue != null)
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(issue!, textAlign: TextAlign.center),
            TextButton(onPressed: load, child: const Text('Дахин оролдох')),
          ],
        ),
      );
    if (branch == null)
      return const Center(
        child: Text('Таны бүртгэлд салбар оноогоогүй байна.'),
      );
    if (tab == 1)
      return IncomingInvoicesPage(
        key: ValueKey(branch),
        branches: branches,
        apiToken: widget.token,
        initialBranchId: branch,
        onReload: load,
        onStock: (id, stock) {
          if (id != branch) return false;
          setState(
            () => groups = _ProductGroup.byProduct(
              _mergeWarehouseStock(catalog, stock),
            ),
          );
          return true;
        },
      );
    return ProductsPage(
      groups: groups,
      warehouse: branchName(
        branches.firstWhere((b) => b['id'].toString() == branch),
      ),
      stockFor: (p) => p.oyudentStock,
      apiToken: widget.token,
      onReload: load,
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 800;
    return Scaffold(
      appBar: AppBar(
        title: Text(wide ? 'Оюудент агуулах' : 'Агуулах'),
        actions: [
          if (branches.isNotEmpty)
            SizedBox(
              width: wide ? 200 : 132,
              child: DropdownButton<String>(
                isExpanded: true,
                value: branch,
                items: branches
                    .map(
                      (b) => DropdownMenuItem(
                        value: b['id'].toString(),
                        child: Text(
                          branchName(b),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: busy
                    ? null
                    : (v) {
                        if (v != null && v != branch) load(selected: v);
                      },
              ),
            ),
          IconButton(
            tooltip: 'Гарах · ${widget.userName}',
            icon: const Icon(Icons.logout),
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute(
                builder: (_) => const LoginPage(warehouse: true),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Row(
          children: [
            if (wide)
              NavigationRail(
                labelType: NavigationRailLabelType.all,
                selectedIndex: tab,
                onDestinationSelected: (v) => setState(() => tab = v),
                destinations: List.generate(
                  labels.length,
                  (i) => NavigationRailDestination(
                    icon: Icon(icons[i]),
                    label: Text(labels[i]),
                  ),
                ),
              ),
            Expanded(child: page()),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: tab,
              onDestinationSelected: (v) => setState(() => tab = v),
              destinations: List.generate(
                labels.length,
                (i) => NavigationDestination(
                  icon: Icon(icons[i]),
                  label: labels[i],
                ),
              ),
            ),
    );
  }
}
