import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/assignment_service.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Assignments page.
///
/// * Teachers / HOD / Principal / Admin create assignments (subject,
///   division, deadline, documents) and grade submissions.
/// * Students submit a file and/or a written answer, and see only
///   their own submissions.
/// * Parents see their child's division assignments (read-only).
class AssignmentsPage extends ConsumerStatefulWidget {
  const AssignmentsPage({super.key});

  @override
  ConsumerState<AssignmentsPage> createState() => _AssignmentsPageState();
}

class _AssignmentsPageState extends ConsumerState<AssignmentsPage> {
  final _service = AssignmentService.instance;
  final _db = DatabaseService.instance;
  final _searchController = TextEditingController();

  bool _loading = true;
  String? _error;
  String _filter = 'All';
  String _search = '';

  List<Map<String, dynamic>> _assignments = [];
  Map<String, String> _subjectNames = {};
  Map<String, String> _divisionLabels = {};
  Map<String, String> _studentNames = {};
  Map<String, String> _rollNumbers = {};
  Map<String, Map<String, dynamic>?> _mySubmissions = {};
  Map<String, Map<String, int>> _counts = {};
  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _courses = [];
  String? _myStudentId;

  User? get _user => ref.watch(currentUserProvider);

  /// Staff (teacher/HOD/principal/admin) create and grade; students
  /// only submit; parents have no access to this module.
  bool get _canCreate {
    final role = _user?.role;
    return role != null &&
        AuthService.isStaff(role) &&
        AuthService.canWrite(role, AppModule.assignments);
  }

  bool get _isStudent => _user?.role == AppRole.student;

  bool get _isParent => _user?.role == AppRole.parent;

  /// Subjects/divisions pickable in the create form: HOD/teacher only
  /// their own department's.
  List<Map<String, dynamic>> get _scopedSubjects {
    final user = _user;
    if (user == null || !AuthService.isDepartmentScoped(user.role)) {
      return _subjects;
    }
    if (user.departmentId == null) return const [];
    final deptCourseIds = _courses
        .where((c) => c['department_id'] == user.departmentId)
        .map((c) => c['id'])
        .toSet();
    return _subjects
        .where((s) => deptCourseIds.contains(s['course_id']))
        .toList();
  }

  List<Map<String, dynamic>> get _scopedDivisions {
    final user = _user;
    if (user == null || !AuthService.isDepartmentScoped(user.role)) {
      return _divisions;
    }
    if (user.departmentId == null) return const [];
    final deptCourseIds = _courses
        .where((c) => c['department_id'] == user.departmentId)
        .map((c) => c['id'])
        .toSet();
    return _divisions
        .where((d) => deptCourseIds.contains(d['course_id']))
        .toList();
  }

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
      final divisions = await _db.fetchAll('divisions');
      final courses = await _db.fetchAll('courses');
      final students = await _db.fetchAll('students');
      final users = await _db.fetchAll('users');
      final assignments = await _service.assignmentsFor(user);

      final userNames = {
        for (final u in users) u['id'] as String: u['full_name'] as String,
      };
      final courseNames = {
        for (final c in courses) c['id'] as String: c['name'] as String,
      };
      final myStudentRows = _isStudent || user.role == AppRole.parent
          ? students.where((s) => s['user_id'] == user.id).toList()
          : <Map<String, dynamic>>[];
      final myStudentId = myStudentRows.isEmpty
          ? null
          : myStudentRows.first['id'] as String;
      // Parent: resolve the linked child.
      String? resolvedStudentId = myStudentId;
      if (user.role == AppRole.parent) {
        final rows = students.where((s) => s['user_id'] == user.id).toList();
        if (rows.isEmpty) {
          final parentRows = await _db.fetchAll(
            'parents',
            equals: {'user_id': user.id},
            limit: 1,
          );
          if (parentRows.isNotEmpty) {
            resolvedStudentId = parentRows.first['student_id'] as String;
          }
        } else {
          resolvedStudentId = rows.first['id'] as String;
        }
      }

      final mySubmissions = <String, Map<String, dynamic>?>{};
      if (resolvedStudentId != null) {
        for (final a in assignments) {
          mySubmissions[a['id'] as String] = await _service.mySubmission(
            a['id'] as String,
            resolvedStudentId,
          );
        }
      }
      final counts = <String, Map<String, int>>{};
      if (_canCreate) {
        for (final a in assignments) {
          counts[a['id'] as String] = await _service.countsFor(
            a['id'] as String,
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _assignments = assignments;
        _subjects = subjects;
        _divisions = divisions;
        _courses = courses;
        _subjectNames = {
          for (final s in subjects) s['id'] as String: s['name'] as String,
        };
        _divisionLabels = {
          for (final d in divisions)
            d['id'] as String:
                '${courseNames[d['course_id'] as String] ?? ''} — Div ${d['name']}',
        };
        _studentNames = {
          for (final s in students)
            s['id'] as String:
                userNames[s['user_id'] as String] ?? s['roll_number'] as String,
        };
        _rollNumbers = {
          for (final s in students)
            s['id'] as String: s['roll_number'] as String,
        };
        _myStudentId = resolvedStudentId;
        _mySubmissions = mySubmissions;
        _counts = counts;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load assignments: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final query = _search.toLowerCase();
    return _assignments.where((a) {
      final title = (a['title'] as String? ?? '').toLowerCase();
      final subject = (_subjectNames[a['subject_id'] as String] ?? '')
          .toLowerCase();
      if (query.isNotEmpty &&
          !title.contains(query) &&
          !subject.contains(query)) {
        return false;
      }
      if (_filter == 'All') return true;
      final due = DateTime.parse(a['due_at'] as String);
      final overdue = DateTime.now().isAfter(due);
      final mine = _mySubmissions[a['id'] as String];
      switch (_filter) {
        case 'Open':
          return !overdue;
        case 'Overdue':
          return overdue && (_isStudent ? mine == null : true);
        case 'Submitted':
          return _isStudent ? mine != null : true;
        case 'Pending':
          return _isStudent ? mine == null : true;
        case 'Marked':
          return mine != null && mine['marks_obtained'] != null;
        default:
          return true;
      }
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

  Future<void> _showCreateDialog() async {
    final user = _user;
    if (user == null || !_canCreate) {
      _snack('Only staff can create assignments.', isError: true);
      return;
    }
    final titleController = TextEditingController();
    final descController = TextEditingController();
    final marksController = TextEditingController(text: '20');
    final formKey = GlobalKey<FormState>();
    final scopedSubjects = _scopedSubjects;
    final scopedDivisions = _scopedDivisions;
    String? subjectId = scopedSubjects.isEmpty
        ? null
        : scopedSubjects.first['id'] as String;
    // Default to a division of the subject's course when possible.
    final subjectCourseId = scopedSubjects.isEmpty
        ? null
        : scopedSubjects.first['course_id'];
    final matchingDivisions = scopedDivisions
        .where((d) => d['course_id'] == subjectCourseId)
        .toList();
    String? divisionId = matchingDivisions.isNotEmpty
        ? matchingDivisions.first['id'] as String
        : (scopedDivisions.isEmpty
              ? null
              : scopedDivisions.first['id'] as String);
    String? formError;
    DateTime dueAt = DateTime.now().add(const Duration(days: 7));
    String? attachmentName;
    String? attachmentPath;
    var saving = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('New assignment'),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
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
                    maxLines: 3,
                  ),
                  const SizedBox(height: 12),
                  if (scopedSubjects.isEmpty)
                    const Text(
                      'No subjects in your department yet — add a subject before creating an assignment.',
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
                        for (final s in scopedSubjects)
                          DropdownMenuItem(
                            value: s['id'] as String,
                            child: Text(s['name'] as String),
                          ),
                      ],
                      onChanged: (v) => setDialogState(() => subjectId = v),
                    ),
                  const SizedBox(height: 12),
                  if (scopedDivisions.isEmpty)
                    const Text(
                      'No divisions in your department yet — add a division before creating an assignment.',
                      style: TextStyle(color: AppTheme.warning),
                    )
                  else
                    DropdownButtonFormField<String>(
                      initialValue: divisionId,
                      decoration: const InputDecoration(
                        labelText: 'Division',
                        hintText: 'Select a division',
                      ),
                      items: [
                        for (final d in scopedDivisions)
                          DropdownMenuItem(
                            value: d['id'] as String,
                            child: Text(
                              _divisionLabels[d['id'] as String] ?? '',
                            ),
                          ),
                      ],
                      onChanged: (v) => setDialogState(() => divisionId = v),
                    ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: marksController,
                    decoration: const InputDecoration(
                      labelText: 'Total marks *',
                    ),
                    keyboardType: TextInputType.number,
                    validator: (v) {
                      final n = int.tryParse(v ?? '');
                      return n == null || n <= 0
                          ? 'Enter marks greater than 0.'
                          : null;
                    },
                  ),
                  if (formError != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      formError!,
                      style: const TextStyle(color: AppTheme.error),
                    ),
                  ],
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(
                      'Deadline: ${DateFormat('d MMM yyyy, h:mm a').format(dueAt)}',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final first = DateTime.now();
                        final last = first.add(const Duration(days: 365));
                        final date = await showDatePicker(
                          context: context,
                          initialDate: clampPickerDate(dueAt, first, last),
                          firstDate: first,
                          lastDate: last,
                        );
                        if (date == null) return;
                        if (!context.mounted) return;
                        final time = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay.fromDateTime(dueAt),
                        );
                        setDialogState(() {
                          dueAt = DateTime(
                            date.year,
                            date.month,
                            date.day,
                            time?.hour ?? 23,
                            time?.minute ?? 59,
                          );
                        });
                      },
                      child: const Text('Change'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.attach_file_outlined),
                    title: Text(
                      attachmentName ?? 'Attach a document (optional)',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final result = await FilePicker.platform.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['pdf', 'doc', 'docx', 'txt'],
                        );
                        if (result == null) return;
                        setDialogState(() {
                          attachmentName = result.files.first.name;
                          attachmentPath = result.files.first.path;
                        });
                      },
                      child: const Text('Choose file'),
                    ),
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
                      if (subjectId == null || divisionId == null) {
                        setDialogState(
                          () => formError = 'Choose a subject and a division.',
                        );
                        return;
                      }
                      final subject = _subjects
                          .where((s) => s['id'] == subjectId)
                          .firstOrNull;
                      final division = _divisions
                          .where((d) => d['id'] == divisionId)
                          .firstOrNull;
                      if (subject != null &&
                          division != null &&
                          subject['course_id'] != division['course_id']) {
                        setDialogState(
                          () => formError =
                              'The selected subject does not belong to '
                              'the selected division\'s course. Pick a '
                              'subject and division from the same course.',
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        await _service.createAssignment(
                          createdBy: user,
                          title: titleController.text,
                          description: descController.text,
                          subjectId: subjectId!,
                          divisionId: divisionId!,
                          dueAt: dueAt,
                          totalMarks: int.parse(marksController.text),
                          attachmentName: attachmentName,
                          attachmentPath: attachmentPath,
                        );
                        if (context.mounted) Navigator.of(context).pop(true);
                      } on Exception catch (e) {
                        setDialogState(() => saving = false);
                        _snack(
                          'Could not save the assignment: ${friendlyError(e)}',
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
      _snack('Assignment created.');
      await _load();
    }
  }

  Future<void> _showDetail(Map<String, dynamic> assignment) async {
    final user = _user;
    if (user == null) return;
    final assignmentId = assignment['id'] as String;
    final mine = _mySubmissions[assignmentId];
    List<Map<String, dynamic>> submissions = [];
    List<Map<String, dynamic>> pending = [];
    try {
      if (_canCreate) {
        submissions = await _service.submissionsFor(assignmentId);
        pending = await _service.pendingStudents(assignment);
      }
    } on Exception catch (e) {
      _snack('Could not load submissions: ${friendlyError(e)}', isError: true);
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(assignment['title'] as String? ?? 'Assignment'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _subjectNames[assignment['subject_id'] as String] ?? '',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              Text(
                _divisionLabels[assignment['division_id'] as String] ?? '',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 8),
              Text(assignment['description'] as String? ?? ''),
              const SizedBox(height: 8),
              Text(
                'Deadline: ${DateFormat('d MMM yyyy, h:mm a').format(DateTime.parse(assignment['due_at'] as String))}',
              ),
              Text('Total marks: ${assignment['total_marks'] ?? ''}'),
              if (assignment['attachment_name'] != null)
                Text('Attachment: ${assignment['attachment_name']}'),
              const SizedBox(height: 16),
              if (_isStudent) ...[
                if (mine == null)
                  const Text(
                    'You have not submitted this assignment yet.',
                    style: TextStyle(color: AppTheme.warning),
                  )
                else ...[
                  Text(
                    'Submitted: ${DateFormat('d MMM yyyy, h:mm a').format(DateTime.parse(mine['submitted_at'] as String))}',
                  ),
                  if (AssignmentService.isLate(mine, assignment))
                    const Text(
                      'Submitted after the deadline.',
                      style: TextStyle(color: AppTheme.warning),
                    ),
                  if (mine['marks_obtained'] != null)
                    Text(
                      'Marks: ${mine['marks_obtained']} / ${assignment['total_marks']}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  if (mine['feedback'] != null)
                    Text('Feedback: ${mine['feedback']}'),
                ],
              ],
              if (_canCreate) ...[
                Text(
                  'Submissions (${submissions.length})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (submissions.isEmpty)
                  const Text(
                    'No submissions yet.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  for (final s in submissions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        _studentNames[s['student_id'] as String] ?? '',
                      ),
                      subtitle: Text(
                        '${_rollNumbers[s['student_id'] as String] ?? ''} • '
                        '${s['marks_obtained'] == null ? 'Not graded' : 'Marks: ${s['marks_obtained']}'}'
                        '${AssignmentService.isLate(s, assignment) ? ' • Late' : ''}',
                      ),
                      trailing: TextButton(
                        onPressed: () => _showGradeDialog(assignment, s),
                        child: const Text('Grade'),
                      ),
                    ),
                const SizedBox(height: 12),
                Text(
                  'Pending submissions (${pending.length})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (pending.isEmpty)
                  const Text(
                    'Everyone has submitted.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  for (final s in pending)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.pending_outlined),
                      title: Text(_studentNames[s['id'] as String] ?? ''),
                      subtitle: Text(_rollNumbers[s['id'] as String] ?? ''),
                    ),
              ],
            ],
          ),
        ),
        actions: [
          if (_canCreate)
            TextButton(
              onPressed: () async {
                if (!_canCreate) return;
                Navigator.of(context).pop();
                final csv = AssignmentService.reportCsv(
                  assignment: assignment,
                  submissions: submissions,
                  pendingStudents: pending,
                  studentNames: _studentNames,
                  rollNumbers: _rollNumbers,
                );
                await _saveTextFile(
                  'assignment-report-${assignment['id']}.csv',
                  csv,
                );
              },
              child: const Text('Export report (CSV)'),
            ),
          if (_canCreate)
            TextButton(
              onPressed: () async {
                if (!_canCreate) return;
                final confirmed = await _confirm(
                  'Delete assignment?',
                  'This deletes the assignment and all its submissions. This cannot be undone.',
                );
                if (!confirmed) return;
                if (!context.mounted) return;
                Navigator.of(context).pop();
                try {
                  await _service.deleteAssignment(assignment, user);
                  _snack('Assignment deleted.');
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
          if (_isStudent && _myStudentId != null)
            ElevatedButton(
              onPressed: () {
                Navigator.of(context).pop();
                _showSubmitDialog(assignment, mine);
              },
              child: Text(mine == null ? 'Submit' : 'Re-submit'),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    await _load();
  }

  Future<void> _showSubmitDialog(
    Map<String, dynamic> assignment,
    Map<String, dynamic>? existing,
  ) async {
    final user = _user;
    final studentId = _myStudentId;
    if (user == null || !_isStudent || studentId == null) {
      _snack('Only students can submit assignments.', isError: true);
      return;
    }
    final answerController = TextEditingController(
      text: existing?['text_answer'] as String? ?? '',
    );
    String? fileName = existing?['file_name'] as String?;
    String? filePath = existing?['file_url'] as String?;
    var saving = false;

    final submitted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Submit assignment'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.attach_file_outlined),
                  title: Text(fileName ?? 'Attach your file (PDF or document)'),
                  trailing: TextButton(
                    onPressed: () async {
                      final result = await FilePicker.platform.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: ['pdf', 'doc', 'docx', 'txt'],
                      );
                      if (result == null) return;
                      setDialogState(() {
                        fileName = result.files.first.name;
                        filePath = result.files.first.path;
                      });
                    },
                    child: const Text('Choose file'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: answerController,
                  decoration: const InputDecoration(
                    labelText:
                        'Written answer (optional if a file is attached)',
                  ),
                  maxLines: 5,
                ),
                const SizedBox(height: 8),
                const Text(
                  'The file name and your answer are stored with the submission. The file itself stays on this device.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                ),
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
                      if (fileName == null &&
                          answerController.text.trim().isEmpty) {
                        _snack(
                          'Attach a file or write an answer before submitting.',
                          isError: true,
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        await _service.submitAssignment(
                          submittedBy: user,
                          assignmentId: assignment['id'] as String,
                          studentId: studentId,
                          fileName: fileName,
                          filePath: filePath,
                          textAnswer: answerController.text,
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
              child: const Text('Submit'),
            ),
          ],
        ),
      ),
    );
    if (submitted == true) {
      _snack('Assignment submitted.');
      await _load();
    }
  }

  Future<void> _showGradeDialog(
    Map<String, dynamic> assignment,
    Map<String, dynamic> submission,
  ) async {
    final user = _user;
    if (user == null || !_canCreate) {
      _snack('Only staff can grade submissions.', isError: true);
      return;
    }
    final marksController = TextEditingController(
      text: submission['marks_obtained']?.toString() ?? '',
    );
    final feedbackController = TextEditingController(
      text: submission['feedback'] as String? ?? '',
    );
    final formKey = GlobalKey<FormState>();
    final total = (assignment['total_marks'] as num?)?.toDouble() ?? 0;

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Grade — ${_studentNames[submission['student_id'] as String] ?? ''}',
        ),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: marksController,
                decoration: InputDecoration(
                  labelText: 'Marks (out of $total) *',
                ),
                keyboardType: TextInputType.number,
                validator: (v) {
                  final n = double.tryParse(v ?? '');
                  if (n == null || n < 0 || n > total) {
                    return 'Enter marks between 0 and $total.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: feedbackController,
                decoration: const InputDecoration(labelText: 'Feedback'),
                maxLines: 3,
              ),
              if (submission['file_name'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'Attached file: ${submission['file_name']}',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                ),
              if (submission['text_answer'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Answer: ${submission['text_answer']}',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              try {
                await _service.gradeSubmission(
                  gradedBy: user,
                  submission: submission,
                  assignment: assignment,
                  marks: double.parse(marksController.text),
                  feedback: feedbackController.text,
                );
                if (context.mounted) Navigator.of(context).pop(true);
              } on Exception catch (e) {
                _snack(
                  'Could not save the grade: ${friendlyError(e)}',
                  isError: true,
                );
              }
            },
            child: const Text('Save grade'),
          ),
        ],
      ),
    );
    if (saved == true) {
      _snack('Grade saved.');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (lacksDepartment(_user)) {
      return const AppShell(title: 'Assignments', body: NoDepartmentView());
    }
    if (_isParent) {
      return const AppShell(
        title: 'Assignments',
        body: Center(
          child: Padding(
            padding: AppTheme.pagePadding,
            child: Text(
              'Assignments are not available for parent accounts.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        ),
      );
    }
    final filters = _isStudent
        ? const ['All', 'Open', 'Pending', 'Submitted', 'Marked', 'Overdue']
        : const ['All', 'Open', 'Overdue'];
    return AppShell(
      title: 'Assignments',
      floatingActionButton: _canCreate
          ? FloatingActionButton(
              onPressed: _showCreateDialog,
              tooltip: 'New assignment',
              child: const Icon(Icons.add),
            )
          : null,
      body: Padding(
        padding: AppTheme.pagePadding,
        child: Column(
          children: [
            TextField(
              controller: _searchController,
              decoration: const InputDecoration(
                hintText: 'Search assignments or subjects',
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
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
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
                    )
                  : _filtered.isEmpty
                  ? const Center(
                      child: Text(
                        'No assignments found.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        itemCount: _filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final a = _filtered[index];
                          final due = DateTime.parse(a['due_at'] as String);
                          final overdue = DateTime.now().isAfter(due);
                          final mine = _mySubmissions[a['id'] as String];
                          final counts = _counts[a['id'] as String];
                          return AppTheme.card(
                            child: InkWell(
                              onTap: () => _showDetail(a),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          a['title'] as String? ?? '',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium,
                                        ),
                                      ),
                                      AppTheme.statusChip(
                                        overdue ? 'Overdue' : 'Open',
                                        overdue
                                            ? AppTheme.error
                                            : AppTheme.success,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${_subjectNames[a['subject_id'] as String] ?? ''} • ${_divisionLabels[a['division_id'] as String] ?? ''}',
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Due ${DateFormat('d MMM yyyy, h:mm a').format(due)} • Total marks: ${a['total_marks'] ?? ''}',
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  if (_isStudent && mine != null) ...[
                                    const SizedBox(height: 8),
                                    AppTheme.statusChip(
                                      mine['marks_obtained'] != null
                                          ? 'Graded: ${mine['marks_obtained']} / ${a['total_marks']}'
                                          : 'Submitted',
                                      mine['marks_obtained'] != null
                                          ? AppTheme.success
                                          : AppTheme.warning,
                                    ),
                                  ],
                                  if (_isStudent && mine == null) ...[
                                    const SizedBox(height: 8),
                                    AppTheme.statusChip(
                                      'Not submitted',
                                      AppTheme.warning,
                                    ),
                                  ],
                                  if (counts != null) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      '${counts['submitted']} submitted • ${counts['graded']} graded • ${counts['pending']} pending',
                                      style: const TextStyle(
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  ],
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
      ),
    );
  }
}
