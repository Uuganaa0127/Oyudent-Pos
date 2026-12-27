/// A suggestion to show in the import preview. Candidate values are POS
/// company IDs. An unresolved match must stay unlinked until reviewed.
class LoanCompanyMatch {
  LoanCompanyMatch(this.companyId, this.reason, Iterable<String> candidates)
    : candidates = List.unmodifiable(candidates);

  final String? companyId;
  final String reason;
  final List<String> candidates;
}

typedef _Index = Map<String, Set<String>>;

/// Index the reference data once for a batch of agreements. Repeated rows
/// for a single ID are harmless, while distinct IDs remain separate choices.
class LoanCompanyDirectory {
  final _Index _registrations = {}, _names = {}, _phones = {};
  final _withName = <String>{}, _withPhone = <String>{};

  LoanCompanyDirectory(List<Map<String, dynamic>> companies) {
    for (final row in companies) {
      final id = _text(row['id']);
      if (id.isEmpty) continue;
      void index(_Index map, String key) {
        if (key.isNotEmpty) (map[key] ??= <String>{}).add(id);
      }

      for (final field in const [
        'name',
        'mnName',
        'mn_name',
        'title',
        'company_name',
        'companyName',
      ]) {
        final name = _name(_text(row[field]));
        if (name.isNotEmpty) _withName.add(id);
        index(_names, name);
      }
      for (final field in const [
        'register_number',
        'registerNumber',
        'company_register_number',
        'companyRegisterNumber',
        'companyRegister',
        'registrationNumber',
        'regNo',
      ]) {
        index(_registrations, _registration(_text(row[field])));
      }
      for (final field in const [
        'contact_phone_number',
        'contactPhoneNumber',
        'phone_number',
        'phoneNumber',
        'phone',
        'company_phone',
        'contact_phone',
        'company_contact_phone_number',
        'company_phone_number',
      ]) {
        final raw = _text(row[field]);
        if (raw.isEmpty) continue;
        for (final value in raw.split(RegExp(r'[,;/\n]'))) {
          final number = _phone(value);
          if (number.isNotEmpty) _withPhone.add(id);
          index(_phones, number);
        }
      }
    }
  }

  LoanCompanyMatch match({
    required String borrower,
    String? registration,
    String? phone,
  }) {
    final reg = registration?.trim() ?? '';
    final number = _phone(phone ?? '');
    final byReg = _registrations[_registration(reg)] ?? const <String>{};
    final byName = _names[_name(borrower)] ?? const <String>{};
    final byPhone = _phones[number] ?? const <String>{};
    final choices = {...byReg, ...byName, ...byPhone};

    LoanCompanyMatch review(String reason) =>
        LoanCompanyMatch(null, reason, choices);
    LoanCompanyMatch found(String id, String reason) =>
        LoanCompanyMatch(id, reason, [id]);

    bool phoneConflict(String id) =>
        number.isNotEmpty &&
        (_withPhone.contains(id) || byPhone.isNotEmpty) &&
        !byPhone.contains(id);

    if (reg.isNotEmpty) {
      // Never fall back to a name when an explicit identifier failed.
      if (byReg.isEmpty)
        return review('Регистр таарсангүй. Гараар шалгана уу.');
      if (byReg.length > 1)
        return review('Нэг регистртэй хэд хэдэн байгууллага байна.');
      final id = byReg.single;
      if (borrower.trim().isNotEmpty &&
          (_withName.contains(id) || byName.isNotEmpty) &&
          !byName.contains(id)) {
        return review('Регистр болон байгууллагын нэр зөрж байна.');
      }
      if (phoneConflict(id))
        return review('Регистр болон утасны дугаар зөрж байна.');
      return found(id, 'Регистр таарсан');
    }

    if (byName.length == 1) {
      final id = byName.single;
      if (phoneConflict(id))
        return review('Нэр болон утасны дугаар зөрж байна.');
      return found(id, 'Байгууллагын нэр таарсан');
    }
    if (byName.length > 1) {
      final both = byName.intersection(byPhone);
      if (both.length == 1)
        return found(both.single, 'Нэр, утасны дугаар таарсан');
      return review('Ижил нэртэй байгууллагуудаас сонгоно уу.');
    }
    if (byPhone.isNotEmpty)
      return review('Зөвхөн утасны дугаар таарсан. Нэрийг шалгана уу.');
    return review('Тохирох байгууллага олдсонгүй.');
  }

  static String _text(Object? value) =>
      value is String || value is int ? value.toString().trim() : '';

  static String _name(String text) {
    if (text.isEmpty) return '';
    final name = text
        .toLowerCase()
        .replaceAll('и\u0306', 'й')
        .replaceAll('е\u0308', 'ё')
        .replaceAll(RegExp(r'["“”«»]'), '')
        .trim()
        .replaceFirst(RegExp(r'(?:^|[\s,]+)(?:ххк|l\.?l\.?c)\.?$'), '')
        .replaceAll(RegExp(r'[\s\-‐‑–—]+'), '');
    if (name.length < 3 ||
        !RegExp(r'[a-zа-яёөү]').hasMatch(name) ||
        const {'null', 'unknown', 'нэргүй', 'тодорхойгүй'}.contains(name)) {
      return '';
    }
    return name;
  }

  static String _registration(String text) {
    if (text.isEmpty) return '';
    final code = text
        .trim()
        .toLowerCase()
        .replaceFirst(
          RegExp(r'^(?:р\.?д\.?|регистр(?:ийн\s+дугаар)?)\s*[:№#\s]\s*'),
          '',
        )
        .replaceAll(RegExp(r'[\s-]'), '');
    // Preserve leading zeroes and do not reduce a personal ID to its digits.
    if (code == '0000000') return '';
    return RegExp(r'^(?:\d{7}|[a-zа-яёөү]{2}\d{8})$').hasMatch(code)
        ? code
        : '';
  }

  static String _phone(String text) {
    final digits = text.replaceAll(RegExp(r'[\s()\-]'), '');
    return RegExp(r'^(?:(?:\+|00)?976)?([1-9]\d{7})$')
            .firstMatch(digits)
            ?.group(1) ??
        '';
  }
}
