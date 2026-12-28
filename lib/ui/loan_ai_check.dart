part of '../main.dart';

/// The model gets counts only, separately from the deterministic totals.
class _LoanAiCheck extends StatefulWidget {
  const _LoanAiCheck({
    required this.contracts,
    required this.rows,
    required this.schedule,
    required this.dates,
    required this.missing,
    required this.other,
    this.autoRun = false,
  });
  final bool autoRun;
  final int contracts, rows, schedule, dates, missing, other;
  factory _LoanAiCheck.ledger(LoanOverview data, int held) => _LoanAiCheck(
    contracts: data.contracts,
    rows: data.total.rows,
    schedule: 0,
    dates: data.dateIssues,
    missing: data.total.checks,
    other: held,
  );
  factory _LoanAiCheck.documents(Map<ReviewedAgreement, Set<String>> issues) {
    int schedule = 0, dates = 0, other = 0, rows = 0;
    for (final entry in issues.entries) {
      rows += entry.key.rows.length;
      var money = false, date = false, check = false;
      for (final line in entry.value) {
        final label = line.toLowerCase();
        if (label.contains('огноо') || label.contains('хугацаа'))
          date = true;
        else if (label.contains('хуваар') ||
            label.contains('дүн') ||
            label.contains('урьдчилгаа'))
          money = true;
        else
          check = true;
      }
      if (money) schedule++;
      if (date) dates++;
      if (check) other++;
    }
    return _LoanAiCheck(
      contracts: issues.length,
      rows: rows,
      schedule: schedule,
      dates: dates,
      missing: 0,
      other: other,
    );
  }

  @override
  State<_LoanAiCheck> createState() => _LoanAiCheckState();
}

class _LoanAiCheckState extends State<_LoanAiCheck> {
  @override
  void initState() {
    super.initState();
    if (widget.autoRun && widget.contracts > 0) review();
  }

  LocalLoanAi? task;
  String? message;
  bool error = false;

  @override
  void didUpdateWidget(_LoanAiCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.contracts != oldWidget.contracts ||
        widget.rows != oldWidget.rows ||
        widget.schedule != oldWidget.schedule ||
        widget.missing != oldWidget.missing ||
        widget.dates != oldWidget.dates ||
        widget.other != oldWidget.other) {
      task?.cancel();
      task = null;
      message = null;
    }
  }

  @override
  void dispose() {
    task?.cancel();
    super.dispose();
  }

  Future<void> review() async {
    if (task != null) {
      task?.cancel();
      setState(() {
        task = null;
        message = null;
      });
      return;
    }
    final run = LocalLoanAi();
    setState(() {
      task = run;
      message = null;
      error = false;
    });
    String next;
    bool failed = false;
    try {
      next = await run.review(
        contracts: widget.contracts,
        rows: widget.rows,
        scheduleErrors: widget.schedule,
        dateErrors: widget.dates,
        missingPayments: widget.missing,
        otherIssues: widget.other,
      );
    } on FormatException catch (e) {
      next = e.message;
      failed = true;
    } catch (_) {
      next = 'Дотоод AI ажилласангүй. Дахин оролдоно уу.';
      failed = true;
    }
    if (mounted && task == run)
      setState(() {
        task = null;
        message = next;
        error = failed;
      });
  }

  @override
  Widget build(BuildContext context) {
    final working = task != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF2F0FC),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          if (working)
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            const Icon(Icons.auto_awesome, size: 18, color: violet),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              working
                  ? 'Энэ компьютер дээр шалгаж байна…'
                  : message ??
                        '${widget.contracts} гэрээ · ${widget.rows} төлөлт. AI зөвхөн нэгтгэсэн тоог шалгана.',
              style: TextStyle(fontSize: 12, color: error ? errorInk : ink),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: widget.contracts > 0 ? review : null,
            child: Text(
              working ? 'Цуцлах' : 'AI шалгах',
              style: const TextStyle(
                color: violet,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
