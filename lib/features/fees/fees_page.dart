import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/fee_service.dart';
import '../../services/report_service.dart';
import '../../services/student_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Fees & payments.
///
/// Fee structures per course + academic year, student fee accounts with
/// instalments, manual payment recording (cash / cheque / DD / UPI or
/// online reference), printable receipts, reminders and collection
/// reports. There is NO payment gateway wired in: payments are recorded
/// manually and card details are never collected or stored.
class FeesPage extends StatefulWidget {
  const FeesPage({super.key});

  @override
  State<FeesPage> createState() => _FeesPageState();
}

class _FeesPageState extends State<FeesPage> {
  final _searchController = TextEditingController();
  String _query = '';
  int _section = 0; // 0 structures, 1 accounts, 2 payments
  String? _courseFilter;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _structures = [];
  List<Map<String, dynamic>> _feeRows = [];
  List<Map<String, dynamic>> _payments = [];
  List<Map<String, dynamic>> _students = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _academicYears = [];
  List<Map<String, dynamic>> _departments = [];

  User get _user => AuthService.instance.currentUser!;

  /// Principal / Administrator / HOD manage fees; student and parent
  /// are view-only (own / child's records); teacher has no fee access.
  bool get _canManage => AuthService.canWrite(_user.role, AppModule.fees);
  bool get _canAccess => AuthService.canAccess(_user.role, AppModule.fees);
  bool get _isStudentOrParent =>
      _user.role == AppRole.student || _user.role == AppRole.parent;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_canAccess) {
      // Teacher (and any role denied the fees module): load nothing.
      setState(() {
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = DatabaseService.instance;
      final service = FeeService.instance;
      String? ownStudentId;
      if (_user.role == AppRole.student) {
        final mine = await db.fetchAll(
          'students',
          equals: {'user_id': _user.id},
        );
        ownStudentId = mine.isEmpty ? null : mine.first['id'] as String;
      } else if (_user.role == AppRole.parent) {
        final child = await AuthService.instance.childOfParent(_user.id);
        ownStudentId = child?.id;
      }
      var structures = _isStudentOrParent
          ? <Map<String, dynamic>>[]
          : await service.listFeeStructures();
      // Student / parent only ever load their own (child's) rows. If no
      // linked student record exists they see nothing — never everyone.
      var feeRows = _isStudentOrParent
          ? (ownStudentId == null
                ? <Map<String, dynamic>>[]
                : await service.feesForStudent(ownStudentId))
          : await service.listStudentFees();
      var payments = _isStudentOrParent
          ? (ownStudentId == null
                ? <Map<String, dynamic>>[]
                : await service.paymentsForStudent(ownStudentId))
          : await db.fetchAll(
              'payment_records',
              orderBy: 'paid_at',
              ascending: false,
            );
      var students = await StudentService.instance.listStudents();
      final courses = await db.fetchAll('courses');
      final academicYears = await db.fetchAll('academic_years');
      final departments = await db.fetchAll('departments');
      if (_isStudentOrParent) {
        students = students.where((st) => st['id'] == ownStudentId).toList();
      }
      if (_user.role == AppRole.hod) {
        // HOD sees only their own department's fees.
        final deptCourseIds = courses
            .where((c) => c['department_id'] == _user.departmentId)
            .map((c) => c['id'] as String)
            .toSet();
        students = students
            .where((st) => deptCourseIds.contains(st['course_id']))
            .toList();
        final deptStudentIds = students.map((st) => st['id'] as String).toSet();
        structures = structures
            .where((st) => deptCourseIds.contains(st['course_id']))
            .toList();
        feeRows = feeRows
            .where((r) => deptStudentIds.contains(r['student_id']))
            .toList();
        payments = payments
            .where((pay) => deptStudentIds.contains(pay['student_id']))
            .toList();
      }
      if (!mounted) return;
      setState(() {
        _structures = structures;
        _feeRows = feeRows;
        _payments = payments;
        _students = students;
        _courses = courses;
        _academicYears = academicYears;
        _departments = departments;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load fees: ${friendlyError(e)}';
      });
    }
  }

  Map<String, dynamic>? _studentFor(String studentId) {
    final rows = _students.where((s) => s['id'] == studentId).toList();
    return rows.isEmpty ? null : rows.first;
  }

  String _courseName(String id) {
    final row = _courses.where((c) => c['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['name'] as String;
  }

  String _yearLabel(String id) {
    final row = _academicYears.where((y) => y['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['label'] as String;
  }

  String _money(double value) =>
      NumberFormat.currency(locale: 'en_IN', symbol: 'Rs ').format(value);

  List<Map<String, dynamic>> get _filteredFeeRows {
    var rows = _feeRows;
    if (_courseFilter != null) {
      final studentIds = _students
          .where((s) => s['course_id'] == _courseFilter)
          .map((s) => s['id'] as String)
          .toSet();
      rows = rows.where((r) => studentIds.contains(r['student_id'])).toList();
    }
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      rows = rows.where((r) {
        final student = _studentFor(r['student_id'] as String);
        final haystack =
            '${student?['full_name'] ?? ''} ${student?['roll_number'] ?? ''}'
                .toLowerCase();
        return haystack.contains(q);
      }).toList();
    }
    return rows;
  }

  void _snack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppTheme.error : AppTheme.textPrimary,
      ),
    );
  }

  /// Defence in depth: write handlers re-check permission even though
  /// their buttons are already hidden for read-only roles.
  bool _guardWrite() {
    if (_canManage) return true;
    _snack('You do not have permission to change fee records.', isError: true);
    return false;
  }

  Future<bool> _confirm(String title, String body) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _openStructureForm({Map<String, dynamic>? existing}) async {
    if (!_guardWrite()) return;
    // HOD manages only their own department's courses.
    final courses = _user.role == AppRole.hod
        ? _courses
              .where((c) => c['department_id'] == _user.departmentId)
              .toList()
        : _courses;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _FeeStructureDialog(
        existing: existing,
        courses: courses,
        academicYears: _academicYears,
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _generateAccounts(Map<String, dynamic> structure) async {
    if (!_guardWrite()) return;
    final picked = await showDialog<(int, DateTime)>(
      context: context,
      builder: (context) {
        var installments = 2;
        final dueDateController = TextEditingController(
          text: DateFormat('yyyy-MM-dd').format(DateTime(2026, 12, 15)),
        );
        String? dateError;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Generate fee accounts'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: installments,
                  decoration: const InputDecoration(
                    labelText: 'Number of instalments',
                  ),
                  items: [1, 2, 3, 4]
                      .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                      .toList(),
                  onChanged: (v) => setDialogState(() => installments = v ?? 2),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: dueDateController,
                  decoration: const InputDecoration(
                    labelText: 'First instalment due date (YYYY-MM-DD)',
                  ),
                ),
                if (dateError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    dateError!,
                    style: const TextStyle(color: AppTheme.error),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  final dueDate = DateTime.tryParse(
                    dueDateController.text.trim(),
                  );
                  if (dueDate == null) {
                    setDialogState(
                      () => dateError = 'Enter the due date as YYYY-MM-DD.',
                    );
                    return;
                  }
                  Navigator.of(context).pop((installments, dueDate));
                },
                child: const Text('Generate'),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    final ok = await _confirm(
      'Generate fee accounts',
      'Create fee accounts for every enrolled student of '
          '${_courseName(structure['course_id'] as String)} '
          '(${_yearLabel(structure['academic_year_id'] as String)}), '
          'split into ${picked.$1} instalment(s)? Students who already '
          'have an account are skipped.',
    );
    if (!ok) return;
    try {
      final total = structure['total_fee'];
      final count = await FeeService.instance.generateFeeAccounts(
        actor: _user,
        feeStructureId: structure['id'] as String,
        courseId: structure['course_id'] as String,
        totalFee: total is num ? total.toDouble() : 0,
        installments: picked.$1,
        firstDueDate: picked.$2,
      );
      _snack('Created $count fee account row(s).');
      await _load();
    } on Exception catch (e) {
      _snack('Could not generate: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _recordPayment(Map<String, dynamic> feeRow) async {
    if (!_guardWrite()) return;
    final picked = await showDialog<(double, String, String?)>(
      context: context,
      builder: (context) {
        final amountController = TextEditingController();
        final refController = TextEditingController();
        var mode = 'cash';
        String? amountError;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Record payment'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Balance: ${_money(FeeService.balanceOf(feeRow))}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: amountController,
                  decoration: const InputDecoration(labelText: 'Amount (Rs) *'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: mode,
                  decoration: const InputDecoration(
                    labelText: 'Payment mode *',
                  ),
                  items: FeeService.paymentModes
                      .map(
                        (m) => DropdownMenuItem<String>(
                          value: m,
                          child: Text(FeeService.paymentModeLabels[m] ?? m),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => mode = v ?? 'cash'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: refController,
                  decoration: const InputDecoration(
                    labelText: 'Transaction / cheque / UPI reference',
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Manual recording only — no payment gateway is '
                  'connected. Never enter card details here.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                ),
                if (amountError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    amountError!,
                    style: const TextStyle(color: AppTheme.error),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  final amount = double.tryParse(amountController.text.trim());
                  if (amount == null || amount <= 0) {
                    setDialogState(
                      () => amountError = 'Enter an amount greater than zero.',
                    );
                    return;
                  }
                  if (amount > FeeService.balanceOf(feeRow) + 0.005) {
                    setDialogState(
                      () => amountError =
                          'Amount is more than the balance '
                          '(${_money(FeeService.balanceOf(feeRow))}).',
                    );
                    return;
                  }
                  Navigator.of(context).pop((
                    amount,
                    mode,
                    refController.text.isEmpty ? null : refController.text,
                  ));
                },
                child: const Text('Record'),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    try {
      final payment = await FeeService.instance.recordPayment(
        actor: _user,
        feeRow: feeRow,
        amount: picked.$1,
        paymentMode: picked.$2,
        transactionRef: picked.$3,
      );
      _snack('Payment recorded — receipt ${payment['receipt_number']}.');
      await _load();
      _showReceipt(payment);
    } on Exception catch (e) {
      _snack('Could not record payment: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _showReceipt(Map<String, dynamic> payment) async {
    final student = _studentFor(payment['student_id'] as String);
    final feeRows = _feeRows
        .where((r) => r['student_id'] == payment['student_id'])
        .toList();
    final totalDue = feeRows.fold<double>(
      0,
      (sum, r) => sum + FeeService.balanceOf(r) + _num(r['amount_paid']),
    );
    final totalPaid = feeRows.fold<double>(
      0,
      (sum, r) => sum + _num(r['amount_paid']),
    );
    final amount = _num(payment['amount']);
    final paidAt =
        DateTime.tryParse(payment['paid_at'] as String? ?? '') ??
        DateTime.now();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Receipt ${payment['receipt_number']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Student: ${student?['full_name'] ?? '—'}'),
            Text('Roll No.: ${student?['roll_number'] ?? '—'}'),
            Text('Amount: ${_money(amount)}'),
            Text(
              'Mode: ${FeeService.paymentModeLabels[payment['payment_mode'] as String? ?? ''] ?? payment['payment_mode']}',
            ),
            if (payment['transaction_ref'] != null)
              Text('Reference: ${payment['transaction_ref']}'),
            Text('Paid: ${DateFormat('d MMM yyyy, h:mm a').format(paidAt)}'),
            Text('Total due: ${_money(totalDue)}'),
            Text('Total paid: ${_money(totalPaid)}'),
            Text('Balance: ${_money(totalDue - totalPaid)}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Close'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Download PDF'),
          ),
        ],
      ),
    );
    if (result != true) return;
    try {
      final bytes = await ReportService.buildReceiptPdf(
        receiptNumber: payment['receipt_number'] as String,
        studentName: student?['full_name'] as String? ?? '—',
        rollNumber: student?['roll_number'] as String? ?? '—',
        amount: amount,
        paymentMode:
            FeeService.paymentModeLabels[payment['payment_mode'] as String? ??
                ''] ??
            (payment['payment_mode'] as String? ?? ''),
        transactionRef: payment['transaction_ref'] as String?,
        paidAt: paidAt,
        recordedBy: _user.fullName,
        totalDue: totalDue,
        totalPaid: totalPaid,
      );
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save fee receipt',
        fileName: ReportService.fileNameFor(
          'receipt-${payment['receipt_number']}',
          'pdf',
        ),
        bytes: bytes,
      );
      if (path != null) _snack('Receipt saved.');
    } on Exception catch (e) {
      _snack(
        'Could not create the receipt: ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  double _num(dynamic value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  Future<void> _sendReminder(Map<String, dynamic> feeRow) async {
    if (!_guardWrite()) return;
    final student = _studentFor(feeRow['student_id'] as String);
    if (student == null) {
      _snack('Student record not found for this fee account.', isError: true);
      return;
    }
    try {
      final ok = await FeeService.instance.sendFeeReminder(
        studentRow: student,
        outstanding: FeeService.balanceOf(feeRow),
      );
      _snack(
        ok
            ? 'Reminder sent to ${student['full_name']}.'
            : 'Could not send the reminder.',
        isError: !ok,
      );
    } on Exception catch (e) {
      _snack('Could not send the reminder: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _archiveStructure(Map<String, dynamic> structure) async {
    if (!_guardWrite()) return;
    final ok = await _confirm(
      'Archive fee structure',
      'Archive the fee structure for '
          '${_courseName(structure['course_id'] as String)}? '
          'Existing student fee accounts are not affected.',
    );
    if (!ok) return;
    try {
      await FeeService.instance.archiveFeeStructure(
        actor: _user,
        feeStructureId: structure['id'] as String,
      );
      _snack('Fee structure archived.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not archive: ${friendlyError(e)}', isError: true);
    }
  }

  Map<String, Map<String, double>> get _collectionByDepartment {
    final result = <String, Map<String, double>>{};
    for (final row in _feeRows) {
      final student = _studentFor(row['student_id'] as String);
      if (student == null) continue;
      final course = _courses
          .where((c) => c['id'] == student['course_id'])
          .toList();
      final deptId = course.isEmpty
          ? 'unknown'
          : course.first['department_id'] as String;
      final entry = result.putIfAbsent(deptId, () => {'due': 0, 'paid': 0});
      entry['due'] = entry['due']! + _num(row['amount_due']);
      entry['paid'] = entry['paid']! + _num(row['amount_paid']);
    }
    return result;
  }

  String _departmentName(String id) {
    final row = _departments.where((d) => d['id'] == id).toList();
    return row.isEmpty ? 'Unknown department' : row.first['name'] as String;
  }

  @override
  Widget build(BuildContext context) {
    if (lacksDepartment(_user)) {
      return const AppShell(title: 'Fees & Payments', body: NoDepartmentView());
    }
    final summary = FeeService.collectionSummary(_feeRows);
    final sections = _isStudentOrParent
        ? ['My fees', 'Payment history']
        : ['Fee structures', 'Student accounts', 'Payments'];
    if (!_canAccess) {
      return const AppShell(
        title: 'Fees & Payments',
        body: Center(
          child: Padding(
            padding: AppTheme.pagePadding,
            child: Text(
              'You do not have access to fee records.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        ),
      );
    }
    return AppShell(
      title: 'Fees & Payments',
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: AppTheme.pagePadding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.error),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: AppTheme.pagePadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppTheme.card(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Collection summary',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          _summaryRow(
                            'Total due',
                            _money(summary['total_due'] ?? 0),
                          ),
                          _summaryRow(
                            'Collected',
                            _money(summary['total_paid'] ?? 0),
                          ),
                          _summaryRow(
                            'Outstanding',
                            _money(summary['outstanding'] ?? 0),
                            isWarning: (summary['outstanding'] ?? 0) > 0,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Payments are recorded manually — no '
                            'payment gateway is connected. Card '
                            'details are never collected or stored.',
                            style: TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < sections.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(sections[i]),
                                selected: _section == i,
                                onSelected: (_) => setState(() => _section = i),
                                selectedColor: AppTheme.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_isStudentOrParent && _section == 0)
                      _accountsSection()
                    else if (_isStudentOrParent && _section == 1)
                      _paymentsSection()
                    else if (_section == 0)
                      _structuresSection()
                    else if (_section == 1)
                      _accountsSection()
                    else
                      _paymentsSection(),
                    if (!_isStudentOrParent) ...[
                      const SizedBox(height: 16),
                      Text(
                        'Collection by department',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      if (_collectionByDepartment.isEmpty)
                        const Text(
                          'No fee accounts yet.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        )
                      else
                        for (final entry in _collectionByDepartment.entries)
                          AppTheme.card(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _departmentName(entry.key),
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text(
                                  'Due ${_money(entry.value['due'] ?? 0)} • '
                                  'Collected ${_money(entry.value['paid'] ?? 0)} • '
                                  'Outstanding ${_money((entry.value['due'] ?? 0) - (entry.value['paid'] ?? 0))}',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  Widget _summaryRow(String label, String value, {bool isWarning = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: isWarning ? AppTheme.warning : AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _structuresSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '${_structures.length} fee structure(s)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            if (_canManage)
              ElevatedButton.icon(
                onPressed: () => _openStructureForm(),
                icon: const Icon(Icons.add),
                label: const Text('New structure'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_structures.isEmpty)
          AppTheme.card(
            child: const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No fee structures yet. Create one per course and academic year.',
                  style: TextStyle(color: AppTheme.textSecondary),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          )
        else
          for (final s in _structures)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppTheme.card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_courseName(s['course_id'] as String)} • ${_yearLabel(s['academic_year_id'] as String)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      'Tuition ${_money(_num(s['tuition_fee']))} • '
                      'Exam ${_money(_num(s['exam_fee']))} • '
                      'Other ${_money(_num(s['other_fee']))}',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                    Text(
                      'Total: ${_money(_num(s['total_fee']))}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (_canManage)
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => _openStructureForm(existing: s),
                            child: const Text('Edit'),
                          ),
                          TextButton(
                            onPressed: () => _generateAccounts(s),
                            child: const Text('Generate accounts'),
                          ),
                          TextButton(
                            onPressed: () => _archiveStructure(s),
                            child: const Text(
                              'Archive',
                              style: TextStyle(color: AppTheme.error),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  Widget _accountsSection() {
    final rows = _filteredFeeRows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!_isStudentOrParent) ...[
          TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              hintText: 'Search student name or roll number',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: safeDropdownValue(_courseFilter, [
              null,
              ...(_user.role == AppRole.hod
                      ? _courses.where(
                          (c) => c['department_id'] == _user.departmentId,
                        )
                      : _courses)
                  .map((c) => c['id'] as String?),
            ]),
            decoration: const InputDecoration(
              labelText: 'Course',
              hintText: 'Select a course',
            ),
            items: [
              const DropdownMenuItem<String>(child: Text('All courses')),
              ...(_user.role == AppRole.hod
                      ? _courses.where(
                          (c) => c['department_id'] == _user.departmentId,
                        )
                      : _courses)
                  .map(
                    (c) => DropdownMenuItem<String>(
                      value: c['id'] as String,
                      child: Text(c['name'] as String),
                    ),
                  ),
            ],
            onChanged: (v) => setState(() => _courseFilter = v),
          ),
          const SizedBox(height: 12),
        ],
        Text(
          '${rows.length} fee account row(s)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          AppTheme.card(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _isStudentOrParent
                      ? 'No fee records found for you yet. '
                            'Please contact the college office.'
                      : 'No fee accounts yet. Generate them from a fee structure.',
                  style: const TextStyle(color: AppTheme.textSecondary),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          )
        else
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _FeeAccountTile(
                row: row,
                student: _studentFor(row['student_id'] as String),
                canManage: _canManage,
                money: _money,
                onRecordPayment: () => _recordPayment(row),
                onRemind: () => _sendReminder(row),
              ),
            ),
      ],
    );
  }

  Widget _paymentsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_payments.length} payment(s)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (_payments.isEmpty)
          AppTheme.card(
            child: const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No payments recorded yet.',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              ),
            ),
          )
        else
          for (final p in _payments)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppTheme.card(
                child: InkWell(
                  onTap: () => _showReceipt(p),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              p['receipt_number'] as String? ?? '—',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          Text(
                            _money(_num(p['amount'])),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      Text(
                        '${_studentFor(p['student_id'] as String)?['full_name'] ?? '—'} • '
                        '${FeeService.paymentModeLabels[p['payment_mode'] as String? ?? ''] ?? p['payment_mode']}',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                      if (p['transaction_ref'] != null)
                        Text(
                          'Ref: ${p['transaction_ref']}',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                      Text(
                        DateFormat('d MMM yyyy, h:mm a').format(
                          DateTime.tryParse(p['paid_at'] as String? ?? '') ??
                              DateTime.now(),
                        ),
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                      const Text(
                        'Tap for receipt.',
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

class _FeeAccountTile extends StatelessWidget {
  final Map<String, dynamic> row;
  final Map<String, dynamic>? student;
  final bool canManage;
  final String Function(double) money;
  final VoidCallback onRecordPayment;
  final VoidCallback onRemind;

  const _FeeAccountTile({
    required this.row,
    required this.student,
    required this.canManage,
    required this.money,
    required this.onRecordPayment,
    required this.onRemind,
  });

  @override
  Widget build(BuildContext context) {
    final balance = FeeService.balanceOf(row);
    final status = FeeService.statusOf(row);
    final statusColor = switch (status) {
      'paid' => AppTheme.success,
      'overdue' => AppTheme.error,
      'partial' => AppTheme.warning,
      _ => AppTheme.warning,
    };
    return AppTheme.card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  student == null
                      ? 'Unknown student'
                      : '${student!['full_name']} (${student!['roll_number']})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              AppTheme.statusChip(status, statusColor),
            ],
          ),
          Text(
            '${row['installment_label'] ?? 'Instalment ${row['installment_number'] ?? 1}'}'
            '${row['due_date'] != null ? ' • Due ${row['due_date']}' : ''}',
            style: const TextStyle(color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            'Due ${money(_num(row['amount_due']))} • '
            'Paid ${money(_num(row['amount_paid']))} • '
            'Balance ${money(balance)}',
          ),
          if (canManage && balance > 0)
            Row(
              children: [
                TextButton(
                  onPressed: onRecordPayment,
                  child: const Text('Record payment'),
                ),
                TextButton(onPressed: onRemind, child: const Text('Remind')),
              ],
            ),
        ],
      ),
    );
  }

  double _num(dynamic value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
}

/// Create / edit fee structure form with validation.
class _FeeStructureDialog extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> courses;
  final List<Map<String, dynamic>> academicYears;

  const _FeeStructureDialog({
    required this.existing,
    required this.courses,
    required this.academicYears,
  });

  @override
  State<_FeeStructureDialog> createState() => _FeeStructureDialogState();
}

class _FeeStructureDialogState extends State<_FeeStructureDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _tuition;
  late final TextEditingController _exam;
  late final TextEditingController _other;
  String? _courseId;
  String? _yearId;
  bool _saving = false;
  String? _saveError;

  User get _user => AuthService.instance.currentUser!;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _tuition = TextEditingController(text: e?['tuition_fee']?.toString() ?? '');
    _exam = TextEditingController(text: e?['exam_fee']?.toString() ?? '');
    _other = TextEditingController(text: e?['other_fee']?.toString() ?? '');
    // Only keep ids that exist in the option lists, otherwise the
    // dropdowns throw on an initial value with no matching item.
    final courseId = e?['course_id'] as String?;
    _courseId = widget.courses.any((c) => c['id'] == courseId)
        ? courseId
        : null;
    final yearId = e?['academic_year_id'] as String?;
    _yearId = widget.academicYears.any((y) => y['id'] == yearId)
        ? yearId
        : null;
  }

  @override
  void dispose() {
    _tuition.dispose();
    _exam.dispose();
    _other.dispose();
    super.dispose();
  }

  double? _parseAmount(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    final parsed = double.tryParse(v.trim());
    if (parsed == null || parsed < 0) return null;
    return parsed;
  }

  Future<void> _save() async {
    if (!AuthService.canWrite(_user.role, AppModule.fees)) {
      setState(
        () => _saveError = 'You do not have permission to change fee records.',
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_courseId == null || _yearId == null) {
      setState(() => _saveError = 'Select a course and academic year.');
      return;
    }
    final tuition = _parseAmount(_tuition.text);
    final exam = _parseAmount(_exam.text);
    final other = _parseAmount(_other.text);
    if (tuition == null || exam == null || other == null) {
      setState(() => _saveError = 'Enter valid non-negative amounts.');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await FeeService.instance.saveFeeStructure(
        actor: _user,
        courseId: _courseId!,
        academicYearId: _yearId!,
        tuitionFee: tuition,
        examFee: exam,
        otherFee: other,
        existingId: widget.existing?['id'] as String?,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = 'Could not save: ${friendlyError(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.existing == null;
    return AlertDialog(
      title: Text(isNew ? 'New fee structure' : 'Edit fee structure'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.courses.isEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'No courses available — add courses first.',
                    style: TextStyle(color: AppTheme.error),
                  ),
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: _courseId,
                  decoration: const InputDecoration(labelText: 'Course *'),
                  items: widget.courses
                      .map(
                        (c) => DropdownMenuItem<String>(
                          value: c['id'] as String,
                          child: Text(c['name'] as String),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _courseId = v),
                  validator: (v) => v == null ? 'Required' : null,
                ),
              const SizedBox(height: 12),
              if (widget.academicYears.isEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'No academic years available — add an academic year first.',
                    style: TextStyle(color: AppTheme.error),
                  ),
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: _yearId,
                  decoration: const InputDecoration(
                    labelText: 'Academic year *',
                  ),
                  items: widget.academicYears
                      .map(
                        (y) => DropdownMenuItem<String>(
                          value: y['id'] as String,
                          child: Text(y['label'] as String),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _yearId = v),
                  validator: (v) => v == null ? 'Required' : null,
                ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _tuition,
                decoration: const InputDecoration(
                  labelText: 'Tuition fee (Rs) *',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) =>
                    _parseAmount(v) == null ? 'Enter a valid amount' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _exam,
                decoration: const InputDecoration(labelText: 'Exam fee (Rs) *'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) =>
                    _parseAmount(v) == null ? 'Enter a valid amount' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _other,
                decoration: const InputDecoration(
                  labelText: 'Other fee (Rs) *',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) =>
                    _parseAmount(v) == null ? 'Enter a valid amount' : null,
              ),
              if (_saveError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _saveError!,
                  style: const TextStyle(color: AppTheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed:
              _saving ||
                  widget.courses.isEmpty ||
                  widget.academicYears.isEmpty ||
                  !AuthService.canWrite(_user.role, AppModule.fees)
              ? null
              : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}
