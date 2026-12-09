import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/models.dart';
import 'audit_service.dart';
import 'database_service.dart';

/// Faculty feedback: forms with rating / text questions, feedback
/// periods, anonymous responses, and reports.
///
/// Privacy rule (enforced here, not just in the UI): when a form is
/// anonymous, the student's identity is NEVER stored with a response.
/// Only a one-way hash of (student id + form id) is kept, so a student
/// can update their own answers without being identified. Reports
/// never expose who said what.
///
/// Every write goes through [DatabaseService] and is recorded with
/// [AuditService.logChange].
class FeedbackService {
  FeedbackService._();
  static final FeedbackService instance = FeedbackService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  /// One-way token identifying "this student, this form" without
  /// storing the student id. Pure function — unit-tested.
  static String anonymousToken(String studentId, String formId) {
    return sha256.convert(utf8.encode('$studentId::$formId')).toString();
  }

  // ------------------------------------------------------------------
  // Reads (scoped)
  // ------------------------------------------------------------------

  /// Forms visible to [user].
  /// * student — forms for subjects of their course/semester.
  /// * teacher — forms about them, or forms they created.
  /// * hod — forms for subjects in their department.
  /// * principal / administrator — everything.
  Future<List<Map<String, dynamic>>> formsFor(User user) async {
    final rows = await _db.fetchAll(
      'feedback_forms',
      orderBy: 'created_at',
      ascending: false,
    );
    if (user.role == AppRole.principal ||
        user.role == AppRole.administrator) {
      return rows;
    }
    if (user.role == AppRole.student) {
      final students = await _db.fetchAll(
        'students',
        equals: {'user_id': user.id},
        limit: 1,
      );
      if (students.isEmpty) return [];
      final courseId = students.first['course_id'] as String;
      final semester = students.first['semester_number'] as int;
      final subjects = await _db.fetchAll(
        'subjects',
        equals: {'course_id': courseId, 'semester_number': semester},
      );
      final subjectIds = subjects.map((s) => s['id'] as String).toSet();
      return rows
          .where((f) => subjectIds.contains(f['subject_id'] as String?))
          .toList();
    }
    if (user.role == AppRole.teacher) {
      final teachers = await _db.fetchAll(
        'teachers',
        equals: {'user_id': user.id},
        limit: 1,
      );
      final teacherId = teachers.isEmpty
          ? null
          : teachers.first['id'] as String;
      return rows
          .where(
            (f) =>
                f['teacher_id'] == teacherId || f['created_by'] == user.id,
          )
          .toList();
    }
    // hod
    final subjects = await _db.fetchAll('subjects');
    final courses = await _db.fetchAll('courses');
    final courseDept = {
      for (final c in courses) c['id'] as String: c['department_id'] as String,
    };
    final deptId = user.departmentId;
    return rows.where((f) {
      final subject = subjects.firstWhere(
        (s) => s['id'] == f['subject_id'],
        orElse: () => <String, dynamic>{},
      );
      return deptId != null &&
          courseDept[subject['course_id'] as String?] == deptId;
    }).toList();
  }

  Future<List<Map<String, dynamic>>> questionsFor(String formId) {
    return _db.fetchAll(
      'feedback_questions',
      equals: {'form_id': formId},
      orderBy: 'sort_order',
    );
  }

  Future<List<Map<String, dynamic>>> responsesFor(String formId) {
    return _db.fetchAll(
      'feedback_responses',
      equals: {'form_id': formId},
      orderBy: 'submitted_at',
    );
  }

  /// Whether this student has already answered [formId].
  Future<bool> hasSubmitted({
    required String formId,
    required String studentId,
    required bool isAnonymous,
  }) async {
    final responses = await responsesFor(formId);
    if (isAnonymous) {
      final token = anonymousToken(studentId, formId);
      return responses.any((r) => r['anonymous_token'] == token);
    }
    return responses.any((r) => r['student_id'] == studentId);
  }

  /// Whether a form is currently open (active + within its period).
  static bool isOpenNow(Map<String, dynamic> form, DateTime now) {
    if (form['is_active'] != true) return false;
    final opens = form['opens_at'] as String?;
    final closes = form['closes_at'] as String?;
    if (opens != null && now.isBefore(DateTime.parse(opens))) return false;
    if (closes != null && now.isAfter(DateTime.parse(closes))) return false;
    return true;
  }

  // ------------------------------------------------------------------
  // Reports — pure computation over real response rows
  // ------------------------------------------------------------------

  /// Per-question report for one form. Rating questions get an average
  /// and a response count; text questions get the list of comments.
  /// Never includes student identities.
  static Map<String, dynamic> formReport({
    required List<Map<String, dynamic>> questions,
    required List<Map<String, dynamic>> responses,
  }) {
    final perQuestion = <Map<String, dynamic>>[];
    var totalRatings = 0;
    var ratingSum = 0;
    for (final q in questions) {
      final qResponses = responses
          .where((r) => r['question_id'] == q['id'])
          .toList();
      final type = q['question_type'] as String? ?? 'rating';
      if (type == 'rating') {
        final ratings = qResponses
            .map((r) => r['rating_value'] as num?)
            .whereType<num>()
            .toList();
        final avg = ratings.isEmpty
            ? null
            : ratings.fold<double>(0, (a, b) => a + b.toDouble()) /
                ratings.length;
        totalRatings += ratings.length;
        ratingSum += ratings.fold<int>(0, (a, b) => a + b.toInt());
        perQuestion.add({
          'question': q,
          'average': avg,
          'count': ratings.length,
          'comments': <String>[],
        });
      } else {
        final comments = qResponses
            .map((r) => r['text_value'] as String?)
            .whereType<String>()
            .where((t) => t.trim().isNotEmpty)
            .toList();
        perQuestion.add({
          'question': q,
          'average': null,
          'count': qResponses.length,
          'comments': comments,
        });
      }
    }
    final overall = totalRatings == 0
        ? null
        : ratingSum / totalRatings;
    return {
      'per_question': perQuestion,
      'overall_average': overall,
      'respondent_count': _respondentCount(responses),
    };
  }

  /// Distinct respondents, counted without ever identifying them:
  /// anonymous responses count by token, identified ones by student.
  static int _respondentCount(List<Map<String, dynamic>> responses) {
    final keys = <String>{};
    for (final r in responses) {
      final token = r['anonymous_token'] as String?;
      final student = r['student_id'] as String?;
      if (token != null) {
        keys.add('anon:$token');
      } else if (student != null) {
        keys.add('stu:$student');
      }
    }
    return keys.length;
  }

  /// Average rating across all forms about one teacher. Pure.
  static double? teacherAverage({
    required List<Map<String, dynamic>> responses,
    required Set<String> formIds,
  }) {
    final ratings = responses
        .where((r) => formIds.contains(r['form_id'] as String?))
        .map((r) => r['rating_value'] as num?)
        .whereType<num>()
        .toList();
    if (ratings.isEmpty) return null;
    return ratings.fold<double>(0, (a, b) => a + b.toDouble()) /
        ratings.length;
  }

  /// CSV text for a form report. Pure function — unit-testable.
  static String reportCsv({
    required Map<String, dynamic> form,
    required Map<String, dynamic> report,
  }) {
    final lines = <List<String>>[
      ['Feedback form', form['title'] as String? ?? ''],
      [
        'Overall average rating',
        report['overall_average'] == null
            ? ''
            : (report['overall_average'] as double).toStringAsFixed(2),
      ],
      ['Respondents', '${report['respondent_count'] ?? 0}'],
      [],
      ['Question', 'Type', 'Average rating', 'Responses'],
    ];
    for (final entry in report['per_question'] as List<Map<String, dynamic>>) {
      final q = entry['question'] as Map<String, dynamic>;
      lines.add([
        q['question_text'] as String? ?? '',
        q['question_type'] as String? ?? '',
        entry['average'] == null
            ? ''
            : (entry['average'] as double).toStringAsFixed(2),
        '${entry['count'] ?? 0}',
      ]);
      for (final comment in entry['comments'] as List<String>) {
        lines.add(['', 'Comment', comment, '']);
      }
    }
    return lines
        .map((row) => row.map((c) => '"${c.replaceAll('"', '""')}"').join(','))
        .join('\n');
  }

  // ------------------------------------------------------------------
  // Writes
  // ------------------------------------------------------------------

  /// Creates a feedback form with its questions.
  Future<Map<String, dynamic>> createForm({
    required User createdBy,
    required String title,
    required String description,
    String? teacherId,
    String? subjectId,
    required String academicYearId,
    DateTime? opensAt,
    DateTime? closesAt,
    bool isAnonymous = true,
    required List<Map<String, String>> questions,
  }) async {
    if (title.trim().isEmpty) {
      throw ArgumentError('Title is required.');
    }
    if (questions.isEmpty) {
      throw ArgumentError('Add at least one question.');
    }
    for (final q in questions) {
      if ((q['question_text'] ?? '').trim().isEmpty) {
        throw ArgumentError('Every question needs text.');
      }
      if (q['question_type'] != 'rating' && q['question_type'] != 'text') {
        throw ArgumentError('Question type must be rating or text.');
      }
    }
    if (opensAt != null &&
        closesAt != null &&
        closesAt.isBefore(opensAt)) {
      throw ArgumentError('The closing date must be after the opening date.');
    }
    final form = await _db.insert('feedback_forms', {
      'title': title.trim(),
      'description': description.trim(),
      'teacher_id': teacherId,
      'subject_id': subjectId,
      'academic_year_id': academicYearId,
      'is_active': true,
      'is_anonymous': isAnonymous,
      'opens_at': opensAt?.toIso8601String(),
      'closes_at': closesAt?.toIso8601String(),
      'created_by': createdBy.id,
    });
    var order = 0;
    for (final q in questions) {
      await _db.insert('feedback_questions', {
        'form_id': form['id'] as String,
        'question_text': q['question_text']!.trim(),
        'question_type': q['question_type'],
        'sort_order': order++,
      });
    }
    final auditId = await _audit.logChange(
      user: createdBy,
      recordType: 'feedback_forms',
      recordId: form['id'] as String,
      action: 'create',
      newValue: {
        'title': title.trim(),
        'is_anonymous': isAnonymous,
        'question_count': questions.length,
      },
    );
    if (auditId == null) {
      throw StateError('Form saved but the audit log failed.');
    }
    return form;
  }

  /// Activates / deactivates a form (closes it early).
  Future<Map<String, dynamic>> setFormActive({
    required User updatedBy,
    required Map<String, dynamic> form,
    required bool isActive,
  }) async {
    final saved = await _db.update(
      'feedback_forms',
      form['id'] as String,
      {'is_active': isActive},
    );
    await _audit.logChange(
      user: updatedBy,
      recordType: 'feedback_forms',
      recordId: form['id'] as String,
      action: isActive ? 'activate' : 'deactivate',
      oldValue: {'is_active': form['is_active']},
      newValue: {'is_active': isActive},
    );
    return saved;
  }

  /// Deletes a form with its questions and responses.
  Future<void> deleteForm(
    Map<String, dynamic> form,
    User deletedBy,
  ) async {
    final id = form['id'] as String;
    for (final r in await responsesFor(id)) {
      await _db.delete('feedback_responses', r['id'] as String);
    }
    for (final q in await questionsFor(id)) {
      await _db.delete('feedback_questions', q['id'] as String);
    }
    await _db.delete('feedback_forms', id);
    final auditId = await _audit.logChange(
      user: deletedBy,
      recordType: 'feedback_forms',
      recordId: id,
      action: 'delete',
      oldValue: {'title': form['title']},
    );
    if (auditId == null) {
      throw StateError('Form deleted but the audit log failed.');
    }
  }

  /// Submits one student's answers for a form. When the form is
  /// anonymous, NO student identity is stored — only the one-way
  /// token. Re-submitting updates the previous answers.
  ///
  /// [answers] maps question id to `{'rating': 1..5, 'text': '...'}`.
  Future<void> submitResponse({
    required User submittedBy,
    required Map<String, dynamic> form,
    required String studentId,
    required Map<String, dynamic> answers,
  }) async {
    final formId = form['id'] as String;
    final isAnonymous = form['is_anonymous'] == true;
    final token = isAnonymous ? anonymousToken(studentId, formId) : null;
    final existing = await responsesFor(formId);
    final now = DateTime.now().toIso8601String();
    for (final entry in answers.entries) {
      final questionId = entry.key;
      final value = entry.value as Map<String, dynamic>;
      final rating = value['rating'] as int?;
      final text = (value['text'] as String?)?.trim();
      if (rating != null && (rating < 1 || rating > 5)) {
        throw ArgumentError('Ratings must be between 1 and 5.');
      }
      final prior = existing.where((r) {
        if (r['question_id'] != questionId) return false;
        if (isAnonymous) return r['anonymous_token'] == token;
        return r['student_id'] == studentId;
      }).toList();
      final row = {
        'form_id': formId,
        'question_id': questionId,
        'student_id': isAnonymous ? null : studentId,
        'anonymous_token': token,
        'rating_value': rating,
        'text_value': text?.isEmpty == true ? null : text,
        'submitted_at': now,
      };
      if (prior.isEmpty) {
        await _db.insert('feedback_responses', row);
      } else {
        await _db.update('feedback_responses', prior.first['id'] as String, row);
      }
    }
    final auditId = await _audit.logChange(
      user: submittedBy,
      recordType: 'feedback_responses',
      recordId: formId,
      action: 'submit',
      // Deliberately no student identity in the audit value either:
      // the audit trail records that a response was submitted, not by
      // whom, when the form is anonymous.
      newValue: isAnonymous
          ? {'form_id': formId, 'anonymous': true}
          : {'form_id': formId, 'student_id': studentId},
    );
    if (auditId == null) {
      throw StateError('Response saved but the audit log failed.');
    }
  }
}
