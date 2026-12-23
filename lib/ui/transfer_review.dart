part of '../main.dart';

String? _field(Map row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value != null && value.toString().trim().isNotEmpty)
      return value.toString();
  }
  return null;
}

String? _destinationBranch(Map order, List<Map<String, dynamic>> branches) {
  final explicit = _field(order, [
    'receiving_branch_id',
    'destination_branch_id',
    'to_branch_id',
    'receivingBranchId',
  ]);
  if (explicit != null) return explicit;
  final buyer = _field(order, ['company_id', 'companyId']);
  final name = _field(order, ['company_name'])?.trim().toLowerCase();
  final candidates = branches
      .where(
        (b) =>
            b['id'] != null &&
            b['id'].toString() != order['branch_id']?.toString() &&
            ((buyer != null && b['company_id']?.toString() == buyer) ||
                (name != null && _refName(b).trim().toLowerCase() == name)),
      )
      .toList();
  return candidates.length == 1 ? candidates.single['id'].toString() : null;
}
