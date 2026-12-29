import 'dart:convert';
import 'dart:io';

/// Only committed, account-scoped business records are passed here.
/// Keep the newest copy, the previous version and the last pre-sync snapshot.
/// A backup is never automatically replayed into the sales queue.
class PosBackup {
  static final _errors = <String>{};
  static bool failed(File source) => _errors.contains(source.absolute.path);

  static File location(File source, [String slot = 'latest']) => File(
    '${source.parent.path}/backups/${source.uri.pathSegments.last}.$slot.bak',
  );

  static void save(File source, {bool beforeSync = false}) {
    final key = source.absolute.path;
    try {
      if (!source.existsSync()) return;
      final dest = location(source, beforeSync ? 'before-sync' : 'latest');
      dest.parent.createSync(recursive: true);
      final stage = File('${dest.path}.$pid.part');
      source.copySync(stage.path);
      if (!beforeSync && dest.existsSync()) {
        dest.renameSync(location(source, 'previous').path);
      }
      stage.renameSync(dest.path);
      _errors.remove(key);
    } on FileSystemException {
      // Never report an already committed sale as failed and cause a retry.
      _errors.add(key);
    }
  }
}

class PosSyncLog {
  const PosSyncLog({this.lastSuccess, this.attempt, this.issues = const []});
  final DateTime? lastSuccess, attempt;
  final List<String> issues;

  static PosSyncLog read(File file, String user) {
    try {
      if (!file.existsSync()) return const PosSyncLog();
      final data = jsonDecode(file.readAsStringSync());
      if (data is Map && data['account'] == user && data['issues'] is List) {
        return PosSyncLog(
          lastSuccess: DateTime.tryParse('${data['lastSuccess']}'),
          attempt: DateTime.tryParse('${data['attempt']}'),
          issues: (data['issues'] as List).whereType<String>().toList(),
        );
      }
    } on Exception {
      /* The register can still operate without the log. */
    }
    return const PosSyncLog(issues: ['Өмнөх синкийн түүхийг уншиж чадсангүй.']);
  }

  PosSyncLog record(
    DateTime now,
    Iterable<String> problems, {
    required bool complete,
  }) {
    final errors = problems.toSet().toList();
    return PosSyncLog(
      lastSuccess: complete && errors.isEmpty ? now.toUtc() : lastSuccess,
      attempt: now.toUtc(),
      issues: errors,
    );
  }

  Map<String, dynamic> json(String account) => {
    'account': account,
    'lastSuccess': lastSuccess?.toUtc().toIso8601String(),
    'attempt': attempt?.toUtc().toIso8601String(),
    'issues': issues,
  };
}
