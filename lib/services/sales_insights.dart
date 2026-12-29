import 'dart:math' as math;

import 'daily_agent.dart';
import 'invoice_payment.dart';
import 'loans.dart';
import 'payment_register.dart';

/// Monetary totals use the POS minor units. An unknown settlement is never
/// counted as a confirmed debt. Company IDs, not display names, group buyers.
class BranchFigures {
  BranchFigures(this.id, this.name);
  final String id, name;
  int daily = 0,
      delivered = 0,
      pending = 0,
      outstanding = 0,
      unknown = 0,
      queued = 0;
  int? collected;
  DateTime? updated;
  bool available = false;
}

class CustomerPurchases {
  CustomerPurchases(this.name, this.id);
  final String name, id;
  int total = 0, invoices = 0, due = 0, unknown = 0;
  String last = '';
  final quantities = <String, num>{};
  String get favorite => _rank(quantities).firstOrNull?.key ?? '';
}

List<MapEntry<String, num>> _rank(Map<String, num> values) =>
    values.entries.toList()..sort(
      (a, b) => a.value == b.value
          ? a.key.compareTo(b.key)
          : b.value.compareTo(a.value),
    );

typedef StockIdentity = (String, String);
StockIdentity? salesItemKey(Map row) {
  final id = '${row['product_id'] ?? row['productId'] ?? ''}'.trim();
  final variant =
      '${row['product_variant_id'] ?? row['variant_id'] ?? row['variantId'] ?? ''}'
          .trim();
  return id.isEmpty ? null : (id, variant);
}

class StockDemand {
  StockDemand(this.name, this.units, this.stock);
  final String name;
  final num units, stock;
  // One week of cover at the last 30 calendar days' delivered unit rate.
  int get forecast => (units * 7 / 30).ceil();
  int get suggested => math.max(0, (forecast - stock).ceil());
}

class SalesInsights {
  SalesInsights(DateTime date, this.current)
    : today = DateTime.utc(date.year, date.month, date.day);
  final String current;
  final DateTime today;
  late final day = loanDate(today);
  late final first = loanDate(today.subtract(const Duration(days: 29)));
  final branches = <String, BranchFigures>{};
  final customers = <String, CustomerPurchases>{};
  final _seen = <(String, String)>{};
  final _unitDays = <String, Map<String, num>>{};
  final _volumes = <StockIdentity, num>{};
  final _productNames = <String, String>{};
  final revenue = <String, int>{};
  int missing = 0, sampled = 0;
  int incompleteInvoices = 0;
  BranchFigures get selected => branches[current]!;
  bool get complete => missing == 0 && incompleteInvoices == 0;

  void include(
    RecordRow row,
    InvoicePayment payment,
    List<RecordRow> lines, {
    required bool transfer,
  }) {
    final id = '${row['id'] ?? ''}', branch = '${row['branch_id'] ?? ''}';
    final figures = branches[branch];
    if (transfer || figures == null || id.isEmpty || !_seen.add((branch, id)))
      return;
    final status = row['status_code'];
    if (status != 'ORDER_STATUS_DELIVERED') {
      if (const {
        'ORDER_STATUS_PENDING',
        'ORDER_STATUS_PROCESSING',
        'ORDER_STATUS_SHIPPING',
        'ORDER_STATUS_FAILED_DELIVERY',
      }.contains(status))
        figures.pending++;
      return;
    }
    final date = reportInvoiceDay(row);
    final total = invoiceTotal(row);
    final due =
        payment.remaining ??
        switch (payment.state) {
          PaymentState.paid => 0,
          PaymentState.unpaid => total,
          _ => null,
        };
    if (due != null && due >= 0) {
      figures.outstanding += due;
    } else {
      figures.unknown++;
    }
    if (date == day) {
      if (total != null) figures.daily += total;
      figures.delivered++;
    }
    if (branch != current) return;
    if (total == null || date == null) incompleteInvoices++;
    if (date == null || date.compareTo(first) < 0 || date.compareTo(day) > 0)
      return;
    if (total != null) revenue[date] = (revenue[date] ?? 0) + total;
    final buyerId = '${row['company_id'] ?? ''}'.trim();
    CustomerPurchases? buyer;
    if (buyerId.isNotEmpty) {
      buyer = customers.putIfAbsent(
        buyerId,
        () => CustomerPurchases('${row['company_name'] ?? '—'}', buyerId),
      );
      buyer.invoices++;
      buyer.total += total ?? 0;
      if (due == null) {
        buyer.unknown++;
      } else {
        buyer.due += due;
      }
      if (buyer.last.compareTo(date) < 0) buyer.last = date;
    }
    sampled++;
    var invalid = lines.isEmpty;
    for (final line in lines) {
      final qty = num.tryParse('${line['quantity']}');
      final key = salesItemKey(line);
      final name = '${line['product_name'] ?? line['name'] ?? ''}'.trim();
      if (key == null ||
          qty == null ||
          !qty.isFinite ||
          qty <= 0 ||
          name.isEmpty) {
        invalid = true;
        continue;
      }
      _productNames[key.$1] = name;
      final units = _unitDays[date] ??= {};
      units[key.$1] = (units[key.$1] ?? 0) + qty;
      _volumes[key] = (_volumes[key] ?? 0) + qty;
      if (buyer != null)
        buyer.quantities[name] = (buyer.quantities[name] ?? 0) + qty;
    }
    if (invalid) missing++;
  }

  List<MapEntry<String, num>> top({int days = 1, int offset = 0}) {
    final sold = <String, num>{};
    for (var i = offset; i < days + offset; i++) {
      final date = loanDate(today.subtract(Duration(days: i)));
      _unitDays[date]?.forEach((id, qty) => sold[id] = (sold[id] ?? 0) + qty);
    }
    return _rank(sold)
        .map((e) => MapEntry(_productNames[e.key]!, e.value))
        .toList();
  }

  List<CustomerPurchases> get buyers =>
      customers.values.toList()..sort((a, b) => b.total.compareTo(a.total));

  List<StockDemand> restock(
    Map<StockIdentity, ({String name, num stock})> inventory,
  ) {
    final result = <StockDemand>[];
    for (final e in _volumes.entries) {
      final live = inventory[e.key];
      if (live == null || !live.stock.isFinite) continue;
      result.add(StockDemand(live.name, e.value, live.stock));
    }
    return result..sort((a, b) => b.suggested.compareTo(a.suggested));
  }
}

enum ShopIntent {
  bestseller,
  warehouse,
  buyer,
  forecast,
  sales,
  collection,
  outstanding,
  overdue,
}

/// Bilingual, offline lookup. No transaction, prompt or customer is transmitted.
class ShopQuestion {
  ShopQuestion(String question) {
    final q = clean(question);
    bool has(String p) => RegExp(p).hasMatch(q);
    offset = has('өчигдөр|yesterday') ? 1 : 0;
    days = has('30 хоног|сард|month')
        ? 30
        : has('долоо хоног|7 хоног|week')
        ? 7
        : 1;
    intent =
        has(
          'их зараг|топ бараа|шилдэг бараа|борлуулалттай бараа|эрэлттэй|best sell|bestsell|most sold|top product',
        )
        ? ShopIntent.bestseller
        : has('тавиур|агуулах|хаана|байршил|хэд үлд|shelf|where|warehouse|lot')
        ? ShopIntent.warehouse
        : has(
            'худалдан ав|худалд[а]?ж ав|авсан|харилцагч|үйлчлүүлэгч|customer|purchase|bought',
          )
        ? ShopIntent.buyer
        : has('захиал|татах|нөөц|таамаг|нөхөх|forecast|restock|reorder')
        ? ShopIntent.forecast
        : has('хэтэр|хоцор|overdue')
        ? ShopIntent.overdue
        : has('авлаг|өртэй|outstanding|debt')
        ? ShopIntent.outstanding
        : has('төлбөр|орлого|collected|payments')
        ? ShopIntent.collection
        : has('борлуул|зарагд|sales|revenue')
        ? ShopIntent.sales
        : ShopIntent.warehouse;
    const skip = {
      'хаана',
      'байна',
      'бна',
      'вэ',
      'бэ',
      'уу',
      'аль',
      'ямар',
      'хэд',
      'ширхэг',
      'хэдэн',
      'хэр',
      'үлдсэн',
      'үлдэгдэл',
      'тавиур',
      'тавиурт',
      'тавиурын',
      'дээр',
      'агуулах',
      'агуулахад',
      'агуулахын',
      'агуулахт',
      'байршил',
      'бараа',
      'нь',
      'лот',
      'дугаар',
      'харилцагч',
      'үйлчлүүлэгч',
      'юу',
      'авсан',
      'авалт',
      'авсанбэ',
      'худалдан',
      'худалдаж',
      'худалданавалт',
      'түүх',
      'түүхийг',
      'харуул',
      'ххк',
      'ххкын',
      'ххкний',
      'ххкийн',
      'миний',
      'ямрыг',
      'сүүлийн',
      'хоногт',
      'хоног',
      'сард',
      'энэ',
      'барааны',
      'авалтын',
      'customer',
      'summary',
      'history',
      'purchases',
      'purchase',
      'where',
      'today',
      'what',
      'did',
      'the',
      'is',
      'stock',
      'warehouse',
      'shelf',
      'of',
      'bought',
      'in',
      'lot',
      'show',
      'me',
      'which',
      'llc',
    };
    terms = q
        .split(' ')
        .where((t) => t.isNotEmpty && !skip.contains(t) && t != 'харилцагчийн')
        .toList();
  }
  late final int days, offset;
  late final ShopIntent intent;
  late final List<String> terms;
  static String clean(String v) =>
      v.toLowerCase().replaceAll(RegExp('[^a-zа-яёөү0-9]+'), ' ').trim();
  bool matches(String text) {
    final normalized = clean(text);
    return terms.every((t) => normalized.contains(t));
  }
}
