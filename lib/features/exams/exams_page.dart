import 'dart:async';
import 'dart:io';
import 'dart:math';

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
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/exam_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Examinations page: examination scheduling, marks entry, results,
/// SGPA/CGPA, question banks, online exams and the human-review
/// integrity queue. Marks UI lives here (there is no separate marks
/// module).
///
/// * Students take online exams and see only their own (published)
///   results. Parents see only their linked child's results.
/// * Only the assigned teacher / HOD / Principal may enter marks.
class ExamsPage extends ConsumerStatefulWidget {
  const ExamsPage({super.key});

  @override
  ConsumerState<ExamsPage> createState() => _ExamsPageState();
}

class _ExamsPageState extends ConsumerState<ExamsPage> {
  final _service = ExamService.instance;
  final _db = DatabaseService.instance;
  final _searchController = TextEditingController();

  bool _loading = true;
  String? _error;
  String _search = '';
  String _typeFilter = 'All';

  List<Map<String, dynamic>> _exams = [];
  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _students = [];
  List<Map<String, dynamic>> _academicYears = [];
  Map<String, String> _subjectNames = {};
  Map<String, int> _subjectCredits = {};
  Map<String, int> _subjectSemesters = {};
  Map<String, String> _divisionLabels = {};
  Map<String, String> _studentNames = {};
  Map<String, String> _rollNumbers = {};
  Map<String, String> _courseNames = {};
  Map<String, bool> _canManageExam = {};
  Map<String, List<Map<String, dynamic>>> _resultsByExam = {};
  Map<String, List<Map<String, dynamic>>> _submissionsByExam = {};
  List<Map<String, dynamic>> _myResults = [];
  List<Map<String, dynamic>> _flagged = [];
  String? _myStudentId;

  User? get _user => ref.watch(currentUserProvider);

  /// Staff create/grade; students attempt; parents only view their
  /// linked child's exams and results.
  bool get _isStaff {
    final role = _user?.role;
    return role != null &&
        AuthService.isStaff(role) &&
        AuthService.canWrite(role, AppModule.examinations);
  }

  bool get _isStudent => _user?.role == AppRole.student;

  bool get _isStudentOrParent =>
      _user?.role == AppRole.student || _user?.role == AppRole.parent;

  /// Subjects/divisions pickable in write forms: HOD/teacher only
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
      final academicYears = await _db.fetchAll('academic_years');
      final exams = await _service.examinationsFor(user);

      final userNames = {
        for (final u in users) u['id'] as String: u['full_name'] as String,
      };
      final courseNames = {
        for (final c in courses) c['id'] as String: c['name'] as String,
      };
      String? myStudentId;
      if (user.role == AppRole.student) {
        final mine = students.where((s) => s['user_id'] == user.id).toList();
        myStudentId = mine.isEmpty ? null : mine.first['id'] as String;
      } else if (user.role == AppRole.parent) {
        final parentRows = await _db.fetchAll(
          'parents',
          equals: {'user_id': user.id},
          limit: 1,
        );
        if (parentRows.isNotEmpty) {
          myStudentId = parentRows.first['student_id'] as String;
        }
      }

      final canManage = <String, bool>{};
      final resultsByExam = <String, List<Map<String, dynamic>>>{};
      final submissionsByExam = <String, List<Map<String, dynamic>>>{};
      if (_isStaff) {
        for (final e in exams) {
          final id = e['id'] as String;
          canManage[id] = await _service.canManageExam(user, e);
          resultsByExam[id] = await _service.resultsForExam(id);
          if (e['exam_type'] == 'online') {
            submissionsByExam[id] = await _service.submissionsForExam(id);
          }
        }
      }
      var myResults = <Map<String, dynamic>>[];
      if (myStudentId != null) {
        myResults = await _service.resultsForStudent(myStudentId);
        for (final e in exams) {
          if (e['exam_type'] != 'online') continue;
          final sub = await _service.mySubmission(
            e['id'] as String,
            myStudentId,
          );
          if (sub != null) submissionsByExam[e['id'] as String] = [sub];
        }
      }
      final flagged = _isStaff
          ? await _service.flaggedSubmissionsFor(user)
          : <Map<String, dynamic>>[];

      if (!mounted) return;
      setState(() {
        _exams = exams;
        _subjects = subjects;
        _divisions = divisions;
        _courses = courses;
        _students = students;
        _academicYears = academicYears;
        _subjectNames = {
          for (final s in subjects) s['id'] as String: s['name'] as String,
        };
        _subjectCredits = {
          for (final s in subjects)
            s['id'] as String: (s['credits'] as num?)?.toInt() ?? 0,
        };
        _subjectSemesters = {
          for (final s in subjects)
            s['id'] as String: (s['semester_number'] as num?)?.toInt() ?? 0,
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
        _courseNames = courseNames;
        _canManageExam = canManage;
        _resultsByExam = resultsByExam;
        _submissionsByExam = submissionsByExam;
        _myResults = myResults;
        _flagged = flagged;
        _myStudentId = myStudentId;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load examinations: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _filteredExams {
    final query = _search.toLowerCase();
    return _exams.where((e) {
      final title = (e['title'] as String? ?? '').toLowerCase();
      final subject = (_subjectNames[e['subject_id'] as String] ?? '')
          .toLowerCase();
      if (query.isNotEmpty &&
          !title.contains(query) &&
          !subject.contains(query)) {
        return false;
      }
      if (_typeFilter == 'All') return true;
      return e['exam_type'] == _typeFilter;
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

  Future<void> _saveBytes(String fileName, Uint8List bytes) async {
    if (kIsWeb) {
      _snack('File export needs the mobile or desktop app.', isError: true);
      return;
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes);
      _snack('Saved to ${file.path}');
    } on Exception catch (e) {
      _snack('Could not save the file: ${friendlyError(e)}', isError: true);
    }
  }

  String _examTypeLabel(String type) {
    return switch (type) {
      'unit_test' => 'Unit Test',
      'internal' => 'Internal',
      'semester' => 'Semester',
      'online' => 'Online',
      _ => type,
    };
  }

  Map<String, dynamic>? _examById(String id) {
    final found = _exams.where((e) => e['id'] == id).toList();
    return found.isEmpty ? null : found.first;
  }

  /// Grade for a result row, computed from its exam when not stored.
  String _gradeForResult(Map<String, dynamic> result) {
    final stored = result['grade'] as String?;
    if (stored != null && stored.isNotEmpty) return stored;
    final exam = _examById(result['examination_id'] as String);
    if (exam == null) return '-';
    final total = (exam['total_marks'] as num?)?.toDouble() ?? 0;
    final obtained = (result['marks_obtained'] as num?)?.toDouble() ?? 0;
    final passing = (exam['passing_marks'] as num?)?.toDouble();
    final passingPct = passing == null || total <= 0
        ? 40.0
        : passing * 100 / total;
    return ExamService.gradeFor(
      total <= 0 ? 0 : obtained * 100 / total,
      passingPct,
    );
  }

  /// SGPA per semester for the student's published results.
  List<Map<String, dynamic>> _sgpaBySemester() {
    final bySemester = <int, List<Map<String, dynamic>>>{};
    for (final r in _myResults) {
      final exam = _examById(r['examination_id'] as String);
      if (exam == null) continue;
      final semester = _subjectSemesters[exam['subject_id'] as String] ?? 0;
      final entry = {
        ...r,
        'total_marks': exam['total_marks'],
        'passing_marks': exam['passing_marks'],
        'credits': _subjectCredits[exam['subject_id'] as String] ?? 0,
        'grade': _gradeForResult(r),
      };
      bySemester.putIfAbsent(semester, () => []).add(entry);
    }
    return bySemester.entries.map((e) {
        final sgpa = ExamService.sgpa(e.value);
        final credits = e.value.fold<int>(
          0,
          (sum, r) => sum + ((r['credits'] as num?)?.toInt() ?? 0),
        );
        return {
          'semester': e.key,
          'sgpa': sgpa,
          'credits': credits,
          'results': e.value,
        };
      }).toList()
      ..sort((a, b) => (a['semester'] as int).compareTo(b['semester'] as int));
  }

  @override
  Widget build(BuildContext context) {
    if (lacksDepartment(_user)) {
      return const AppShell(title: 'Examinations', body: NoDepartmentView());
    }
    final tabs = <Tab>[
      const Tab(text: 'Examinations'),
      if (_isStaff) const Tab(text: 'Question Bank'),
      const Tab(text: 'Results'),
      if (_isStaff) const Tab(text: 'Review Queue'),
    ];
    return AppShell(
      title: 'Examinations',
      floatingActionButton: _isStaff
          ? FloatingActionButton(
              onPressed: _showCreateExamDialog,
              tooltip: 'New examination',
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
                        _buildExamsTab(),
                        if (_isStaff) _buildQuestionBankTab(),
                        _buildResultsTab(),
                        if (_isStaff) _buildReviewTab(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------
  // Examinations tab
  // ------------------------------------------------------------------

  Widget _buildExamsTab() {
    const typeFilters = ['All', 'unit_test', 'internal', 'semester', 'online'];
    return Padding(
      padding: AppTheme.pagePadding,
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              hintText: 'Search examinations or subjects',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final t in typeFilters)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(t == 'All' ? 'All' : _examTypeLabel(t)),
                      selected: _typeFilter == t,
                      onSelected: (_) => setState(() => _typeFilter = t),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _filteredExams.isEmpty
                ? const Center(
                    child: Text(
                      'No examinations found.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      itemCount: _filteredExams.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final e = _filteredExams[index];
                        final scheduled = DateTime.parse(
                          e['scheduled_at'] as String,
                        );
                        final isOnline = e['exam_type'] == 'online';
                        final results = _resultsByExam[e['id'] as String] ?? [];
                        final publishedCount = results
                            .where((r) => r['published'] == true)
                            .length;
                        final mySubmissions = _isStudentOrParent && isOnline
                            ? (_submissionsByExam[e['id'] as String] ?? [])
                                  .where((s) => s['student_id'] == _myStudentId)
                                  .toList()
                            : <Map<String, dynamic>>[];
                        return AppTheme.card(
                          child: InkWell(
                            onTap: () => _showExamDetail(e),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        e['title'] as String? ?? '',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                    ),
                                    AppTheme.statusChip(
                                      _examTypeLabel(
                                        e['exam_type'] as String? ?? '',
                                      ),
                                      isOnline
                                          ? AppTheme.warning
                                          : AppTheme.textSecondary,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${_subjectNames[e['subject_id'] as String] ?? ''} • ${_divisionLabels[e['division_id'] as String] ?? ''}',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${DateFormat('d MMM yyyy, h:mm a').format(scheduled)}'
                                  '${e['hall'] != null ? ' • ${e['hall']}' : ''} • ${e['total_marks']} marks',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                if (_isStaff) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    '${results.length} results • $publishedCount published',
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                                if (_isStudentOrParent && isOnline) ...[
                                  const SizedBox(height: 8),
                                  AppTheme.statusChip(
                                    mySubmissions.isEmpty
                                        ? 'Not attempted'
                                        : 'Submitted',
                                    mySubmissions.isEmpty
                                        ? AppTheme.warning
                                        : AppTheme.success,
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
    );
  }

  // ------------------------------------------------------------------
  // Create examination
  // ------------------------------------------------------------------

  Future<void> _showCreateExamDialog() async {
    final user = _user;
    if (user == null || !_isStaff) {
      _snack('Only staff can create examinations.', isError: true);
      return;
    }
    final titleController = TextEditingController();
    final hallController = TextEditingController();
    final totalController = TextEditingController(text: '30');
    final passingController = TextEditingController(text: '12');
    final durationController = TextEditingController(text: '60');
    final formKey = GlobalKey<FormState>();
    String examType = 'internal';
    final scopedSubjects = _scopedSubjects;
    final scopedDivisions = _scopedDivisions;
    String? subjectId = scopedSubjects.isEmpty
        ? null
        : scopedSubjects.first['id'] as String;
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
    String? academicYearId = _academicYears.isEmpty
        ? null
        : (_academicYears
                      .where((y) => y['is_current'] == true)
                      .toList()
                      .firstOrNull ??
                  _academicYears.first)['id']
              as String;
    DateTime scheduledAt = DateTime.now().add(const Duration(days: 3));
    String? paperName;
    String? paperPath;
    var saving = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('New examination'),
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
                  DropdownButtonFormField<String>(
                    initialValue: examType,
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: const [
                      DropdownMenuItem(
                        value: 'unit_test',
                        child: Text('Unit Test'),
                      ),
                      DropdownMenuItem(
                        value: 'internal',
                        child: Text('Internal'),
                      ),
                      DropdownMenuItem(
                        value: 'semester',
                        child: Text('Semester'),
                      ),
                      DropdownMenuItem(value: 'online', child: Text('Online')),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => examType = v ?? 'internal'),
                  ),
                  const SizedBox(height: 12),
                  if (scopedSubjects.isEmpty)
                    const Text(
                      'No subjects in your department yet — add a subject before creating an examination.',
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
                      'No divisions in your department yet — add a division before creating an examination.',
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
                  if (_academicYears.isEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'No academic year exists yet — add one before creating an examination.',
                      style: TextStyle(color: AppTheme.warning),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: totalController,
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
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: passingController,
                    decoration: const InputDecoration(
                      labelText: 'Passing marks',
                    ),
                    keyboardType: TextInputType.number,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) return null;
                      final n = double.tryParse(v);
                      final total = int.tryParse(totalController.text);
                      if (n == null || n < 0 || (total != null && n > total)) {
                        return 'Passing marks must be between 0 and the total marks.';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: durationController,
                    decoration: const InputDecoration(
                      labelText: 'Duration (minutes)',
                    ),
                    keyboardType: TextInputType.number,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) return null;
                      final n = int.tryParse(v);
                      return n == null || n <= 0
                          ? 'Duration must be greater than 0 minutes.'
                          : null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: hallController,
                    decoration: const InputDecoration(
                      labelText: 'Hall / venue',
                    ),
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
                      'Scheduled: ${DateFormat('d MMM yyyy, h:mm a').format(scheduledAt)}',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final first = DateTime.now();
                        final last = first.add(const Duration(days: 365));
                        final date = await showDatePicker(
                          context: context,
                          initialDate: clampPickerDate(
                            scheduledAt,
                            first,
                            last,
                          ),
                          firstDate: first,
                          lastDate: last,
                        );
                        if (date == null) return;
                        if (!context.mounted) return;
                        final time = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay.fromDateTime(scheduledAt),
                        );
                        setDialogState(() {
                          scheduledAt = DateTime(
                            date.year,
                            date.month,
                            date.day,
                            time?.hour ?? 10,
                            time?.minute ?? 0,
                          );
                        });
                      },
                      child: const Text('Change'),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.attach_file_outlined),
                    title: Text(paperName ?? 'Question paper (optional)'),
                    trailing: TextButton(
                      onPressed: () async {
                        final result = await FilePicker.platform.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['pdf', 'doc', 'docx'],
                        );
                        if (result == null) return;
                        setDialogState(() {
                          paperName = result.files.first.name;
                          paperPath = result.files.first.path;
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
                      if (subjectId == null ||
                          divisionId == null ||
                          academicYearId == null) {
                        setDialogState(
                          () => formError =
                              'Choose a subject, division and academic '
                              'year.',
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
                        await _service.createExamination(
                          createdBy: user,
                          title: titleController.text,
                          examType: examType,
                          subjectId: subjectId!,
                          divisionId: divisionId!,
                          academicYearId: academicYearId,
                          totalMarks: int.parse(totalController.text),
                          passingMarks: double.tryParse(passingController.text),
                          durationMinutes: int.tryParse(
                            durationController.text,
                          ),
                          scheduledAt: scheduledAt,
                          hall: hallController.text.isEmpty
                              ? null
                              : hallController.text,
                          questionPaperName: paperName,
                          questionPaperPath: paperPath,
                        );
                        if (context.mounted) Navigator.of(context).pop(true);
                      } on Exception catch (e) {
                        setDialogState(() => saving = false);
                        _snack(
                          'Could not save the examination: ${friendlyError(e)}',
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
      _snack('Examination created.');
      await _load();
    }
  }

  // ------------------------------------------------------------------
  // Examination detail: marks, publish, mark sheet, activity log
  // ------------------------------------------------------------------

  Future<void> _showExamDetail(Map<String, dynamic> exam) async {
    final user = _user;
    if (user == null) return;
    final examId = exam['id'] as String;
    final canManage = _canManageExam[examId] ?? false;
    final isOnline = exam['exam_type'] == 'online';
    final results = _resultsByExam[examId] ?? [];
    final submissions = _submissionsByExam[examId] ?? [];
    final divisionStudents = _students
        .where((s) => s['division_id'] == exam['division_id'])
        .toList();
    final resultByStudent = {
      for (final r in results) r['student_id'] as String: r,
    };
    final allPublished =
        results.isNotEmpty && results.every((r) => r['published'] == true);
    final mySubmission = _isStudentOrParent
        ? submissions
              .where((s) => s['student_id'] == _myStudentId)
              .toList()
              .firstOrNull
        : null;
    List<Map<String, dynamic>> activity = [];
    if (_isStaff) {
      try {
        activity = await _service.activityLog(examId);
      } on Exception {
        activity = [];
      }
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(exam['title'] as String? ?? 'Examination'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_subjectNames[exam['subject_id'] as String] ?? ''} • ${_divisionLabels[exam['division_id'] as String] ?? ''}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 4),
              Text(
                '${DateFormat('d MMM yyyy, h:mm a').format(DateTime.parse(exam['scheduled_at'] as String))}'
                '${exam['hall'] != null ? ' • Hall: ${exam['hall']}' : ''}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              Text(
                'Total marks: ${exam['total_marks']} • Passing: ${exam['passing_marks'] ?? '—'} • Duration: ${exam['duration_minutes'] ?? '—'} min',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              if (exam['question_paper_name'] != null)
                Text(
                  'Question paper: ${exam['question_paper_name']}',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
              const SizedBox(height: 16),
              if (_isStudentOrParent && isOnline) ...[
                if (mySubmission == null) ...[
                  Text(
                    _isStudent
                        ? 'You have not attempted this online exam yet.'
                        : 'Your child has not attempted this online exam yet.',
                  ),
                  if (_isStudent) ...[
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).pop();
                        _startOnlineExam(exam);
                      },
                      child: const Text('Start exam'),
                    ),
                  ],
                ] else ...[
                  Text(
                    'Submitted at ${DateFormat('d MMM yyyy, h:mm a').format(DateTime.parse(mySubmission['submitted_at'] as String))}',
                  ),
                  Text('Objective marks: ${mySubmission['auto_marks'] ?? 0}'),
                  if (mySubmission['descriptive_marks'] != null)
                    Text(
                      'Descriptive marks: ${mySubmission['descriptive_marks']}',
                    ),
                ],
                const SizedBox(height: 8),
              ],
              if (_isStaff) ...[
                Text(
                  'Results (${results.length} of ${divisionStudents.length} students)',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (divisionStudents.isEmpty)
                  const Text(
                    'No students are enrolled in this division yet.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                for (final s in divisionStudents)
                  Builder(
                    builder: (context) {
                      final r = resultByStudent[s['id'] as String];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_studentNames[s['id'] as String] ?? ''),
                        subtitle: Text(
                          r == null
                              ? 'No marks entered'
                              : 'Marks: ${r['marks_obtained']} / ${exam['total_marks']} • Grade: ${_gradeForResult(r)} • ${r['published'] == true ? 'Published' : 'Not published'}',
                        ),
                        trailing: canManage
                            ? TextButton(
                                onPressed: () =>
                                    _showMarksEntryDialog(exam, s, r),
                                child: Text(r == null ? 'Enter' : 'Edit'),
                              )
                            : null,
                      );
                    },
                  ),
                const SizedBox(height: 8),
                if (isOnline) ...[
                  Text(
                    'Online submissions (${submissions.length})',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (submissions.isEmpty)
                    const Text(
                      'No submissions yet.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    )
                  else
                    for (final sub in submissions)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _studentNames[sub['student_id'] as String] ?? '',
                        ),
                        subtitle: Text(
                          'Objective: ${sub['auto_marks'] ?? 0}'
                          '${sub['descriptive_marks'] == null ? ' • Descriptive: pending' : ' • Descriptive: ${sub['descriptive_marks']}'}'
                          '${sub['flagged_for_review'] == true ? ' • Flagged for review' : ''}',
                        ),
                        trailing: canManage
                            ? TextButton(
                                onPressed: () => _showEvaluateDialog(exam, sub),
                                child: const Text('Evaluate'),
                              )
                            : null,
                      ),
                  const SizedBox(height: 8),
                ],
                if (activity.isNotEmpty) ...[
                  Text(
                    'Activity log',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  for (final entry in activity.take(10))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '${entry['action']} — ${entry['record_type']}',
                      ),
                      subtitle: Text(
                        entry['created_at'] as String? ?? '',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
        actions: [
          if (_isStaff && canManage && results.isNotEmpty)
            TextButton(
              onPressed: () async {
                if (!_isStaff || !canManage) return;
                Navigator.of(context).pop();
                try {
                  await _service.setResultsPublished(
                    publishedBy: user,
                    examId: examId,
                    published: !allPublished,
                  );
                  _snack(
                    allPublished
                        ? 'Results unpublished.'
                        : 'Results published.',
                  );
                  await _load();
                } on Exception catch (e) {
                  _snack(
                    'Could not update results: ${friendlyError(e)}',
                    isError: true,
                  );
                }
              },
              child: Text(
                allPublished ? 'Unpublish results' : 'Publish results',
              ),
            ),
          if (_isStudentOrParent && _myStudentId != null)
            TextButton(
              onPressed: () async {
                Navigator.of(context).pop();
                await _exportMyMarkSheet(exam);
              },
              child: const Text('My result (PDF)'),
            ),
          if (_isStaff && canManage)
            TextButton(
              onPressed: () async {
                if (!_isStaff || !canManage) return;
                final confirmed = await _confirm(
                  'Delete examination?',
                  'This deletes the examination, its questions, submissions and results. This cannot be undone.',
                );
                if (!confirmed) return;
                if (!context.mounted) return;
                Navigator.of(context).pop();
                try {
                  await _service.deleteExamination(exam, user);
                  _snack('Examination deleted.');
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
    await _load();
  }

  Future<void> _exportMyMarkSheet(Map<String, dynamic> exam) async {
    final studentId = _myStudentId;
    if (studentId == null) return;
    final student = _students
        .where((s) => s['id'] == studentId)
        .toList()
        .firstOrNull;
    if (student == null) return;
    final courseName = _courseNames[student['course_id'] as String] ?? '';
    final yearLabel =
        _academicYears
                .where((y) => y['id'] == exam['academic_year_id'])
                .toList()
                .firstOrNull?['label']
            as String? ??
        '';
    final rows = _myResults
        .where((r) => r['examination_id'] == exam['id'])
        .map(
          (r) => {
            'subject': _subjectNames[exam['subject_id'] as String] ?? '',
            'total_marks': exam['total_marks'],
            'marks_obtained': r['marks_obtained'],
            'grade': _gradeForResult(r),
          },
        )
        .toList();
    final semesters = _sgpaBySemester();
    final sgpa = semesters.isEmpty ? null : semesters.first['sgpa'] as double?;
    final bytes = await _service.buildMarkSheetPdf(
      studentName: _studentNames[studentId] ?? '',
      rollNumber: _rollNumbers[studentId] ?? '',
      courseName: courseName,
      examTitle: exam['title'] as String? ?? '',
      academicYearLabel: yearLabel,
      rows: rows,
      sgpaValue: sgpa,
    );
    await _saveBytes('mark-sheet-${exam['id']}.pdf', bytes);
  }

  // ------------------------------------------------------------------
  // Marks entry
  // ------------------------------------------------------------------

  Future<void> _showMarksEntryDialog(
    Map<String, dynamic> exam,
    Map<String, dynamic> student,
    Map<String, dynamic>? existingResult,
  ) async {
    final user = _user;
    if (user == null || !_isStaff) {
      _snack('Only staff can enter marks.', isError: true);
      return;
    }
    final marksController = TextEditingController(
      text: existingResult?['marks_obtained']?.toString() ?? '',
    );
    final remarksController = TextEditingController(
      text: existingResult?['remarks'] as String? ?? '',
    );
    final formKey = GlobalKey<FormState>();
    final total = (exam['total_marks'] as num?)?.toDouble() ?? 0;

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Marks — ${_studentNames[student['id'] as String] ?? ''}'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${exam['title']} • Total marks: $total',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: marksController,
                decoration: const InputDecoration(
                  labelText: 'Marks obtained *',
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
                controller: remarksController,
                decoration: const InputDecoration(labelText: 'Remarks'),
                maxLines: 2,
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
                await _service.enterMarks(
                  enteredBy: user,
                  exam: exam,
                  studentId: student['id'] as String,
                  marks: double.parse(marksController.text),
                  remarks: remarksController.text,
                );
                if (context.mounted) Navigator.of(context).pop(true);
              } on Exception catch (e) {
                _snack(
                  'Could not save marks: ${friendlyError(e)}',
                  isError: true,
                );
              }
            },
            child: const Text('Save marks'),
          ),
        ],
      ),
    );
    if (saved == true) {
      _snack('Marks saved.');
      await _load();
    }
  }

  // ------------------------------------------------------------------
  // Online exam attempt + descriptive evaluation
  // ------------------------------------------------------------------

  Future<void> _startOnlineExam(Map<String, dynamic> exam) async {
    final user = _user;
    final studentId = _myStudentId;
    if (user == null || !_isStudent || studentId == null) {
      _snack('Only students can attempt online exams.', isError: true);
      return;
    }
    List<Map<String, dynamic>> questions;
    try {
      questions = await _service.questionsForExam(exam['id'] as String);
    } on Exception catch (e) {
      _snack('Could not load the exam: ${friendlyError(e)}', isError: true);
      return;
    }
    if (questions.isEmpty) {
      _snack('This exam has no questions yet.', isError: true);
      return;
    }
    if (!mounted) return;
    final submitted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => Dialog.fullscreen(
        child: _OnlineExamAttempt(
          exam: exam,
          questions: questions,
          studentId: studentId,
          onSubmit: (answers) async {
            await _service.submitOnlineExam(
              submittedBy: user,
              exam: exam,
              studentId: studentId,
              answers: answers,
            );
          },
        ),
      ),
    );
    if (submitted == true) {
      _snack('Exam submitted. Objective questions were scored automatically.');
      await _load();
    }
  }

  Future<void> _showEvaluateDialog(
    Map<String, dynamic> exam,
    Map<String, dynamic> submission,
  ) async {
    final user = _user;
    if (user == null || !_isStaff) {
      _snack('Only staff can evaluate submissions.', isError: true);
      return;
    }
    List<Map<String, dynamic>> questions;
    try {
      questions = await _service.questionsForExam(exam['id'] as String);
    } on Exception catch (e) {
      _snack('Could not load questions: ${friendlyError(e)}', isError: true);
      return;
    }
    final descriptive = questions
        .where(
          (q) =>
              q['question_type'] == 'short_answer' ||
              q['question_type'] == 'long_answer',
        )
        .toList();
    final answers =
        (submission['answers'] as Map?)?.cast<String, dynamic>() ?? {};
    final controllers = <String, TextEditingController>{
      for (final q in descriptive) q['id'] as String: TextEditingController(),
    };
    if (!mounted) return;
    final evaluated = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Evaluate — ${_studentNames[submission['student_id'] as String] ?? ''}',
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Objective marks: ${submission['auto_marks'] ?? 0}'),
              const SizedBox(height: 12),
              if (descriptive.isEmpty)
                const Text('This submission has no descriptive answers.'),
              for (final q in descriptive) ...[
                Text(
                  q['question_text'] as String,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Answer: ${answers[q['id'] as String] ?? '(no answer)'}',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: controllers[q['id'] as String],
                  decoration: InputDecoration(
                    labelText: 'Marks (out of ${q['marks']})',
                  ),
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 16),
              ],
              if (submission['flagged_for_review'] == true) ...[
                const Divider(),
                Text(
                  'Flagged for review: ${submission['flag_note'] ?? ''}',
                  style: const TextStyle(color: AppTheme.warning),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (submission['flagged_for_review'] == true)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(false);
                _showReviewDialog(submission);
              },
              child: const Text('Review flag'),
            ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop(false);
              _showFlagDialog(submission);
            },
            child: const Text('Flag for review'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final marks = <String, double>{};
              for (final q in descriptive) {
                final text = controllers[q['id'] as String]!.text;
                final value = double.tryParse(text);
                final max = (q['marks'] as num?)?.toDouble() ?? 0;
                if (value == null || value < 0 || value > max) {
                  _snack(
                    'Enter marks between 0 and $max for every descriptive question.',
                    isError: true,
                  );
                  return;
                }
                marks[q['id'] as String] = value;
              }
              try {
                await _service.evaluateDescriptive(
                  evaluatedBy: user,
                  submission: submission,
                  exam: exam,
                  marksByQuestionId: marks,
                );
                if (context.mounted) Navigator.of(context).pop(true);
              } on Exception catch (e) {
                _snack(
                  'Could not save the evaluation: ${friendlyError(e)}',
                  isError: true,
                );
              }
            },
            child: const Text('Save evaluation'),
          ),
        ],
      ),
    );
    if (evaluated == true) {
      _snack('Evaluation saved.');
      await _load();
    }
  }

  // ------------------------------------------------------------------
  // Question bank tab
  // ------------------------------------------------------------------

  Widget _buildQuestionBankTab() {
    return _QuestionBankTab(
      subjects: _scopedSubjects,
      subjectNames: _subjectNames,
      user: _user,
      onChanged: _load,
      snack: _snack,
    );
  }

  // ------------------------------------------------------------------
  // Results tab
  // ------------------------------------------------------------------

  Widget _buildResultsTab() {
    if (_isStudentOrParent) {
      final semesters = _sgpaBySemester();
      double? cgpa;
      if (semesters.isNotEmpty) {
        cgpa = ExamService.cgpa([
          for (final s in semesters)
            {'sgpa': s['sgpa'], 'credits': s['credits']},
        ]);
      }
      return Padding(
        padding: AppTheme.pagePadding,
        child: _myResults.isEmpty
            ? const Center(
                child: Text(
                  'No published results yet.',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              )
            : ListView(
                children: [
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Performance summary',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        for (final s in semesters)
                          Text(
                            'Semester ${s['semester']}: SGPA '
                            '${(s['sgpa'] as double?)?.toStringAsFixed(2) ?? '—'}',
                          ),
                        if (cgpa != null)
                          Text(
                            'CGPA (so far): ${cgpa.toStringAsFixed(2)}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        const SizedBox(height: 4),
                        const Text(
                          'Grades follow the 10-point scale (O = 10, A+ = 9, A = 8, B+ = 7, B = 6, C = 5, D = 4, F = 0).',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final r in _myResults)
                    Builder(
                      builder: (context) {
                        final exam = _examById(r['examination_id'] as String);
                        if (exam == null) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: AppTheme.card(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  exam['title'] as String? ?? '',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text(
                                  _subjectNames[exam['subject_id'] as String] ??
                                      '',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    AppTheme.statusChip(
                                      'Grade ${_gradeForResult(r)}',
                                      _gradeForResult(r) == 'F'
                                          ? AppTheme.error
                                          : AppTheme.success,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${r['marks_obtained']} / ${exam['total_marks']}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                                if (r['remarks'] != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(
                                      r['remarks'] as String,
                                      style: const TextStyle(
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
      );
    }
    // Staff overview: per-exam result counts and publish state.
    return Padding(
      padding: AppTheme.pagePadding,
      child: _exams.isEmpty
          ? const Center(
              child: Text(
                'No examinations yet.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            )
          : ListView.separated(
              itemCount: _exams.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final e = _exams[index];
                final results = _resultsByExam[e['id'] as String] ?? [];
                final published = results
                    .where((r) => r['published'] == true)
                    .length;
                final divisionStudents = _students
                    .where((s) => s['division_id'] == e['division_id'])
                    .length;
                return AppTheme.card(
                  child: InkWell(
                    onTap: () => _showExamDetail(e),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e['title'] as String? ?? '',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          '${_subjectNames[e['subject_id'] as String] ?? ''} • ${_examTypeLabel(e['exam_type'] as String? ?? '')}',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${results.length} of $divisionStudents results entered • $published published',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  // ------------------------------------------------------------------
  // Review queue tab (human review only — never an automated verdict)
  // ------------------------------------------------------------------

  Widget _buildReviewTab() {
    return Padding(
      padding: AppTheme.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Flagged submissions are reviewed by a teacher. A flag is only a request to look — it is never a finding that a student did anything wrong.',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _flagged.isEmpty
                ? const Center(
                    child: Text(
                      'No submissions are waiting for review.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                : ListView.separated(
                    itemCount: _flagged.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final s = _flagged[index];
                      final exam = _examById(s['examination_id'] as String);
                      return AppTheme.card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              exam?['title'] as String? ?? 'Examination',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              _studentNames[s['student_id'] as String] ?? '',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text('Flag note: ${s['flag_note'] ?? 'No note'}'),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                ElevatedButton(
                                  onPressed: () => _showReviewDialog(s),
                                  child: const Text('Review'),
                                ),
                                const SizedBox(width: 8),
                                if (exam != null)
                                  OutlinedButton(
                                    onPressed: () =>
                                        _showEvaluateDialog(exam, s),
                                    child: const Text('Evaluate answers'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  /// Asks for a note, then flags a submission for human review.
  /// A flag is only a request to look — never a finding of wrongdoing.
  Future<void> _showFlagDialog(Map<String, dynamic> submission) async {
    final user = _user;
    if (user == null || !_isStaff) {
      _snack('Only staff can flag submissions for review.', isError: true);
      return;
    }
    final noteController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final flagged = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Flag for review'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Describe what you noticed and why a teacher should look at this submission. Do not record a conclusion here — the review decides that.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: noteController,
                decoration: const InputDecoration(
                  labelText: 'What did you notice? *',
                ),
                maxLines: 3,
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'A note is required.'
                    : null,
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
                await _service.flagSubmission(
                  flaggedBy: user,
                  submission: submission,
                  note: noteController.text,
                );
                if (context.mounted) Navigator.of(context).pop(true);
              } on Exception catch (e) {
                _snack(
                  'Could not flag the submission: ${friendlyError(e)}',
                  isError: true,
                );
              }
            },
            child: const Text('Flag'),
          ),
        ],
      ),
    );
    if (flagged == true) {
      _snack('Submission flagged for review.');
      await _load();
    }
  }

  Future<void> _showReviewDialog(Map<String, dynamic> submission) async {
    final user = _user;
    if (user == null || !_isStaff) {
      _snack('Only staff can review flagged submissions.', isError: true);
      return;
    }
    String decision = 'cleared';
    final noteController = TextEditingController();
    final reviewed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Review flagged submission'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Student: ${_studentNames[submission['student_id'] as String] ?? ''}',
              ),
              Text(
                'Flag note: ${submission['flag_note'] ?? 'No note'}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              const Text(
                'Decide only after looking at the answers and, if needed, speaking with the student.',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: decision,
                decoration: const InputDecoration(labelText: 'Decision'),
                items: const [
                  DropdownMenuItem(
                    value: 'cleared',
                    child: Text('Cleared — no issue found'),
                  ),
                  DropdownMenuItem(
                    value: 'follow_up',
                    child: Text('Follow up — talk to the student / HOD'),
                  ),
                ],
                onChanged: (v) =>
                    setDialogState(() => decision = v ?? 'cleared'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteController,
                decoration: const InputDecoration(labelText: 'Review note'),
                maxLines: 3,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                try {
                  await _service.reviewSubmission(
                    reviewedBy: user,
                    submission: submission,
                    decision: decision,
                    note: noteController.text,
                  );
                  if (context.mounted) Navigator.of(context).pop(true);
                } on Exception catch (e) {
                  _snack(
                    'Could not save the review: ${friendlyError(e)}',
                    isError: true,
                  );
                }
              },
              child: const Text('Save review'),
            ),
          ],
        ),
      ),
    );
    if (reviewed == true) {
      _snack('Review recorded.');
      await _load();
    }
  }
}

/// Question bank tab: banks per subject, questions per bank, add and
/// delete questions, import a bank into an online exam.
class _QuestionBankTab extends StatefulWidget {
  final List<Map<String, dynamic>> subjects;
  final Map<String, String> subjectNames;
  final User? user;
  final Future<void> Function() onChanged;
  final void Function(String message, {bool isError}) snack;

  const _QuestionBankTab({
    required this.subjects,
    required this.subjectNames,
    required this.user,
    required this.onChanged,
    required this.snack,
  });

  @override
  State<_QuestionBankTab> createState() => _QuestionBankTabState();
}

class _QuestionBankTabState extends State<_QuestionBankTab> {
  final _service = ExamService.instance;

  bool get _canWrite {
    final role = widget.user?.role;
    return role != null &&
        AuthService.isStaff(role) &&
        AuthService.canWrite(role, AppModule.examinations);
  }

  String? _subjectId;
  String? _bankId;
  List<Map<String, dynamic>> _banks = [];
  List<Map<String, dynamic>> _questions = [];
  List<Map<String, dynamic>> _onlineExams = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _subjectId = widget.subjects.isEmpty
        ? null
        : widget.subjects.first['id'] as String;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final user = widget.user;
      if (user == null || _subjectId == null) {
        setState(() => _loading = false);
        return;
      }
      final banks = await _service.questionBanksFor(_subjectId!);
      final bankId =
          _bankId ?? (banks.isEmpty ? null : banks.first['id'] as String);
      final questions = bankId == null
          ? <Map<String, dynamic>>[]
          : await _service.questionsForBank(bankId);
      final exams = await _service.examinationsFor(user);
      final online = exams.where((e) => e['exam_type'] == 'online').toList();
      if (!mounted) return;
      setState(() {
        _banks = banks;
        _bankId = bankId;
        _questions = questions;
        _onlineExams = online;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      widget.snack(
        'Could not load question banks: ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _showAddBankDialog() async {
    final user = widget.user;
    if (user == null || !_canWrite) {
      widget.snack('Only staff can create question banks.', isError: true);
      return;
    }
    if (_subjectId == null) {
      widget.snack(
        'Add a subject before creating a question bank.',
        isError: true,
      );
      return;
    }
    final titleController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final created = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New question bank'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: titleController,
            decoration: const InputDecoration(labelText: 'Title *'),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Title is required.' : null,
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
                await _service.createQuestionBank(
                  createdBy: user,
                  subjectId: _subjectId!,
                  title: titleController.text,
                );
                if (context.mounted) Navigator.of(context).pop(true);
              } on Exception catch (e) {
                widget.snack(
                  'Could not create the bank: ${friendlyError(e)}',
                  isError: true,
                );
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (created == true) {
      await _load();
      await widget.onChanged();
    }
  }

  Future<void> _showAddQuestionDialog() async {
    final user = widget.user;
    if (user == null || !_canWrite) {
      widget.snack('Only staff can add questions.', isError: true);
      return;
    }
    if (_bankId == null) {
      widget.snack('Create a question bank first.', isError: true);
      return;
    }
    final textController = TextEditingController();
    final marksController = TextEditingController(text: '1');
    final correctController = TextEditingController();
    final optionControllers = List.generate(4, (_) => TextEditingController());
    final formKey = GlobalKey<FormState>();
    String type = 'mcq';

    final created = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('New question'),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: textController,
                    decoration: const InputDecoration(
                      labelText: 'Question text *',
                    ),
                    maxLines: 3,
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Question text is required.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: type,
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: const [
                      DropdownMenuItem(
                        value: 'mcq',
                        child: Text('Multiple choice'),
                      ),
                      DropdownMenuItem(
                        value: 'true_false',
                        child: Text('True / False'),
                      ),
                      DropdownMenuItem(
                        value: 'short_answer',
                        child: Text('Short answer'),
                      ),
                      DropdownMenuItem(
                        value: 'long_answer',
                        child: Text('Long answer'),
                      ),
                    ],
                    onChanged: (v) => setDialogState(() => type = v ?? 'mcq'),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: marksController,
                    decoration: const InputDecoration(labelText: 'Marks *'),
                    keyboardType: TextInputType.number,
                    validator: (v) {
                      final n = double.tryParse(v ?? '');
                      return n == null || n <= 0
                          ? 'Enter marks greater than 0.'
                          : null;
                    },
                  ),
                  if (type == 'mcq') ...[
                    const SizedBox(height: 12),
                    for (var i = 0; i < 4; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TextFormField(
                          controller: optionControllers[i],
                          decoration: InputDecoration(
                            labelText: 'Option ${String.fromCharCode(65 + i)}',
                          ),
                        ),
                      ),
                    TextFormField(
                      controller: correctController,
                      decoration: const InputDecoration(
                        labelText: 'Correct answer (exactly as in an option) *',
                      ),
                    ),
                  ],
                  if (type == 'true_false')
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: DropdownButtonFormField<String>(
                        initialValue: correctController.text.isEmpty
                            ? null
                            : correctController.text,
                        decoration: const InputDecoration(
                          labelText: 'Correct answer *',
                        ),
                        items: const [
                          DropdownMenuItem(value: 'True', child: Text('True')),
                          DropdownMenuItem(
                            value: 'False',
                            child: Text('False'),
                          ),
                        ],
                        onChanged: (v) => correctController.text = v ?? '',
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
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                if (type == 'mcq') {
                  final options = optionControllers
                      .map((c) => c.text.trim())
                      .where((t) => t.isNotEmpty)
                      .toList();
                  if (options.length < 2) {
                    widget.snack('Add at least two options.', isError: true);
                    return;
                  }
                  if (!options.contains(correctController.text.trim())) {
                    widget.snack(
                      'The correct answer must match one of the options exactly.',
                      isError: true,
                    );
                    return;
                  }
                }
                if (type == 'true_false' &&
                    correctController.text.trim().isEmpty) {
                  widget.snack('Choose the correct answer.', isError: true);
                  return;
                }
                try {
                  await _service.addQuestion(
                    createdBy: user,
                    questionBankId: _bankId,
                    questionText: textController.text,
                    questionType: type,
                    options: type == 'mcq'
                        ? optionControllers
                              .map((c) => c.text.trim())
                              .where((t) => t.isNotEmpty)
                              .toList()
                        : type == 'true_false'
                        ? const ['True', 'False']
                        : null,
                    correctAnswer: type == 'mcq' || type == 'true_false'
                        ? correctController.text.trim()
                        : null,
                    marks: double.parse(marksController.text),
                  );
                  if (context.mounted) Navigator.of(context).pop(true);
                } on Exception catch (e) {
                  widget.snack(
                    'Could not add the question: ${friendlyError(e)}',
                    isError: true,
                  );
                }
              },
              child: const Text('Add question'),
            ),
          ],
        ),
      ),
    );
    if (created == true) {
      await _load();
      await widget.onChanged();
    }
  }

  Future<void> _importBank(String examId) async {
    final user = widget.user;
    if (user == null || !_canWrite || _bankId == null) {
      widget.snack('Only staff can import question banks.', isError: true);
      return;
    }
    try {
      final count = await _service.importBankIntoExam(
        importedBy: user,
        questionBankId: _bankId!,
        examinationId: examId,
      );
      widget.snack('Imported $count question(s) into the exam.');
      await widget.onChanged();
    } on Exception catch (e) {
      widget.snack(
        'Could not import the bank: ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return Padding(
      padding: AppTheme.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.subjects.isEmpty)
            const Text(
              'No subjects exist yet — add a subject before using question banks.',
              style: TextStyle(color: AppTheme.warning),
            )
          else
            DropdownButtonFormField<String>(
              initialValue: safeDropdownValue(
                _subjectId,
                widget.subjects.map((s) => s['id'] as String?),
              ),
              decoration: const InputDecoration(
                labelText: 'Subject',
                hintText: 'Select a subject',
              ),
              items: [
                for (final s in widget.subjects)
                  DropdownMenuItem(
                    value: s['id'] as String,
                    child: Text(s['name'] as String),
                  ),
              ],
              onChanged: (v) {
                setState(() {
                  _subjectId = v;
                  _bankId = null;
                });
                _load();
              },
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _banks.isEmpty
                    ? const Text(
                        'No question banks for this subject yet.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      )
                    : DropdownButtonFormField<String>(
                        initialValue: safeDropdownValue(
                          _bankId,
                          _banks.map((b) => b['id'] as String?),
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Question bank',
                          hintText: 'Select a question bank',
                        ),
                        items: [
                          for (final b in _banks)
                            DropdownMenuItem(
                              value: b['id'] as String,
                              child: Text(b['title'] as String),
                            ),
                        ],
                        onChanged: (v) {
                          setState(() => _bankId = v);
                          _load();
                        },
                      ),
              ),
              if (_canWrite) ...[
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _showAddBankDialog,
                  child: const Text('New bank'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (_bankId != null) ...[
            Row(
              children: [
                if (_canWrite)
                  ElevatedButton(
                    onPressed: _showAddQuestionDialog,
                    child: const Text('Add question'),
                  ),
                const SizedBox(width: 8),
                if (_canWrite && _onlineExams.isNotEmpty)
                  OutlinedButton(
                    onPressed: () async {
                      final examId = await showDialog<String>(
                        context: context,
                        builder: (context) => SimpleDialog(
                          title: const Text('Import into online exam'),
                          children: [
                            for (final e in _onlineExams)
                              SimpleDialogOption(
                                onPressed: () =>
                                    Navigator.of(context)
                                        .pop(e['id'] as String),
                                child: Text(e['title'] as String),
                              ),
                          ],
                        ),
                      );
                      if (examId != null) await _importBank(examId);
                    },
                    child: const Text('Import into exam'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Expanded(
            child: _questions.isEmpty
                ? const Center(
                    child: Text(
                      'No questions in this bank yet.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                : ListView.separated(
                    itemCount: _questions.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final q = _questions[index];
                      final options =
                          (q['options'] as List?)?.cast<String>() ?? [];
                      return AppTheme.card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    q['question_text'] as String,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                ),
                                if (_canWrite)
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      color: AppTheme.error,
                                    ),
                                    tooltip: 'Delete question',
                                    onPressed: () async {
                                      if (!_canWrite) return;
                                      final confirmed = await showDialog<bool>(
                                        context: context,
                                        builder: (context) => AlertDialog(
                                          title: const Text('Delete question?'),
                                          content: const Text(
                                            'This question will be removed from the bank.',
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.of(context)
                                                      .pop(false),
                                              child: const Text('Cancel'),
                                            ),
                                            ElevatedButton(
                                              onPressed: () =>
                                                  Navigator.of(context)
                                                      .pop(true),
                                              child: const Text('Delete'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirmed != true) return;
                                      final user = widget.user;
                                      if (user == null) return;
                                      try {
                                        await _service.deleteQuestion(q, user);
                                        await _load();
                                      } on Exception catch (e) {
                                        widget.snack(
                                          'Could not delete: ${friendlyError(e)}',
                                          isError: true,
                                        );
                                      }
                                    },
                                  ),
                              ],
                            ),
                            Text(
                              '${q['question_type']} • ${q['marks']} mark(s)',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            if (options.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              for (final o in options)
                                Text(
                                  '• $o${o == q['correct_answer'] ? ' (correct)' : ''}',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Timed online-exam attempt: questions in randomised order, a
/// countdown, and automatic submission when time runs out.
class _OnlineExamAttempt extends StatefulWidget {
  final Map<String, dynamic> exam;
  final List<Map<String, dynamic>> questions;
  final String studentId;
  final Future<void> Function(Map<String, dynamic> answers) onSubmit;

  const _OnlineExamAttempt({
    required this.exam,
    required this.questions,
    required this.studentId,
    required this.onSubmit,
  });

  @override
  State<_OnlineExamAttempt> createState() => _OnlineExamAttemptState();
}

class _OnlineExamAttemptState extends State<_OnlineExamAttempt> {
  late final List<Map<String, dynamic>> _questions;
  final Map<String, dynamic> _answers = {};
  final Map<String, TextEditingController> _textControllers = {};
  late final int _totalSeconds;
  late int _remainingSeconds;
  Timer? _timer;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final seed = widget.exam['id'].hashCode ^ widget.studentId.hashCode;
    _questions = List.of(widget.questions)..shuffle(Random(seed));
    _totalSeconds =
        ((widget.exam['duration_minutes'] as num?)?.toInt() ?? 20) * 60;
    _remainingSeconds = _totalSeconds;
    for (final q in _questions) {
      final type = q['question_type'] as String?;
      if (type == 'short_answer' || type == 'long_answer') {
        _textControllers[q['id'] as String] = TextEditingController();
      }
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _remainingSeconds--;
      });
      if (_remainingSeconds <= 0) {
        _submit(auto: true);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in _textControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String get _timeLabel {
    final minutes = _remainingSeconds ~/ 60;
    final seconds = _remainingSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  Map<String, dynamic> _collectAnswers() {
    final answers = Map<String, dynamic>.from(_answers);
    for (final entry in _textControllers.entries) {
      answers[entry.key] = entry.value.text.trim();
    }
    return answers;
  }

  Future<void> _submit({bool auto = false}) async {
    if (_submitting) return;
    _submitting = true;
    _timer?.cancel();
    try {
      await widget.onSubmit(_collectAnswers());
      if (mounted) {
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              auto
                  ? 'Time is up — your exam was submitted automatically.'
                  : 'Exam submitted.',
            ),
          ),
        );
      }
    } on Exception catch (e) {
      _submitting = false;
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _remainingSeconds--);
        if (_remainingSeconds <= 0) _submit(auto: true);
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not submit: ${friendlyError(e)}'),
            backgroundColor: AppTheme.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lowTime = _remainingSeconds <= 60;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.exam['title'] as String? ?? 'Online exam'),
        automaticallyImplyLeading: false,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                _timeLabel,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: lowTime ? AppTheme.error : AppTheme.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: AppTheme.pagePadding,
        child: Column(
          children: [
            LinearProgressIndicator(
              value: _totalSeconds == 0 ? 0 : _remainingSeconds / _totalSeconds,
              backgroundColor: AppTheme.border,
              color: lowTime ? AppTheme.error : AppTheme.success,
            ),
            const SizedBox(height: 8),
            const Text(
              'Questions appear in random order. Your answers are submitted when you press Submit or when time runs out.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: _questions.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final q = _questions[index];
                  final id = q['id'] as String;
                  final type = q['question_type'] as String?;
                  final options = (q['options'] as List?)?.cast<String>() ?? [];
                  return AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Q${index + 1}. ${q['question_text']}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          '${q['marks']} mark(s)',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        if (type == 'mcq' || type == 'true_false')
                          RadioGroup<String>(
                            groupValue: _answers[id] as String?,
                            onChanged: (v) => setState(() => _answers[id] = v),
                            child: Column(
                              children: [
                                for (final option in options)
                                  RadioListTile<String>(
                                    title: Text(option),
                                    value: option,
                                  ),
                              ],
                            ),
                          )
                        else
                          TextField(
                            controller: _textControllers[id],
                            decoration: const InputDecoration(
                              labelText: 'Your answer',
                            ),
                            maxLines: type == 'long_answer' ? 6 : 3,
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _submitting ? null : () => _submit(),
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Submit exam'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
