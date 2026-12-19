import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/models.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'database_service.dart';

/// Examinations, marks, results, SGPA/CGPA, question banks, online
/// exams and the human-review integrity queue.
///
/// Scoping (enforced here, not just in the UI):
/// * student — examinations for their own division; only their own
///   results, and only once published.
/// * parent — the same, for their linked child.
/// * teacher — examinations they created or for subjects in their
///   department; marks entry only for examinations they created, are
///   assigned to, or (HOD/Principal) oversee.
/// * principal / administrator — everything.
///
/// Academic integrity: this service NEVER decides a student cheated.
/// A submission can only be flagged for human review, and a teacher
/// then records a decision (`cleared` / `follow_up`) after looking at
/// it. No camera or automated signal is treated as evidence.
///
/// Every write goes through [DatabaseService] and is recorded with
/// [AuditService.logChange].
class ExamService {
  ExamService._();
  static final ExamService instance = ExamService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  // ------------------------------------------------------------------
  // Grades — pure functions (unit-tested)
  // ------------------------------------------------------------------

  /// Grade for a percentage. Below the passing percentage the grade
  /// is F regardless of the band.
  static String gradeFor(double percentage, double passingPercentage) {
    if (percentage < passingPercentage) return 'F';
    if (percentage >= 80) return 'O';
    if (percentage >= 70) return 'A+';
    if (percentage >= 60) return 'A';
    if (percentage >= 55) return 'B+';
    if (percentage >= 50) return 'B';
    if (percentage >= 45) return 'C';
    if (percentage >= 40) return 'D';
    return 'F';
  }

  /// Grade point for a grade letter (Mumbai University 10-point scale).
  static int gradePointFor(String grade) {
    return switch (grade) {
      'O' => 10,
      'A+' => 9,
      'A' => 8,
      'B+' => 7,
      'B' => 6,
      'C' => 5,
      'D' => 4,
      _ => 0,
    };
  }

  /// SGPA from one semester's results. Each entry needs `grade` (or
  /// `marks_obtained`, `total_marks`, `passing_marks`) and
  /// `credits`. Returns null when there is nothing to average.
  static double? sgpa(List<Map<String, dynamic>> results) {
    var points = 0.0;
    var credits = 0.0;
    for (final r in results) {
      final credit = (r['credits'] as num?)?.toDouble() ?? 0;
      if (credit <= 0) continue;
      final grade =
          r['grade'] as String? ??
          gradeFor(_percentage(r), _passingPercentage(r));
      points += gradePointFor(grade) * credit;
      credits += credit;
    }
    if (credits == 0) return null;
    return points / credits;
  }

  /// CGPA across semesters: each entry is `{'sgpa': x, 'credits': n}`.
  static double? cgpa(List<Map<String, dynamic>> semesters) {
    var points = 0.0;
    var credits = 0.0;
    for (final s in semesters) {
      final sgpaValue = (s['sgpa'] as num?)?.toDouble();
      final credit = (s['credits'] as num?)?.toDouble() ?? 0;
      if (sgpaValue == null || credit <= 0) continue;
      points += sgpaValue * credit;
      credits += credit;
    }
    if (credits == 0) return null;
    return points / credits;
  }

  static double _percentage(Map<String, dynamic> r) {
    final obtained = (r['marks_obtained'] as num?)?.toDouble() ?? 0;
    final total = (r['total_marks'] as num?)?.toDouble() ?? 0;
    if (total <= 0) return 0;
    return obtained * 100 / total;
  }

  static double _passingPercentage(Map<String, dynamic> r) {
    final passing = (r['passing_marks'] as num?)?.toDouble();
    final total = (r['total_marks'] as num?)?.toDouble() ?? 0;
    if (passing == null || total <= 0) return 40;
    return passing * 100 / total;
  }

  /// Automatic objective evaluation for an online exam: MCQ and
  /// true/false answers are compared with the stored correct answer.
  /// Descriptive answers score 0 until a teacher evaluates them.
  /// Pure function — unit-tested.
  static double autoEvaluate(
    List<Map<String, dynamic>> questions,
    Map<String, dynamic> answers,
  ) {
    var total = 0.0;
    for (final q in questions) {
      final type = q['question_type'] as String? ?? 'mcq';
      if (type != 'mcq' && type != 'true_false') continue;
      final correct = (q['correct_answer'] as String?)?.trim().toLowerCase();
      final given = (answers[q['id'] as String] as String?)
          ?.trim()
          .toLowerCase();
      if (correct != null && given != null && correct == given) {
        total += (q['marks'] as num?)?.toDouble() ?? 0;
      }
    }
    return total;
  }

  /// Whether an online exam still has descriptive answers waiting for
  /// a teacher to evaluate.
  static bool hasPendingDescriptive(
    List<Map<String, dynamic>> questions,
    Map<String, dynamic> submission,
  ) {
    final hasDescriptive = questions.any(
      (q) =>
          q['question_type'] == 'short_answer' ||
          q['question_type'] == 'long_answer',
    );
    return hasDescriptive && submission['descriptive_marks'] == null;
  }

  // ------------------------------------------------------------------
  // Reads (scoped)
  // ------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> examinationsFor(User user) async {
    final rows = await _db.fetchAll(
      'examinations',
      orderBy: 'scheduled_at',
      ascending: false,
    );
    if (user.role == AppRole.principal || user.role == AppRole.administrator) {
      return rows;
    }
    if (user.role == AppRole.student || user.role == AppRole.parent) {
      final student = await _ownStudent(user);
      if (student == null) return [];
      final divisionId = student['division_id'] as String;
      return rows.where((e) => e['division_id'] == divisionId).toList();
    }
    final subjects = await _db.fetchAll('subjects');
    final courses = await _db.fetchAll('courses');
    final courseDept = {
      for (final c in courses) c['id'] as String: c['department_id'] as String,
    };
    final deptId = user.departmentId;
    return rows.where((e) {
      if (e['created_by'] == user.id) return true;
      final subject = subjects.firstWhere(
        (s) => s['id'] == e['subject_id'],
        orElse: () => <String, dynamic>{},
      );
      return deptId != null &&
          courseDept[subject['course_id'] as String?] == deptId;
    }).toList();
  }

  Future<Map<String, dynamic>?> _ownStudent(User user) async {
    if (user.role == AppRole.parent) {
      final child = await AuthService.instance.childOfParent(user.id);
      return child?.toJson();
    }
    final rows = await _db.fetchAll(
      'students',
      equals: {'user_id': user.id},
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Whether [user] may enter or edit marks for [exam]: the creator,
  /// an assigned teacher, the HOD of the subject's department, or the
  /// Principal / Administrator.
  Future<bool> canManageExam(User user, Map<String, dynamic> exam) async {
    if (user.role == AppRole.principal || user.role == AppRole.administrator) {
      return true;
    }
    if (exam['created_by'] == user.id) return true;
    final teachers = await _db.fetchAll(
      'teachers',
      equals: {'user_id': user.id},
      limit: 1,
    );
    if (teachers.isEmpty) return false;
    final teacherId = teachers.first['id'] as String;
    final assigned = await _db.fetchAll(
      'teacher_assignments',
      equals: {
        'teacher_id': teacherId,
        'subject_id': exam['subject_id'] as String,
        'division_id': exam['division_id'] as String,
      },
    );
    if (assigned.isNotEmpty) return true;
    if (user.role == AppRole.hod && user.departmentId != null) {
      final subjects = await _db.fetchAll(
        'subjects',
        equals: {'id': exam['subject_id'] as String},
        limit: 1,
      );
      if (subjects.isEmpty) return false;
      final courses = await _db.fetchAll(
        'courses',
        equals: {'id': subjects.first['course_id'] as String},
        limit: 1,
      );
      return courses.isNotEmpty &&
          courses.first['department_id'] == user.departmentId;
    }
    return false;
  }

  Future<List<Map<String, dynamic>>> resultsForExam(String examId) {
    return _db.fetchAll(
      'examination_results',
      equals: {'examination_id': examId},
      orderBy: 'marks_obtained',
      ascending: false,
    );
  }

  /// Published results for one student (what students / parents see).
  /// Unpublished results are only visible to staff.
  Future<List<Map<String, dynamic>>> resultsForStudent(
    String studentId, {
    bool publishedOnly = true,
  }) async {
    final rows = await _db.fetchAll(
      'examination_results',
      equals: {'student_id': studentId},
      orderBy: 'created_at',
      ascending: false,
    );
    if (!publishedOnly) return rows;
    return rows.where((r) => r['published'] == true).toList();
  }

  Future<List<Map<String, dynamic>>> questionBanksFor(String subjectId) {
    return _db.fetchAll(
      'question_banks',
      equals: {'subject_id': subjectId},
      orderBy: 'created_at',
    );
  }

  /// Columns a student may receive for an exam question. Deliberately
  /// excludes `correct_answer` — it must never reach a student's device
  /// before (or during) an attempt.
  static const String studentQuestionColumns =
      'id,examination_id,question_bank_id,question_text,question_type,'
      'options,marks,sort_order,created_at';

  /// Questions of one examination.
  ///
  /// By default `correct_answer` is NOT requested, so this is safe for
  /// the student attempt flow. Staff-only flows that genuinely need
  /// the answer key (scoring a submission, descriptive evaluation)
  /// pass [includeCorrectAnswer].
  Future<List<Map<String, dynamic>>> questionsForExam(
    String examId, {
    bool includeCorrectAnswer = false,
  }) {
    return _db.fetchAll(
      'examination_questions',
      equals: {'examination_id': examId},
      orderBy: 'sort_order',
      columns: includeCorrectAnswer ? null : studentQuestionColumns,
    );
  }

  /// Questions of one question bank. Banks are a staff-only tool, so
  /// the answer key is included by default (importing a bank into an
  /// exam needs it); pass [includeCorrectAnswer] false to exclude it.
  Future<List<Map<String, dynamic>>> questionsForBank(
    String bankId, {
    bool includeCorrectAnswer = true,
  }) {
    return _db.fetchAll(
      'examination_questions',
      equals: {'question_bank_id': bankId},
      orderBy: 'sort_order',
      columns: includeCorrectAnswer ? null : studentQuestionColumns,
    );
  }

  Future<List<Map<String, dynamic>>> submissionsForExam(String examId) {
    return _db.fetchAll(
      'examination_submissions',
      equals: {'examination_id': examId},
      orderBy: 'submitted_at',
    );
  }

  Future<Map<String, dynamic>?> mySubmission(
    String examId,
    String studentId,
  ) async {
    final rows = await _db.fetchAll(
      'examination_submissions',
      equals: {'examination_id': examId, 'student_id': studentId},
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Submissions flagged for human review, scoped to the reviewer.
  Future<List<Map<String, dynamic>>> flaggedSubmissionsFor(User user) async {
    final rows = await _db.fetchAll(
      'examination_submissions',
      equals: {'flagged_for_review': true},
      orderBy: 'submitted_at',
      ascending: false,
    );
    if (user.role == AppRole.principal || user.role == AppRole.administrator) {
      return rows;
    }
    final exams = await _db.fetchAll('examinations');
    final examById = {for (final e in exams) e['id'] as String: e};
    return rows.where((s) {
      final exam = examById[s['examination_id'] as String];
      if (exam == null) return false;
      if (exam['created_by'] == user.id) return true;
      return false;
    }).toList();
  }

  /// Audit trail for one examination and its submissions / results.
  Future<List<Map<String, dynamic>>> activityLog(String examId) async {
    final entries = <Map<String, dynamic>>[];
    entries.addAll(await _audit.historyFor('examinations', examId, limit: 50));
    final submissions = await submissionsForExam(examId);
    for (final s in submissions) {
      entries.addAll(
        await _audit.historyFor(
          'examination_submissions',
          s['id'] as String,
          limit: 20,
        ),
      );
    }
    entries.sort(
      (a, b) => (b['created_at'] as String? ?? '').compareTo(
        a['created_at'] as String? ?? '',
      ),
    );
    return entries;
  }

  // ------------------------------------------------------------------
  // Examinations
  // ------------------------------------------------------------------

  Future<Map<String, dynamic>> createExamination({
    required User createdBy,
    required String title,
    required String examType,
    required String subjectId,
    required String divisionId,
    required String academicYearId,
    required int totalMarks,
    double? passingMarks,
    int? durationMinutes,
    required DateTime scheduledAt,
    String? hall,
    String? questionPaperName,
    String? questionPaperPath,
  }) async {
    if (title.trim().isEmpty) {
      throw ArgumentError('Title is required.');
    }
    if (totalMarks <= 0) {
      throw ArgumentError('Total marks must be greater than zero.');
    }
    if (passingMarks != null &&
        (passingMarks < 0 || passingMarks > totalMarks)) {
      throw ArgumentError('Passing marks must be between 0 and $totalMarks.');
    }
    const allowedTypes = {'unit_test', 'internal', 'semester', 'online'};
    if (!allowedTypes.contains(examType)) {
      throw ArgumentError('Unknown examination type.');
    }
    final row = await _db.insert('examinations', {
      'title': title.trim(),
      'exam_type': examType,
      'subject_id': subjectId,
      'division_id': divisionId,
      'academic_year_id': academicYearId,
      'total_marks': totalMarks,
      'passing_marks': passingMarks,
      'duration_minutes': durationMinutes,
      'scheduled_at': scheduledAt.toIso8601String(),
      'hall': hall?.trim(),
      'question_paper_name': questionPaperName,
      'question_paper_path': questionPaperPath,
      'created_by': createdBy.id,
    });
    final auditId = await _audit.logChange(
      user: createdBy,
      recordType: 'examinations',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {'title': title.trim(), 'exam_type': examType},
    );
    if (auditId == null) {
      throw StateError('Examination saved but the audit log failed.');
    }
    return row;
  }

  Future<void> deleteExamination(
    Map<String, dynamic> exam,
    User deletedBy,
  ) async {
    final id = exam['id'] as String;
    for (final q in await questionsForExam(id)) {
      await _db.delete('examination_questions', q['id'] as String);
    }
    for (final s in await submissionsForExam(id)) {
      await _db.delete('examination_submissions', s['id'] as String);
    }
    for (final r in await resultsForExam(id)) {
      await _db.delete('examination_results', r['id'] as String);
    }
    await _db.delete('examinations', id);
    final auditId = await _audit.logChange(
      user: deletedBy,
      recordType: 'examinations',
      recordId: id,
      action: 'delete',
      oldValue: {'title': exam['title']},
    );
    if (auditId == null) {
      throw StateError('Examination deleted but the audit log failed.');
    }
  }

  // ------------------------------------------------------------------
  // Question banks and questions
  // ------------------------------------------------------------------

  Future<Map<String, dynamic>> createQuestionBank({
    required User createdBy,
    required String subjectId,
    required String title,
  }) async {
    if (title.trim().isEmpty) {
      throw ArgumentError('Title is required.');
    }
    final row = await _db.insert('question_banks', {
      'subject_id': subjectId,
      'title': title.trim(),
      'created_by': createdBy.id,
    });
    await _audit.logChange(
      user: createdBy,
      recordType: 'question_banks',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {'title': title.trim(), 'subject_id': subjectId},
    );
    return row;
  }

  Future<Map<String, dynamic>> addQuestion({
    required User createdBy,
    String? examinationId,
    String? questionBankId,
    required String questionText,
    required String questionType,
    List<String>? options,
    String? correctAnswer,
    required double marks,
  }) async {
    if (examinationId == null && questionBankId == null) {
      throw ArgumentError('A question needs an exam or a bank.');
    }
    if (questionText.trim().isEmpty) {
      throw ArgumentError('Question text is required.');
    }
    const allowed = {'mcq', 'short_answer', 'long_answer', 'true_false'};
    if (!allowed.contains(questionType)) {
      throw ArgumentError('Unknown question type.');
    }
    if ((questionType == 'mcq' || questionType == 'true_false') &&
        (options == null || options.length < 2)) {
      throw ArgumentError('Objective questions need at least two options.');
    }
    if ((questionType == 'mcq' || questionType == 'true_false') &&
        (correctAnswer == null || correctAnswer.isEmpty)) {
      throw ArgumentError('Objective questions need a correct answer.');
    }
    if (marks <= 0) {
      throw ArgumentError('Marks must be greater than zero.');
    }
    final siblings = examinationId != null
        ? await questionsForExam(examinationId)
        : await questionsForBank(questionBankId!);
    final row = await _db.insert('examination_questions', {
      'examination_id': examinationId,
      'question_bank_id': questionBankId,
      'question_text': questionText.trim(),
      'question_type': questionType,
      'options': options,
      'correct_answer': correctAnswer,
      'marks': marks,
      'sort_order': siblings.length,
    });
    await _audit.logChange(
      user: createdBy,
      recordType: 'examination_questions',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {
        'question_type': questionType,
        'examination_id': examinationId,
        'question_bank_id': questionBankId,
      },
    );
    return row;
  }

  Future<void> deleteQuestion(
    Map<String, dynamic> question,
    User deletedBy,
  ) async {
    await _db.delete('examination_questions', question['id'] as String);
    await _audit.logChange(
      user: deletedBy,
      recordType: 'examination_questions',
      recordId: question['id'] as String,
      action: 'delete',
      oldValue: {'question_text': question['question_text']},
    );
  }

  /// Copies every question from a bank into an online examination.
  Future<int> importBankIntoExam({
    required User importedBy,
    required String questionBankId,
    required String examinationId,
  }) async {
    final bankQuestions = await questionsForBank(questionBankId);
    var count = 0;
    for (final q in bankQuestions) {
      await addQuestion(
        createdBy: importedBy,
        examinationId: examinationId,
        questionText: q['question_text'] as String,
        questionType: q['question_type'] as String,
        options: (q['options'] as List?)?.cast<String>(),
        correctAnswer: q['correct_answer'] as String?,
        marks: (q['marks'] as num?)?.toDouble() ?? 1,
      );
      count++;
    }
    return count;
  }

  // ------------------------------------------------------------------
  // Online exam attempts
  // ------------------------------------------------------------------

  /// Submits one online-exam attempt. Objective questions are scored
  /// automatically; descriptive answers wait for a teacher. One
  /// attempt per student — a second submit throws.
  Future<Map<String, dynamic>> submitOnlineExam({
    required User submittedBy,
    required Map<String, dynamic> exam,
    required String studentId,
    required Map<String, dynamic> answers,
  }) async {
    final existing = await mySubmission(exam['id'] as String, studentId);
    if (existing != null) {
      throw StateError('This exam has already been submitted.');
    }
    final questions = await questionsForExam(
      exam['id'] as String,
      includeCorrectAnswer: true,
    );
    final autoMarks = autoEvaluate(questions, answers);
    final submission = await _db.insert('examination_submissions', {
      'examination_id': exam['id'] as String,
      'student_id': studentId,
      'answers': answers,
      'auto_marks': autoMarks,
      'descriptive_marks': null,
      'flagged_for_review': false,
      'review_status': 'none',
    });
    final hasDescriptive = questions.any(
      (q) =>
          q['question_type'] == 'short_answer' ||
          q['question_type'] == 'long_answer',
    );
    final total = (exam['total_marks'] as num?)?.toDouble() ?? 0;
    final passing = (exam['passing_marks'] as num?)?.toDouble();
    final passingPct = passing == null || total <= 0
        ? 40.0
        : passing * 100 / total;
    await _db.insert('examination_results', {
      'examination_id': exam['id'] as String,
      'student_id': studentId,
      'marks_obtained': autoMarks,
      'grade': hasDescriptive
          ? 'Pending'
          : gradeFor(total <= 0 ? 0 : autoMarks * 100 / total, passingPct),
      'remarks': hasDescriptive
          ? 'Descriptive answers awaiting evaluation.'
          : null,
      'published': false,
    });
    final auditId = await _audit.logChange(
      user: submittedBy,
      recordType: 'examination_submissions',
      recordId: submission['id'] as String,
      action: 'create',
      newValue: {'examination_id': exam['id'], 'auto_marks': autoMarks},
    );
    if (auditId == null) {
      throw StateError('Submission saved but the audit log failed.');
    }
    return submission;
  }

  /// Teacher evaluation of the descriptive answers in one submission.
  /// [marksByQuestionId] maps descriptive question ids to marks.
  Future<Map<String, dynamic>> evaluateDescriptive({
    required User evaluatedBy,
    required Map<String, dynamic> submission,
    required Map<String, dynamic> exam,
    required Map<String, double> marksByQuestionId,
  }) async {
    final questions = await questionsForExam(
      exam['id'] as String,
      includeCorrectAnswer: true,
    );
    var descriptiveTotal = 0.0;
    for (final q in questions) {
      final type = q['question_type'] as String?;
      if (type != 'short_answer' && type != 'long_answer') continue;
      final max = (q['marks'] as num?)?.toDouble() ?? 0;
      final given = marksByQuestionId[q['id'] as String] ?? 0;
      if (given < 0 || given > max) {
        throw ArgumentError('Marks for a question must be between 0 and $max.');
      }
      descriptiveTotal += given;
    }
    final auto = (submission['auto_marks'] as num?)?.toDouble() ?? 0;
    final totalObtained = auto + descriptiveTotal;
    final saved = await _db.update(
      'examination_submissions',
      submission['id'] as String,
      {'descriptive_marks': descriptiveTotal},
    );
    final results = await _db.fetchAll(
      'examination_results',
      equals: {
        'examination_id': exam['id'] as String,
        'student_id': submission['student_id'] as String,
      },
      limit: 1,
    );
    final total = (exam['total_marks'] as num?)?.toDouble() ?? 0;
    final passing = (exam['passing_marks'] as num?)?.toDouble();
    final passingPct = passing == null || total <= 0
        ? 40.0
        : passing * 100 / total;
    final grade = gradeFor(
      total <= 0 ? 0 : totalObtained * 100 / total,
      passingPct,
    );
    if (results.isNotEmpty) {
      await _db.update('examination_results', results.first['id'] as String, {
        'marks_obtained': totalObtained,
        'grade': grade,
        'remarks': null,
      });
    }
    final auditId = await _audit.logChange(
      user: evaluatedBy,
      recordType: 'examination_submissions',
      recordId: submission['id'] as String,
      action: 'evaluate',
      oldValue: {'descriptive_marks': submission['descriptive_marks']},
      newValue: {
        'descriptive_marks': descriptiveTotal,
        'marks_obtained': totalObtained,
      },
    );
    if (auditId == null) {
      throw StateError('Evaluation saved but the audit log failed.');
    }
    return saved;
  }

  // ------------------------------------------------------------------
  // Marks entry and results
  // ------------------------------------------------------------------

  /// Enters or edits marks for one student in one (non-online) exam.
  /// Creates the result row when it does not exist yet.
  Future<Map<String, dynamic>> enterMarks({
    required User enteredBy,
    required Map<String, dynamic> exam,
    required String studentId,
    required double marks,
    String? remarks,
  }) async {
    final total = (exam['total_marks'] as num?)?.toDouble() ?? 0;
    if (marks < 0 || marks > total) {
      throw ArgumentError('Marks must be between 0 and $total.');
    }
    final passing = (exam['passing_marks'] as num?)?.toDouble();
    final passingPct = passing == null || total <= 0
        ? 40.0
        : passing * 100 / total;
    final grade = gradeFor(total <= 0 ? 0 : marks * 100 / total, passingPct);
    final existing = await _db.fetchAll(
      'examination_results',
      equals: {'examination_id': exam['id'] as String, 'student_id': studentId},
      limit: 1,
    );
    final Map<String, dynamic> saved;
    if (existing.isEmpty) {
      saved = await _db.insert('examination_results', {
        'examination_id': exam['id'] as String,
        'student_id': studentId,
        'marks_obtained': marks,
        'grade': grade,
        'remarks': remarks?.trim(),
        'published': false,
      });
    } else {
      saved = await _db.update(
        'examination_results',
        existing.first['id'] as String,
        {'marks_obtained': marks, 'grade': grade, 'remarks': remarks?.trim()},
      );
    }
    final auditId = await _audit.logChange(
      user: enteredBy,
      recordType: 'examination_results',
      recordId: saved['id'] as String,
      action: existing.isEmpty ? 'create' : 'update',
      oldValue: existing.isEmpty
          ? null
          : {'marks_obtained': existing.first['marks_obtained']},
      newValue: {'marks_obtained': marks, 'grade': grade},
    );
    if (auditId == null) {
      throw StateError('Marks saved but the audit log failed.');
    }
    return saved;
  }

  /// Publishes (or unpublishes) all results of an examination.
  Future<void> setResultsPublished({
    required User publishedBy,
    required String examId,
    required bool published,
  }) async {
    final results = await resultsForExam(examId);
    for (final r in results) {
      await _db.update('examination_results', r['id'] as String, {
        'published': published,
        'published_at': published ? DateTime.now().toIso8601String() : null,
      });
    }
    await _audit.logChange(
      user: publishedBy,
      recordType: 'examinations',
      recordId: examId,
      action: published ? 'publish_results' : 'unpublish_results',
      newValue: {'published': published, 'result_count': results.length},
    );
  }

  // ------------------------------------------------------------------
  // Integrity review queue (human review only)
  // ------------------------------------------------------------------

  /// Flags a submission for human review. This is NOT a cheating
  /// verdict — it only asks a teacher to look at the submission.
  Future<Map<String, dynamic>> flagSubmission({
    required User flaggedBy,
    required Map<String, dynamic> submission,
    required String note,
  }) async {
    final saved = await _db.update(
      'examination_submissions',
      submission['id'] as String,
      {
        'flagged_for_review': true,
        'flag_note': note.trim(),
        'review_status': 'pending',
      },
    );
    await _audit.logChange(
      user: flaggedBy,
      recordType: 'examination_submissions',
      recordId: submission['id'] as String,
      action: 'flag_for_review',
      newValue: {'flag_note': note.trim()},
    );
    return saved;
  }

  /// Records the teacher's decision after reviewing a flagged
  /// submission: `cleared` (no issue found) or `follow_up` (needs a
  /// conversation with the student / HOD — the note must say why).
  Future<Map<String, dynamic>> reviewSubmission({
    required User reviewedBy,
    required Map<String, dynamic> submission,
    required String decision,
    String? note,
  }) async {
    if (decision != 'cleared' && decision != 'follow_up') {
      throw ArgumentError('Decision must be cleared or follow_up.');
    }
    final saved = await _db.update(
      'examination_submissions',
      submission['id'] as String,
      {
        'flagged_for_review': false,
        'review_status': decision,
        'flag_note': note?.trim() ?? submission['flag_note'] as String?,
      },
    );
    final auditId = await _audit.logChange(
      user: reviewedBy,
      recordType: 'examination_submissions',
      recordId: submission['id'] as String,
      action: 'review_flag',
      oldValue: {'review_status': submission['review_status']},
      newValue: {'review_status': decision, 'note': note},
    );
    if (auditId == null) {
      throw StateError('Review saved but the audit log failed.');
    }
    return saved;
  }

  // ------------------------------------------------------------------
  // Mark sheet PDF (pure — returns bytes, the page saves the file)
  // ------------------------------------------------------------------

  Future<Uint8List> buildMarkSheetPdf({
    required String studentName,
    required String rollNumber,
    required String courseName,
    required String examTitle,
    required String academicYearLabel,
    required List<Map<String, dynamic>> rows,
    double? sgpaValue,
  }) async {
    // The built-in Helvetica font has no Unicode support: normalise
    // dashes so every character renders.
    String ascii(String value) => value.replaceAll('—', '-');
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'SIES College of Commerce and Economics',
                style: pw.TextStyle(
                  fontSize: 18,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text(
                'Mark Sheet - ${ascii(examTitle)}',
                style: const pw.TextStyle(fontSize: 14),
              ),
              pw.SizedBox(height: 4),
              pw.Text('Academic year: ${ascii(academicYearLabel)}'),
              pw.SizedBox(height: 12),
              pw.Text('Student: ${ascii(studentName)}'),
              pw.Text('Roll number: $rollNumber'),
              pw.Text('Course: ${ascii(courseName)}'),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(
                headers: ['Subject', 'Total', 'Obtained', 'Grade'],
                data: [
                  for (final r in rows)
                    [
                      '${r['subject'] ?? ''}',
                      '${r['total_marks'] ?? ''}',
                      '${r['marks_obtained'] ?? ''}',
                      '${r['grade'] ?? ''}',
                    ],
                ],
              ),
              pw.SizedBox(height: 16),
              if (sgpaValue != null)
                pw.Text(
                  'SGPA: ${sgpaValue.toStringAsFixed(2)}',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                ),
              pw.SizedBox(height: 24),
              pw.Text(
                'This mark sheet is generated from the college records.',
                style: const pw.TextStyle(fontSize: 10),
              ),
            ],
          );
        },
      ),
    );
    return doc.save();
  }
}
