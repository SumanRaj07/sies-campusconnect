import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/feedback_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Faculty feedback page.
///
/// * Students submit feedback for their subjects' teachers, inside the
///   form's open period. When a form is anonymous, the student's
///   identity is never stored with the response.
/// * Teachers / HOD / Principal see faculty performance reports at
///   form, teacher, department and subject level.
class FeedbackPage extends ConsumerStatefulWidget {
  const FeedbackPage({super.key});

  @override
  ConsumerState<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends ConsumerState<FeedbackPage> {
  final _service = FeedbackService.instance;
  final _db = DatabaseService.instance;
  final _searchController = TextEditingController();

  bool _loading = true;
  String? _error;
  String _search = '';
  String _filter = 'All';

  List<Map<String, dynamic>> _forms = [];
  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _teachers = [];
  List<Map<String, dynamic>> _academicYears = [];
  Map<String, String> _subjectNames = {};
  Map<String, String> _teacherNames = {};
  Map<String, String> _subjectCourseIds = {};
  Map<String, String> _courseDeptIds = {};
  Map<String, String> _departmentNames = {};
  Map<String, bool> _submitted = {};
  String? _myStudentId;

  User? get _user => ref.watch(currentUserProvider);

  /// Staff view reports only; creating/deleting forms is reserved
  /// for principal/administrator. Students submit; parents have no
  /// access to this module.
  bool get _isStaff {
    final role = _user?.role;
    return role != null && AuthService.isStaff(role);
  }

  bool get _canManageForms {
    final role = _user?.role;
    return role != null && AuthService.canManage(role);
  }

  bool get _isStudent => _user?.role == AppRole.student;

  bool get _isParent => _user?.role == AppRole.parent;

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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = _user;
      if (user == null) throw StateError('Not signed in.');
      final subjects = await _db.fetchAll('subjects');
      final teachers = await _db.fetchAll('teachers');
      final users = await _db.fetchAll('users');
      final courses = await _db.fetchAll('courses');
      final departments = await _db.fetchAll('departments');
      final academicYears = await _db.fetchAll('academic_years');
      final students = await _db.fetchAll('students');
      final forms = await _service.formsFor(user);

      final userNames = {
        for (final u in users) u['id'] as String: u['full_name'] as String,
      };
      String? myStudentId;
      if (_isStudent) {
        final mine = students.where((s) => s['user_id'] == user.id).toList();
        myStudentId = mine.isEmpty ? null : mine.first['id'] as String;
      }
      final submitted = <String, bool>{};
      if (myStudentId != null) {
        for (final f in forms) {
          submitted[f['id'] as String] = await _service.hasSubmitted(
            formId: f['id'] as String,
            studentId: myStudentId,
            isAnonymous: f['is_anonymous'] == true,
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _forms = forms;
        _subjects = subjects;
        _teachers = teachers;
        _academicYears = academicYears;
        _subjectNames = {
          for (final s in subjects) s['id'] as String: s['name'] as String,
        };
        _teacherNames = {
          for (final t in teachers)
            t['id'] as String:
                userNames[t['user_id'] as String] ?? t['employee_id'] as String,
        };
        _subjectCourseIds = {
          for (final s in subjects) s['id'] as String: s['course_id'] as String,
        };
        _courseDeptIds = {
          for (final c in courses)
            c['id'] as String: c['department_id'] as String,
        };
        _departmentNames = {
          for (final d in departments) d['id'] as String: d['name'] as String,
        };
        _submitted = submitted;
        _myStudentId = myStudentId;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load feedback forms: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final query = _search.toLowerCase();
    return _forms.where((f) {
      final title = (f['title'] as String? ?? '').toLowerCase();
      final teacher = (_teacherNames[f['teacher_id'] as String] ?? '')
          .toLowerCase();
      final subject = (_subjectNames[f['subject_id'] as String] ?? '')
          .toLowerCase();
      if (query.isNotEmpty &&
          !title.contains(query) &&
          !teacher.contains(query) &&
          !subject.contains(query)) {
        return false;
      }
      if (_filter == 'All') return true;
      if (_filter == 'Open') {
        return FeedbackService.isOpenNow(f, DateTime.now());
      }
      if (_filter == 'Closed') {
        return !FeedbackService.isOpenNow(f, DateTime.now());
      }
      if (_filter == 'Submitted') return _submitted[f['id'] as String] == true;
      if (_filter == 'Not submitted') {
        return _submitted[f['id'] as String] != true;
      }
      return true;
    }).toList();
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

  Future<bool> _confirm(String title, String message) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _saveTextFile(String fileName, String content) async {
    if (kIsWeb) {
      _snack('File export needs the mobile or desktop app.', isError: true);
      return;
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsString(content);
      _snack('Report saved to ${file.path}');
    } on Exception catch (e) {
      _snack('Could not save the report: ${friendlyError(e)}', isError: true);
    }
  }

  String _periodLabel(Map<String, dynamic> form) {
    final opens = form['opens_at'] as String?;
    final closes = form['closes_at'] as String?;
    final fmt = DateFormat('d MMM yyyy');
    if (opens == null && closes == null) return 'No fixed period';
    if (opens == null) return 'Closes ${fmt.format(DateTime.parse(closes!))}';
    if (closes == null) return 'Opens ${fmt.format(DateTime.parse(opens))}';
    return '${fmt.format(DateTime.parse(opens))} – ${fmt.format(DateTime.parse(closes))}';
  }

  String _departmentOfSubject(String? subjectId) {
    if (subjectId == null) return '';
    final courseId = _subjectCourseIds[subjectId];
    final deptId = courseId == null ? null : _courseDeptIds[courseId];
    return deptId == null ? '' : _departmentNames[deptId] ?? '';
  }

  // ------------------------------------------------------------------
  // Create form
  // ------------------------------------------------------------------

  Future<void> _showCreateDialog() async {
    final user = _user;
    if (user == null || !_canManageForms) {
      _snack(
        'Only principal or administrator can create feedback forms.',
        isError: true,
      );
      return;
    }
    final titleController = TextEditingController();
    final descController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    String? teacherId = _teachers.isEmpty
        ? null
        : _teachers.first['id'] as String;
    String? subjectId = _subjects.isEmpty
        ? null
        : _subjects.first['id'] as String;
    String? academicYearId = _academicYears.isEmpty
        ? null
        : (_academicYears
                      .where((y) => y['is_current'] == true)
                      .toList()
                      .firstOrNull ??
                  _academicYears.first)['id']
              as String;
    DateTime? opensAt = DateTime.now();
    DateTime? closesAt = DateTime.now().add(const Duration(days: 14));
    var isAnonymous = true;
    final questions = <Map<String, String>>[
      {
        'question_text': 'The teacher explains concepts clearly.',
        'question_type': 'rating',
      },
      {
        'question_text':
            'The teacher is punctual and completes the syllabus on time.',
        'question_type': 'rating',
      },
      {
        'question_text':
            'Any suggestions to improve the teaching of this subject?',
        'question_type': 'text',
      },
    ];
    var saving = false;
    String? formError;

    Future<DateTime?> pickDate(DateTime initial) async {
      final first = DateTime.now().subtract(const Duration(days: 1));
      final last = DateTime.now().add(const Duration(days: 365));
      return showDatePicker(
        context: context,
        initialDate: clampPickerDate(initial, first, last),
        firstDate: first,
        lastDate: last,
      );
    }

    final created = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('New feedback form'),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    controller: titleController,
                    decoration: const InputDecoration(labelText: 'Title *'),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Title is required.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: descController,
                    decoration: const InputDecoration(labelText: 'Description'),
                    maxLines: 2,
                  ),
                  const SizedBox(height: 12),
                  if (_teachers.isEmpty)
                    const Text(
                      'No teachers exist yet — add a teacher before creating a feedback form.',
                      style: TextStyle(color: AppTheme.warning),
                    )
                  else
                    DropdownButtonFormField<String>(
                      initialValue: teacherId,
                      decoration: const InputDecoration(
                        labelText: 'Teacher being reviewed',
                        hintText: 'Select a teacher',
                      ),
                      items: [
                        for (final t in _teachers)
                          DropdownMenuItem(
                            value: t['id'] as String,
                            child: Text(_teacherNames[t['id'] as String] ?? ''),
                          ),
                      ],
                      onChanged: (v) => setDialogState(() => teacherId = v),
                    ),
                  const SizedBox(height: 12),
                  if (_subjects.isEmpty)
                    const Text(
                      'No subjects exist yet — add a subject before creating a feedback form.',
                      style: TextStyle(color: AppTheme.warning),
                    )
                  else
                    DropdownButtonFormField<String>(
                      initialValue: subjectId,
                      decoration: const InputDecoration(
                        labelText: 'Subject',
                        hintText: 'Select a subject',
                      ),
                      items: [
                        for (final s in _subjects)
                          DropdownMenuItem(
                            value: s['id'] as String,
                            child: Text(s['name'] as String),
                          ),
                      ],
                      onChanged: (v) => setDialogState(() => subjectId = v),
                    ),
                  if (_academicYears.isEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'No academic year exists yet — add one before creating a feedback form.',
                      style: TextStyle(color: AppTheme.warning),
                    ),
                  ],
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(
                      'Opens: ${opensAt == null ? '—' : DateFormat('d MMM yyyy').format(opensAt!)}',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final picked = await pickDate(
                          opensAt ?? DateTime.now(),
                        );
                        if (picked != null) {
                          setDialogState(() => opensAt = picked);
                        }
                      },
                      child: const Text('Change'),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(
                      'Closes: ${closesAt == null ? '—' : DateFormat('d MMM yyyy').format(closesAt!)}',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final picked = await pickDate(
                          closesAt ?? DateTime.now(),
                        );
                        if (picked != null) {
                          setDialogState(() => closesAt = picked);
                        }
                      },
                      child: const Text('Change'),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Anonymous responses'),
                    subtitle: const Text(
                      'When on, no student identity is stored with a response.',
                    ),
                    value: isAnonymous,
                    onChanged: (v) => setDialogState(() => isAnonymous = v),
                  ),
                  if (formError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      formError!,
                      style: const TextStyle(color: AppTheme.error),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'Questions (${questions.length})',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < questions.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              initialValue: questions[i]['question_text'],
                              decoration: InputDecoration(
                                labelText: 'Question ${i + 1}',
                              ),
                              onChanged: (v) =>
                                  questions[i]['question_text'] = v,
                            ),
                          ),
                          const SizedBox(width: 8),
                          DropdownButton<String>(
                            value: questions[i]['question_type'],
                            items: const [
                              DropdownMenuItem(
                                value: 'rating',
                                child: Text('Rating'),
                              ),
                              DropdownMenuItem(
                                value: 'text',
                                child: Text('Text'),
                              ),
                            ],
                            onChanged: (v) => setDialogState(
                              () =>
                                  questions[i]['question_type'] = v ?? 'rating',
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              color: AppTheme.error,
                            ),
                            onPressed: () =>
                                setDialogState(() => questions.removeAt(i)),
                          ),
                        ],
                      ),
                    ),
                  OutlinedButton(
                    onPressed: () => setDialogState(
                      () => questions.add({
                        'question_text': '',
                        'question_type': 'rating',
                      }),
                    ),
                    child: const Text('Add question'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      if (teacherId == null ||
                          subjectId == null ||
                          academicYearId == null) {
                        setDialogState(
                          () => formError =
                              'Choose a teacher, a subject and an '
                              'academic year.',
                        );
                        return;
                      }
                      // The teacher must belong to the subject's
                      // course department.
                      final teacher = _teachers
                          .where((t) => t['id'] == teacherId)
                          .firstOrNull;
                      final subjectCourseId = _subjectCourseIds[subjectId];
                      final subjectDeptId = subjectCourseId == null
                          ? null
                          : _courseDeptIds[subjectCourseId];
                      if (teacher != null &&
                          subjectDeptId != null &&
                          teacher['department_id'] != subjectDeptId) {
                        setDialogState(
                          () => formError =
                              'The selected teacher is not in the '
                              'selected subject\'s department. Pick a '
                              'teacher and subject from the same '
                              'department.',
                        );
                        return;
                      }
                      if (questions.isEmpty) {
                        _snack('Add at least one question.', isError: true);
                        return;
                      }
                      if (questions.any(
                        (q) => (q['question_text'] ?? '').trim().isEmpty,
                      )) {
                        _snack('Every question needs text.', isError: true);
                        return;
                      }
                      if (opensAt != null &&
                          closesAt != null &&
                          closesAt!.isBefore(opensAt!)) {
                        _snack(
                          'The closing date cannot be before the opening date.',
                          isError: true,
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        await _service.createForm(
                          createdBy: user,
                          title: titleController.text,
                          description: descController.text,
                          teacherId: teacherId,
                          subjectId: subjectId,
                          academicYearId: academicYearId,
                          opensAt: opensAt,
                          closesAt: closesAt,
                          isAnonymous: isAnonymous,
                          questions: questions,
                        );
                        if (context.mounted) Navigator.of(context).pop(true);
                      } on Exception catch (e) {
                        setDialogState(() => saving = false);
                        _snack(
                          'Could not create the form: ${friendlyError(e)}',
                          isError: true,
                        );
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (created == true) {
      _snack('Feedback form created.');
      await _load();
    }
  }

  // ------------------------------------------------------------------
  // Submit a response (student)
  // ------------------------------------------------------------------

  Future<void> _showSubmitDialog(Map<String, dynamic> form) async {
    final user = _user;
    final studentId = _myStudentId;
    if (user == null || !_isStudent || studentId == null) {
      _snack('Only students can submit feedback.', isError: true);
      return;
    }
    List<Map<String, dynamic>> questions;
    try {
      questions = await _service.questionsFor(form['id'] as String);
    } on Exception catch (e) {
      _snack('Could not load the form: ${friendlyError(e)}', isError: true);
      return;
    }
    if (questions.isEmpty) {
      _snack('This form has no questions.', isError: true);
      return;
    }
    if (!mounted) return;
    final ratings = <String, int?>{
      for (final q in questions) q['id'] as String: null,
    };
    final texts = <String, TextEditingController>{
      for (final q in questions) q['id'] as String: TextEditingController(),
    };
    var saving = false;
    final alreadySubmitted = _submitted[form['id'] as String] == true;
    final isAnonymous = form['is_anonymous'] == true;

    final submitted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(form['title'] as String? ?? 'Feedback'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Teacher: ${_teacherNames[form['teacher_id'] as String] ?? ''}',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                Text(
                  'Subject: ${_subjectNames[form['subject_id'] as String] ?? ''}',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 8),
                Text(
                  isAnonymous
                      ? 'This form is anonymous — your identity is not stored with your answers.'
                      : 'Your name is recorded with this response.',
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (alreadySubmitted)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'You have already submitted this form. Submitting again updates your answers.',
                      style: TextStyle(color: AppTheme.warning),
                    ),
                  ),
                const SizedBox(height: 16),
                for (final q in questions) ...[
                  Text(
                    q['question_text'] as String,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (q['question_type'] == 'rating')
                    Wrap(
                      spacing: 8,
                      children: [
                        for (var v = 1; v <= 5; v++)
                          ChoiceChip(
                            label: Text('$v'),
                            selected: ratings[q['id'] as String] == v,
                            onSelected: (_) => setDialogState(
                              () => ratings[q['id'] as String] = v,
                            ),
                          ),
                      ],
                    )
                  else
                    TextField(
                      controller: texts[q['id'] as String],
                      decoration: const InputDecoration(
                        labelText: 'Your comment (optional)',
                      ),
                      maxLines: 3,
                    ),
                  const SizedBox(height: 16),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      final answers = <String, Map<String, dynamic>>{};
                      for (final q in questions) {
                        final id = q['id'] as String;
                        if (q['question_type'] == 'rating') {
                          if (ratings[id] == null) {
                            _snack(
                              'Please rate every rating question.',
                              isError: true,
                            );
                            return;
                          }
                          answers[id] = {'rating': ratings[id]};
                        } else {
                          answers[id] = {'text': texts[id]!.text};
                        }
                      }
                      setDialogState(() => saving = true);
                      try {
                        await _service.submitResponse(
                          submittedBy: user,
                          form: form,
                          studentId: studentId,
                          answers: answers,
                        );
                        if (context.mounted) Navigator.of(context).pop(true);
                      } on Exception catch (e) {
                        setDialogState(() => saving = false);
                        _snack(
                          'Could not submit: ${friendlyError(e)}',
                          isError: true,
                        );
                      }
                    },
              child: const Text('Submit feedback'),
            ),
          ],
        ),
      ),
    );
    if (submitted == true) {
      _snack('Thank you — your feedback was submitted.');
      await _load();
    }
  }

  // ------------------------------------------------------------------
  // Report (staff)
  // ------------------------------------------------------------------

  Future<void> _showReportDialog(Map<String, dynamic> form) async {
    final user = _user;
    if (user == null || !_isStaff) {
      _snack('Feedback reports are for staff only.', isError: true);
      return;
    }
    List<Map<String, dynamic>> questions;
    List<Map<String, dynamic>> responses;
    try {
      questions = await _service.questionsFor(form['id'] as String);
      responses = await _service.responsesFor(form['id'] as String);
    } on Exception catch (e) {
      _snack('Could not load the report: ${friendlyError(e)}', isError: true);
      return;
    }
    final report = FeedbackService.formReport(
      questions: questions,
      responses: responses,
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(form['title'] as String? ?? 'Report'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Teacher: ${_teacherNames[form['teacher_id'] as String] ?? ''}',
              ),
              Text(
                'Subject: ${_subjectNames[form['subject_id'] as String] ?? ''} • ${_departmentOfSubject(form['subject_id'] as String?)}',
              ),
              const SizedBox(height: 8),
              Text(
                'Respondents: ${report['respondent_count']} • Overall average: ${report['overall_average'] == null ? '—' : (report['overall_average'] as double).toStringAsFixed(2)} / 5',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              for (final entry
                  in report['per_question'] as List<Map<String, dynamic>>) ...[
                Text(
                  (entry['question'] as Map<String, dynamic>)['question_text']
                      as String,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  entry['average'] == null
                      ? '${entry['count']} response(s)'
                      : 'Average: ${(entry['average'] as double).toStringAsFixed(2)} / 5 • ${entry['count']} rating(s)',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                for (final comment in entry['comments'] as List<String>)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('“$comment”'),
                  ),
                const SizedBox(height: 12),
              ],
              const Text(
                'Comments are shown without any student identity.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
        actions: [
          if (_canManageForms || _user?.role == AppRole.hod)
            TextButton(
              onPressed: () async {
                Navigator.of(context).pop();
                final csv = FeedbackService.reportCsv(
                  form: form,
                  report: report,
                );
                await _saveTextFile('feedback-report-${form['id']}.csv', csv);
              },
              child: const Text('Export report (CSV)'),
            ),
          if (_canManageForms)
            TextButton(
              onPressed: () async {
                if (!_canManageForms) return;
                final confirmed = await _confirm(
                  'Delete form?',
                  'This deletes the form, its questions and all responses. This cannot be undone.',
                );
                if (!confirmed) return;
                if (!context.mounted) return;
                Navigator.of(context).pop();
                try {
                  await _service.deleteForm(form, user);
                  _snack('Form deleted.');
                  await _load();
                } on Exception catch (e) {
                  _snack(
                    'Could not delete: ${friendlyError(e)}',
                    isError: true,
                  );
                }
              },
              child: const Text(
                'Delete',
                style: TextStyle(color: AppTheme.error),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (lacksDepartment(_user)) {
      return const AppShell(title: 'Feedback', body: NoDepartmentView());
    }
    if (_isParent) {
      return const AppShell(
        title: 'Feedback',
        body: Center(
          child: Padding(
            padding: AppTheme.pagePadding,
            child: Text(
              'Feedback is not available for parent accounts.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        ),
      );
    }
    final tabs = <Tab>[
      const Tab(text: 'Forms'),
      if (_isStaff) const Tab(text: 'Faculty Report'),
    ];
    return AppShell(
      title: 'Feedback',
      floatingActionButton: _canManageForms
          ? FloatingActionButton(
              onPressed: _showCreateDialog,
              tooltip: 'New feedback form',
              child: const Icon(Icons.add),
            )
          : null,
      body: DefaultTabController(
        length: tabs.length,
        child: Column(
          children: [
            TabBar(
              tabs: tabs,
              labelColor: AppTheme.textPrimary,
              indicatorColor: AppTheme.primary,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
            ),
            Expanded(
              child: _loading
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
                  : TabBarView(
                      children: [
                        _buildFormsTab(),
                        if (_isStaff) _buildFacultyReportTab(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFormsTab() {
    final filters = _isStudent
        ? const ['All', 'Open', 'Closed', 'Submitted', 'Not submitted']
        : const ['All', 'Open', 'Closed'];
    return Padding(
      padding: AppTheme.pagePadding,
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              hintText: 'Search forms, teachers or subjects',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in filters)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _filtered.isEmpty
                ? const Center(
                    child: Text(
                      'No feedback forms found.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      itemCount: _filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final f = _filtered[index];
                        final open = FeedbackService.isOpenNow(
                          f,
                          DateTime.now(),
                        );
                        final submitted = _submitted[f['id'] as String] == true;
                        return AppTheme.card(
                          child: InkWell(
                            onTap: _isStudent
                                ? () => _showSubmitDialog(f)
                                : _isStaff
                                ? () => _showReportDialog(f)
                                : null,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        f['title'] as String? ?? '',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                    ),
                                    AppTheme.statusChip(
                                      open ? 'Open' : 'Closed',
                                      open
                                          ? AppTheme.success
                                          : AppTheme.textSecondary,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Teacher: ${_teacherNames[f['teacher_id'] as String] ?? ''}',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                Text(
                                  'Subject: ${_subjectNames[f['subject_id'] as String] ?? ''}',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                Text(
                                  _periodLabel(f),
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    if (f['is_anonymous'] == true)
                                      AppTheme.statusChip(
                                        'Anonymous',
                                        AppTheme.textSecondary,
                                      ),
                                    if (_isStudent) ...[
                                      const SizedBox(width: 8),
                                      AppTheme.statusChip(
                                        submitted
                                            ? 'Submitted'
                                            : 'Not submitted',
                                        submitted
                                            ? AppTheme.success
                                            : AppTheme.warning,
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFacultyReportTab() {
    return _FacultyReportTab(
      service: _service,
      db: _db,
      user: _user,
      teacherNames: _teacherNames,
      subjectNames: _subjectNames,
      departmentOfSubject: _departmentOfSubject,
      snack: _snack,
    );
  }
}

/// Faculty performance report: pick a teacher and see the average
/// rating across all of their forms, plus per-form and per-subject
/// breakdowns. All figures are computed from real responses.
class _FacultyReportTab extends StatefulWidget {
  final FeedbackService service;
  final DatabaseService db;
  final User? user;
  final Map<String, String> teacherNames;
  final Map<String, String> subjectNames;
  final String Function(String?) departmentOfSubject;
  final void Function(String message, {bool isError}) snack;

  const _FacultyReportTab({
    required this.service,
    required this.db,
    required this.user,
    required this.teacherNames,
    required this.subjectNames,
    required this.departmentOfSubject,
    required this.snack,
  });

  @override
  State<_FacultyReportTab> createState() => _FacultyReportTabState();
}

class _FacultyReportTabState extends State<_FacultyReportTab> {
  List<Map<String, dynamic>> _teachers = [];
  String? _teacherId;
  List<Map<String, dynamic>> _forms = [];
  Map<String, Map<String, dynamic>> _reports = {};
  double? _average;
  int _respondents = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadTeachers();
  }

  Future<void> _loadTeachers() async {
    try {
      var teachers = await widget.db.fetchAll('teachers');
      // Teacher sees only their own report; HOD only their department.
      final user = widget.user;
      if (user != null && user.role == AppRole.teacher) {
        teachers = teachers.where((t) => t['user_id'] == user.id).toList();
      } else if (user != null && user.role == AppRole.hod) {
        teachers = teachers
            .where((t) => t['department_id'] == user.departmentId)
            .toList();
      }
      if (!mounted) return;
      setState(() {
        _teachers = teachers;
        _teacherId = teachers.isEmpty ? null : teachers.first['id'] as String;
        _loading = false;
      });
      await _loadReport();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      widget.snack(
        'Could not load teachers: ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _loadReport() async {
    if (_teacherId == null) return;
    setState(() => _loading = true);
    try {
      final forms = await widget.db.fetchAll(
        'feedback_forms',
        equals: {'teacher_id': _teacherId},
      );
      final reports = <String, Map<String, dynamic>>{};
      final allResponses = <Map<String, dynamic>>[];
      final formIds = <String>{};
      for (final f in forms) {
        final questions = await widget.service.questionsFor(f['id'] as String);
        final responses = await widget.service.responsesFor(f['id'] as String);
        reports[f['id'] as String] = FeedbackService.formReport(
          questions: questions,
          responses: responses,
        );
        allResponses.addAll(responses);
        formIds.add(f['id'] as String);
      }
      final average = FeedbackService.teacherAverage(
        responses: allResponses,
        formIds: formIds,
      );
      final respondents = allResponses
          .map(
            (r) =>
                (r['anonymous_token'] as String?) ??
                (r['student_id'] as String?) ??
                '',
          )
          .where((t) => t.isNotEmpty)
          .toSet()
          .length;
      if (!mounted) return;
      setState(() {
        _forms = forms;
        _reports = reports;
        _average = average;
        _respondents = respondents;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      widget.snack(
        'Could not load the report: ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _teachers.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_teachers.isEmpty) {
      return const Center(
        child: Padding(
          padding: AppTheme.pagePadding,
          child: Text(
            'No teachers exist yet, so there is no faculty report to show.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      );
    }
    return Padding(
      padding: AppTheme.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String>(
            initialValue: safeDropdownValue(
              _teacherId,
              _teachers.map((t) => t['id'] as String?),
            ),
            decoration: const InputDecoration(
              labelText: 'Teacher',
              hintText: 'Select a teacher',
            ),
            items: [
              for (final t in _teachers)
                DropdownMenuItem(
                  value: t['id'] as String,
                  child: Text(widget.teacherNames[t['id'] as String] ?? ''),
                ),
            ],
            onChanged: (v) {
              setState(() => _teacherId = v);
              _loadReport();
            },
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_forms.isEmpty)
            const Center(
              child: Text(
                'No feedback forms for this teacher yet.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            )
          else
            Expanded(
              child: ListView(
                children: [
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.teacherNames[_teacherId] ?? '',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Average rating: ${_average == null ? '—' : '${_average!.toStringAsFixed(2)} / 5'}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '$_respondents respondent(s) across ${_forms.length} form(s).',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final f in _forms)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: AppTheme.card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              f['title'] as String? ?? '',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              'Subject: ${widget.subjectNames[f['subject_id'] as String] ?? ''} • ${widget.departmentOfSubject(f['subject_id'] as String?)}',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Average: ${(_reports[f['id'] as String]?['overall_average'] as double?)?.toStringAsFixed(2) ?? '—'} / 5 • Respondents: ${_reports[f['id'] as String]?['respondent_count'] ?? 0}',
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
