import '../models/models.dart';
import '../services/audit_service.dart';
import '../services/database_service.dart';
import '../services/notification_service.dart';

/// Fees & payments for SIES CampusConnect.
///
/// Fee structures live in `fee_structures` (one per course + academic
/// year). A student fee account is one `student_fees` row per
/// instalment. Payments are recorded manually in `payment_records`
/// (cash / cheque / DD / UPI reference / online reference) — there is
/// NO payment gateway wired in, and card details are never collected
/// or stored. Receipt numbers are generated as `RCPT-YYYY-NNNN`.
class FeeService {
  FeeService._();
  static final FeeService instance = FeeService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  /// Payment modes accepted for manual recording. No card fields exist.
  static const List<String> paymentModes = [
    'cash',
    'cheque',
    'dd',
    'upi',
    'online',
  ];

  static const Map<String, String> paymentModeLabels = {
    'cash': 'Cash',
    'cheque': 'Cheque',
    'dd': 'Demand Draft',
    'upi': 'UPI (reference no.)',
    'online': 'Online transfer (reference no.)',
  };

  // ------------------------------------------------------------------
  // Pure fee maths (unit-tested)
  // ------------------------------------------------------------------

  /// Outstanding balance for a fee row.
  static double balanceOf(Map<String, dynamic> feeRow) {
    return _num(feeRow['amount_due']) - _num(feeRow['amount_paid']);
  }

  /// Status derived from amounts: paid / partial / pending / overdue.
  /// A row is overdue when it is not fully paid and its due date passed.
  static String statusOf(Map<String, dynamic> feeRow, {DateTime? now}) {
    final due = _num(feeRow['amount_due']);
    final paid = _num(feeRow['amount_paid']);
    if (paid >= due && due > 0) return 'paid';
    final dueDateRaw = feeRow['due_date'] as String?;
    if (dueDateRaw != null && paid < due) {
      final dueDate = DateTime.tryParse(dueDateRaw);
      if (dueDate != null &&
          (now ?? DateTime.now()).isAfter(dueDate)) {
        return 'overdue';
      }
    }
    return paid > 0 ? 'partial' : 'pending';
  }

  static double _num(dynamic value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  /// Splits [total] into [count] instalments; the last one takes the
  /// rounding remainder so the parts always sum to the total. Pure.
  static List<double> splitInstallments(double total, int count) {
    if (count <= 1) return [total];
    final base = (total / count * 100).floor() / 100;
    final parts = List<double>.filled(count, base);
    final remainder =
        double.parse((total - base * count).toStringAsFixed(2));
    parts[count - 1] = double.parse(
      (parts[count - 1] + remainder).toStringAsFixed(2),
    );
    return parts;
  }

  /// Next receipt number, e.g. RCPT-2026-0001. Pure over existing numbers.
  static String nextReceiptNumber(int year, List<String> existing) {
    var maxSeq = 0;
    final prefix = 'RCPT-$year-';
    for (final n in existing) {
      if (!n.startsWith(prefix)) continue;
      final seq = int.tryParse(n.substring(prefix.length)) ?? 0;
      if (seq > maxSeq) maxSeq = seq;
    }
    return '$prefix${(maxSeq + 1).toString().padLeft(4, '0')}';
  }

  /// Collection summary from fee rows + payments. Pure.
  static Map<String, double> collectionSummary(
    List<Map<String, dynamic>> feeRows,
  ) {
    var due = 0.0;
    var paid = 0.0;
    for (final row in feeRows) {
      due += _num(row['amount_due']);
      paid += _num(row['amount_paid']);
    }
    return {'total_due': due, 'total_paid': paid, 'outstanding': due - paid};
  }

  // ------------------------------------------------------------------
  // Fee structures
  // ------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> listFeeStructures({
    bool includeArchived = false,
    String? courseId,
    String? academicYearId,
  }) async {
    var rows = await _db.fetchAll('fee_structures');
    if (!includeArchived) {
      rows = rows.where((r) => r['is_deleted'] != true).toList();
    }
    if (courseId != null) {
      rows = rows.where((r) => r['course_id'] == courseId).toList();
    }
    if (academicYearId != null) {
      rows = rows.where((r) => r['academic_year_id'] == academicYearId).toList();
    }
    return rows;
  }

  /// Creates or updates a fee structure for a course + academic year.
  Future<Map<String, dynamic>> saveFeeStructure({
    required User actor,
    required String courseId,
    required String academicYearId,
    required double tuitionFee,
    required double examFee,
    required double otherFee,
    String? existingId,
  }) async {
    final total = tuitionFee + examFee + otherFee;
    final row = {
      'course_id': courseId,
      'academic_year_id': academicYearId,
      'tuition_fee': tuitionFee,
      'exam_fee': examFee,
      'other_fee': otherFee,
      'total_fee': total,
    };
    final saved = existingId == null
        ? await _db.insert('fee_structures', row)
        : await _db.update('fee_structures', existingId, row);
    await _audit.logChange(
      user: actor,
      recordType: 'fee_structures',
      recordId: saved['id'] as String,
      action: existingId == null ? 'create' : 'update',
      newValue: row,
    );
    return saved;
  }

  // ------------------------------------------------------------------
  // Student fee accounts + instalments
  // ------------------------------------------------------------------

  /// Fee rows for one student (all instalments), oldest first.
  Future<List<Map<String, dynamic>>> feesForStudent(String studentId) async {
    final rows = await _db.fetchAll(
      'student_fees',
      equals: {'student_id': studentId},
      orderBy: 'installment_number',
    );
    return rows.where((r) => r['is_deleted'] != true).toList();
  }

  /// All fee rows (optionally scoped to a course's students).
  Future<List<Map<String, dynamic>>> listStudentFees({
    String? courseId,
  }) async {
    var rows = await _db.fetchAll('student_fees');
    rows = rows.where((r) => r['is_deleted'] != true).toList();
    if (courseId == null) return rows;
    final students = await _db.fetchAll(
      'students',
      equals: {'course_id': courseId},
    );
    final ids = students.map((s) => s['id'] as String).toSet();
    return rows.where((r) => ids.contains(r['student_id'])).toList();
  }

  /// Generates fee accounts for every enrolled student of a course for
  /// the given fee structure, split into [installments] instalments.
  /// Existing accounts are left untouched. Returns accounts created.
  Future<int> generateFeeAccounts({
    required User actor,
    required String feeStructureId,
    required String courseId,
    required double totalFee,
    required int installments,
    required DateTime firstDueDate,
  }) async {
    final students = await _db.fetchAll(
      'students',
      equals: {'course_id': courseId},
    );
    final existing = await _db.fetchAll(
      'student_fees',
      equals: {'fee_structure_id': feeStructureId},
    );
    final hasAccount = existing.map((r) => r['student_id'] as String).toSet();
    final parts = splitInstallments(totalFee, installments);
    var created = 0;
    for (final student in students) {
      final studentId = student['id'] as String;
      if (student['admission_status'] != 'enrolled') continue;
      if (hasAccount.contains(studentId)) continue;
      for (var i = 0; i < parts.length; i++) {
        final dueDate = DateTime(
          firstDueDate.year,
          firstDueDate.month + i,
          firstDueDate.day,
        );
        final row = await _db.insert('student_fees', {
          'student_id': studentId,
          'fee_structure_id': feeStructureId,
          'amount_due': parts[i],
          'amount_paid': 0,
          'due_date': dueDate.toIso8601String().split('T').first,
          'status': 'pending',
          'installment_number': i + 1,
          'installment_label':
              'Instalment ${i + 1} of ${parts.length}',
        });
        created++;
        await _audit.logChange(
          user: actor,
          recordType: 'student_fees',
          recordId: row['id'] as String,
          action: 'create',
          newValue: {'student_id': studentId, 'amount_due': parts[i]},
        );
      }
    }
    return created;
  }

  // ------------------------------------------------------------------
  // Payments (manual recording only — no gateway, no card details)
  // ------------------------------------------------------------------

  /// Records a manual payment against a fee row and updates the fee
  /// row's paid amount + derived status. Returns the payment record.
  Future<Map<String, dynamic>> recordPayment({
    required User actor,
    required Map<String, dynamic> feeRow,
    required double amount,
    required String paymentMode,
    String? transactionRef,
  }) async {
    if (amount <= 0) throw StateError('Amount must be greater than zero.');
    if (!paymentModes.contains(paymentMode)) {
      throw StateError('Unknown payment mode: $paymentMode.');
    }
    final payments = await _db.fetchAll('payment_records');
    final receipts = payments
        .map((p) => p['receipt_number'] as String?)
        .whereType<String>()
        .toList();
    final receiptNumber = nextReceiptNumber(DateTime.now().year, receipts);
    final payment = await _db.insert('payment_records', {
      'student_fee_id': feeRow['id'],
      'student_id': feeRow['student_id'],
      'amount': amount,
      'payment_mode': paymentMode,
      'transaction_ref': transactionRef?.trim(),
      'receipt_number': receiptNumber,
      'paid_at': DateTime.now().toIso8601String(),
      'recorded_by': actor.id,
    });
    final newPaid = _num(feeRow['amount_paid']) + amount;
    final updated = {...feeRow, 'amount_paid': newPaid};
    await _db.update('student_fees', feeRow['id'] as String, {
      'amount_paid': newPaid,
      'status': statusOf(updated),
    });
    await _audit.logChange(
      user: actor,
      recordType: 'payment_records',
      recordId: payment['id'] as String,
      action: 'create',
      newValue: {
        'receipt_number': receiptNumber,
        'amount': amount,
        'payment_mode': paymentMode,
        'student_id': feeRow['student_id'],
      },
    );
    return payment;
  }

  /// Payment history for one student, newest first.
  Future<List<Map<String, dynamic>>> paymentsForStudent(
    String studentId,
  ) async {
    return _db.fetchAll(
      'payment_records',
      equals: {'student_id': studentId},
      orderBy: 'paid_at',
      ascending: false,
    );
  }

  /// Sends a fee reminder notification to a student's user account.
  /// Returns false when the notification could not be saved.
  Future<bool> sendFeeReminder({
    required Map<String, dynamic> studentRow,
    required double outstanding,
  }) async {
    final result = await NotificationService.instance.send(
      userId: studentRow['user_id'] as String,
      title: 'Fee payment reminder',
      body:
          'Your outstanding fee balance is Rs ${outstanding.toStringAsFixed(2)}. '
          'Please pay at the accounts office or via UPI.',
      module: 'fees',
      recordId: studentRow['id'] as String,
    );
    return result != null;
  }

  /// Archives a fee structure (soft delete). Audited.
  Future<void> archiveFeeStructure({
    required User actor,
    required String feeStructureId,
  }) async {
    await _db.update('fee_structures', feeStructureId, {
      'is_deleted': true,
      'deleted_at': DateTime.now().toIso8601String(),
    });
    await _audit.logChange(
      user: actor,
      recordType: 'fee_structures',
      recordId: feeStructureId,
      action: 'archive',
      oldValue: {'is_deleted': false},
      newValue: {'is_deleted': true},
    );
  }
}
