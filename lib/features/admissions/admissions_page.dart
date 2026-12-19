import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/admission_service.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Admissions.
///
/// Online application form (personal + guardian + academic history +
/// course selection + document/photograph upload by file name), tracking
/// by application number, verification workflow, approve/reject, and
/// student-account creation on approval. Principal can edit admission
/// info at every stage.
class AdmissionsPage extends StatefulWidget {
  const AdmissionsPage({super.key});

  @override
  State<AdmissionsPage> createState() => _AdmissionsPageState();
}

class _AdmissionsPageState extends State<AdmissionsPage> {
  final _searchController = TextEditingController();
  String _query = '';
  String? _statusFilter;
  String? _courseFilter;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _applications = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _feeStructures = [];

  User get _user => AuthService.instance.currentUser!;

  /// Principal, administrator and HOD manage admissions.
  bool get _canManage => AuthService.canWrite(_user.role, AppModule.admissions);
  bool get _canEdit => _canManage;

  /// Courses an HOD may pick/filter by: only their department's.
  List<Map<String, dynamic>> get _scopedCourses => _user.role == AppRole.hod
      ? _courses.where((c) => c['department_id'] == _user.departmentId).toList()
      : _courses;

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
      final db = DatabaseService.instance;
      final applications = await AdmissionService.instance.listAdmissions(
        includeArchived: true,
      );
      final courses = await db.fetchAll('courses');
      final divisions = await db.fetchAll('divisions');
      final feeStructures = await db.fetchAll('fee_structures');
      if (!mounted) return;
      setState(() {
        _applications = applications;
        _courses = courses;
        _divisions = divisions;
        _feeStructures = feeStructures;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load applications: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _filtered {
    var rows = _applications.where((r) => r['is_deleted'] != true).toList();
    if (_user.role == AppRole.hod) {
      // HOD sees only applications for courses in their department
      // (none when no department is assigned — fail closed).
      final deptCourseIds = _scopedCourses.map((c) => c['id']).toSet();
      rows = rows.where((r) => deptCourseIds.contains(r['course_id'])).toList();
    }
    if (_statusFilter != null) {
      rows = rows.where((r) => r['status'] == _statusFilter).toList();
    }
    if (_courseFilter != null) {
      rows = rows.where((r) => r['course_id'] == _courseFilter).toList();
    }
    if (_query.isNotEmpty) {
      rows = rows
          .where((r) => AdmissionService.matchesQuery(r, _query))
          .toList();
    }
    return rows;
  }

  Map<String, int> get _statusCounts {
    final counts = <String, int>{};
    var rows = _applications.where((r) => r['is_deleted'] != true);
    if (_user.role == AppRole.hod) {
      final deptCourseIds = _scopedCourses.map((c) => c['id']).toSet();
      rows = rows.where((r) => deptCourseIds.contains(r['course_id']));
    }
    for (final row in rows) {
      final status = row['status'] as String? ?? 'applied';
      counts[status] = (counts[status] ?? 0) + 1;
    }
    return counts;
  }

  String _courseName(String id) {
    final row = _courses.where((c) => c['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['name'] as String;
  }

  double? _courseFee(String courseId) {
    final row = _feeStructures
        .where((f) => f['course_id'] == courseId)
        .toList();
    if (row.isEmpty) return null;
    final total = row.first['total_fee'];
    return total is num ? total.toDouble() : null;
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

  Future<void> _openForm({Map<String, dynamic>? existing}) async {
    if (!_canManage) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _AdmissionFormDialog(
        existing: existing,
        courses: _scopedCourses,
        canEdit: _canEdit,
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _moveStatus(
    Map<String, dynamic> application,
    String toStatus,
  ) async {
    if (!_canManage) return;
    final note = await showDialog<String>(
      context: context,
      builder: (context) {
        final controller = TextEditingController();
        return AlertDialog(
          title: Text(
            'Move to ${AdmissionService.statusLabels[toStatus] ?? toStatus}',
          ),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: 'Decision note (optional)',
            ),
            maxLines: 2,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: const Text('Confirm'),
            ),
          ],
        );
      },
    );
    if (note == null) return;
    try {
      await AdmissionService.instance.moveToStatus(
        actor: _user,
        application: application,
        toStatus: toStatus,
        note: note.isEmpty ? null : note,
      );
      _snack('Application updated.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not update: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _createAccount(Map<String, dynamic> application) async {
    if (!_canManage) return;
    final picked = await showDialog<(String, int, String?)>(
      context: context,
      builder: (context) {
        String? divisionId;
        int semester = 1;
        var password = '';
        final divisionsForCourse = _divisions
            .where((d) => d['course_id'] == application['course_id'])
            .toList();
        return AlertDialog(
          title: const Text('Create student account'),
          content: StatefulBuilder(
            builder: (context, setDialogState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (divisionsForCourse.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'No divisions exist for this course yet — add a '
                      'division first, then create the account.',
                      style: TextStyle(color: AppTheme.error),
                    ),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: divisionId,
                    hint: const Text('Division'),
                    items: divisionsForCourse
                        .map(
                          (d) => DropdownMenuItem<String>(
                            value: d['id'] as String,
                            child: Text('Division ${d['name']}'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => divisionId = v),
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: semester,
                  decoration: const InputDecoration(labelText: 'Semester'),
                  items: [1, 2, 3, 4, 5, 6]
                      .map(
                        (n) => DropdownMenuItem(
                          value: n,
                          child: Text('Semester $n'),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => semester = v ?? 1),
                ),
                const SizedBox(height: 12),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Initial password (optional, min 8 characters)',
                    helperText: 'If set, the student can sign in with it right away (demo mode).',
                  ),
                  obscureText: true,
                  onChanged: (v) => password = v,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(
                divisionId == null
                    ? null
                    : (
                        divisionId!,
                        semester,
                        password.isEmpty ? null : password,
                      ),
              ),
              child: const Text('Create account'),
            ),
          ],
        );
      },
    );
    if (picked == null) return;
    try {
      final student = await AdmissionService.instance.createStudentAccount(
        actor: _user,
        application: application,
        divisionId: picked.$1,
        semesterNumber: picked.$2,
        password: picked.$3,
      );
      final guidance = student['credential_guidance'] as String?;
      _snack(
        'Student account created — roll number ${student['roll_number']}.',
      );
      if (guidance != null && mounted) {
        await showPartialSaveDialog(
          context,
          guidance: guidance,
          onRetry: () => AuthService.instance.createLoginCredentials(
            email: application['email'] as String? ?? '',
            password: picked.$3 ?? '',
            role: AppRole.student,
            profileId: student['user_id'] as String? ?? '',
          ),
        );
      }
      await _load();
    } on Exception catch (e) {
      _snack('Could not create account: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _archive(Map<String, dynamic> application) async {
    if (!_canManage) return;
    final ok = await _confirm(
      'Archive application',
      'Archive the application from ${application['applicant_name']}? '
          'The record is kept and can be restored from the Admin page.',
    );
    if (!ok) return;
    try {
      await AdmissionService.instance.archiveApplication(
        actor: _user,
        application: application,
      );
      _snack('Application archived.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not archive: ${friendlyError(e)}', isError: true);
    }
  }

  void _showDetails(Map<String, dynamic> application) {
    final status = application['status'] as String? ?? 'applied';
    final stageIndex = AdmissionService.workflowStages.indexOf(status);
    final fee = _courseFee(application['course_id'] as String);
    final documents =
        (application['documents'] as List?)
            ?.map((d) => d.toString())
            .toList() ??
        const [];
    final allowed = AdmissionService.allowedTransitions[status] ?? const [];
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(application['applicant_name'] as String),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _detail(
                'Application No.',
                application['application_number'] as String? ?? '—',
              ),
              _detail('Email', application['email'] as String? ?? '—'),
              _detail('Phone', application['phone'] as String? ?? '—'),
              _detail(
                'Course',
                _courseName(application['course_id'] as String),
              ),
              _detail(
                'Applied',
                _formatDate(application['applied_at'] as String?),
              ),
              _detail(
                'Guardian',
                application['guardian_name'] as String? ?? '—',
              ),
              _detail(
                'Guardian phone',
                application['guardian_phone'] as String? ?? '—',
              ),
              _detail(
                'Previous school',
                application['previous_school'] as String? ?? '—',
              ),
              _detail(
                'Previous %',
                application['previous_percentage'] == null
                    ? '—'
                    : '${application['previous_percentage']}%',
              ),
              _detail(
                'Photograph',
                application['photo_url'] as String? ?? 'Not uploaded',
              ),
              _detail(
                'Documents',
                documents.isEmpty ? 'None uploaded' : documents.join(', '),
              ),
              if (application['decision_note'] != null)
                _detail(
                  'Decision note',
                  application['decision_note'] as String,
                ),
              const SizedBox(height: 12),
              Text('Workflow', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              for (var i = 0; i < AdmissionService.workflowStages.length; i++)
                Row(
                  children: [
                    Icon(
                      status == 'rejected'
                          ? Icons.cancel_outlined
                          : i <= stageIndex || status == 'enrolled'
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color: status == 'rejected'
                          ? AppTheme.error
                          : i <= stageIndex || status == 'enrolled'
                          ? AppTheme.success
                          : AppTheme.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      AdmissionService.statusLabels[AdmissionService
                              .workflowStages[i]] ??
                          AdmissionService.workflowStages[i],
                    ),
                  ],
                ),
              if (status == 'rejected')
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'This application was rejected.',
                    style: TextStyle(color: AppTheme.error),
                  ),
                ),
              if (fee != null &&
                  (status == 'fee_payment' || status == 'enrolled'))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Admission fee',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          'Total course fee: Rs ${NumberFormat('#,##0.00').format(fee)}. '
                          'Payable at the accounts office before the student '
                          'account is activated.',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          if (_canEdit)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                _openForm(existing: application);
              },
              child: const Text('Edit'),
            ),
          if (_canManage)
            for (final next in allowed)
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  if (next == 'enrolled') {
                    _createAccount(application);
                  } else {
                    _moveStatus(application, next);
                  }
                },
                child: Text(
                  next == 'enrolled'
                      ? 'Create account'
                      : AdmissionService.statusLabels[next] ?? next,
                  style: TextStyle(
                    color: next == 'rejected' ? AppTheme.error : null,
                  ),
                ),
              ),
        ],
      ),
    );
  }

  String _formatDate(String? raw) {
    if (raw == null) return '—';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    return DateFormat('d MMM yyyy').format(parsed);
  }

  Widget _detail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  Color _statusColor(String status) {
    return switch (status) {
      'enrolled' => AppTheme.success,
      'rejected' => AppTheme.error,
      'fee_payment' => AppTheme.success,
      'waitlisted' => AppTheme.warning,
      _ => AppTheme.warning,
    };
  }

  @override
  Widget build(BuildContext context) {
    if (lacksDepartment(_user)) {
      return const AppShell(title: 'Admissions', body: NoDepartmentView());
    }
    final rows = _filtered;
    final counts = _statusCounts;
    return AppShell(
      title: 'Admissions',
      floatingActionButton: _canManage
          ? FloatingActionButton(
              onPressed: () => _openForm(),
              tooltip: 'New application',
              child: const Icon(Icons.add),
            )
          : null,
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
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final entry
                              in AdmissionService.statusLabels.entries)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: AppTheme.card(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      '${counts[entry.key] ?? 0}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                    ),
                                    Text(
                                      entry.value,
                                      style: const TextStyle(
                                        color: AppTheme.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _searchController,
                      decoration: const InputDecoration(
                        hintText: 'Search applicant, email or application no.',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: safeDropdownValue(_statusFilter, [
                              null,
                              ...AdmissionService.statusLabels.keys,
                            ]),
                            decoration: const InputDecoration(
                              labelText: 'Status',
                            ),
                            items: [
                              const DropdownMenuItem<String>(
                                child: Text('All statuses'),
                              ),
                              ...AdmissionService.statusLabels.entries.map(
                                (e) => DropdownMenuItem<String>(
                                  value: e.key,
                                  child: Text(e.value),
                                ),
                              ),
                            ],
                            onChanged: (v) => setState(() => _statusFilter = v),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: safeDropdownValue(_courseFilter, [
                              null,
                              ..._scopedCourses.map((c) => c['id'] as String?),
                            ]),
                            decoration: const InputDecoration(
                              labelText: 'Course',
                              hintText: 'Select a course',
                            ),
                            items: [
                              const DropdownMenuItem<String>(
                                child: Text('All courses'),
                              ),
                              ..._scopedCourses.map(
                                (c) => DropdownMenuItem<String>(
                                  value: c['id'] as String,
                                  child: Text(c['name'] as String),
                                ),
                              ),
                            ],
                            onChanged: (v) => setState(() => _courseFilter = v),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${rows.length} application(s)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    if (rows.isEmpty)
                      AppTheme.card(
                        child: const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'No applications match the current filters.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ),
                        ),
                      )
                    else
                      for (final row in rows)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: AppTheme.card(
                            child: InkWell(
                              onTap: () => _showDetails(row),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          row['applicant_name'] as String,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium,
                                        ),
                                      ),
                                      AppTheme.statusChip(
                                        AdmissionService
                                                .statusLabels[row['status']
                                                    as String? ??
                                                'applied'] ??
                                            'Submitted',
                                        _statusColor(
                                          row['status'] as String? ?? 'applied',
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${row['application_number'] ?? '—'} • '
                                    '${_courseName(row['course_id'] as String)}',
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    '${row['email']} • Applied '
                                    '${_formatDate(row['applied_at'] as String?)}',
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  if (_canManage)
                                    Row(
                                      children: [
                                        const Spacer(),
                                        TextButton(
                                          onPressed: () => _showDetails(row),
                                          child: const Text('Review'),
                                        ),
                                        TextButton(
                                          onPressed: () => _archive(row),
                                          child: const Text(
                                            'Archive',
                                            style: TextStyle(
                                              color: AppTheme.error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Online admission form / edit form with validation.
class _AdmissionFormDialog extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> courses;
  final bool canEdit;

  const _AdmissionFormDialog({
    required this.existing,
    required this.courses,
    required this.canEdit,
  });

  @override
  State<_AdmissionFormDialog> createState() => _AdmissionFormDialogState();
}

class _AdmissionFormDialogState extends State<_AdmissionFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final TextEditingController _phone;
  late final TextEditingController _guardianName;
  late final TextEditingController _guardianPhone;
  late final TextEditingController _previousSchool;
  late final TextEditingController _previousPercentage;
  String? _courseId;
  List<String> _documents = [];
  String? _photoName;
  bool _saving = false;
  String? _saveError;

  User get _user => AuthService.instance.currentUser!;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?['applicant_name'] as String? ?? '');
    _email = TextEditingController(text: e?['email'] as String? ?? '');
    _phone = TextEditingController(text: e?['phone'] as String? ?? '');
    _guardianName = TextEditingController(
      text: e?['guardian_name'] as String? ?? '',
    );
    _guardianPhone = TextEditingController(
      text: e?['guardian_phone'] as String? ?? '',
    );
    _previousSchool = TextEditingController(
      text: e?['previous_school'] as String? ?? '',
    );
    _previousPercentage = TextEditingController(
      text: e?['previous_percentage']?.toString() ?? '',
    );
    // Guard: an existing course outside the pickable list (e.g. another
    // department for an HOD) must not be the dropdown's initial value.
    final existingCourseId = e?['course_id'] as String?;
    _courseId = widget.courses.any((c) => c['id'] == existingCourseId)
        ? existingCourseId
        : null;
    _documents =
        (e?['documents'] as List?)?.map((d) => d.toString()).toList() ?? [];
    _photoName = e?['photo_url'] as String?;
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _phone.dispose();
    _guardianName.dispose();
    _guardianPhone.dispose();
    _previousSchool.dispose();
    _previousPercentage.dispose();
    super.dispose();
  }

  String? _required(String? v) =>
      v == null || v.trim().isEmpty ? 'Required' : null;

  String? _emailCheck(String? v) {
    if (v == null || v.trim().isEmpty) return 'Required';
    if (!v.contains('@') || !v.contains('.')) return 'Enter a valid email';
    return null;
  }

  Future<void> _pickDocuments() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      withData: false,
    );
    if (result == null) return;
    setState(() {
      _documents = {..._documents, ...result.files.map((f) => f.name)}.toList();
    });
  }

  Future<void> _pickPhoto() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png'],
      withData: false,
    );
    if (result == null) return;
    setState(() => _photoName = result.files.single.name);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_courseId == null) {
      setState(() => _saveError = 'Select a course.');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final service = AdmissionService.instance;
      if (widget.existing == null) {
        await service.submitApplication(
          applicantName: _name.text,
          email: _email.text,
          phone: _phone.text,
          courseId: _courseId!,
          guardianName: _guardianName.text.isEmpty ? null : _guardianName.text,
          guardianPhone: _guardianPhone.text.isEmpty
              ? null
              : _guardianPhone.text,
          previousSchool: _previousSchool.text.isEmpty
              ? null
              : _previousSchool.text,
          previousPercentage: double.tryParse(_previousPercentage.text),
          documents: _documents,
          photoUrl: _photoName,
        );
      } else {
        await service.updateApplication(
          actor: _user,
          application: widget.existing!,
          changes: {
            'applicant_name': _name.text.trim(),
            'email': _email.text.trim().toLowerCase(),
            'phone': _phone.text.trim(),
            'course_id': _courseId,
            'guardian_name': _guardianName.text.trim(),
            'guardian_phone': _guardianPhone.text.trim(),
            'previous_school': _previousSchool.text.trim(),
            'previous_percentage': double.tryParse(_previousPercentage.text),
            'documents': _documents,
            'photo_url': _photoName,
          },
        );
      }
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
      title: Text(isNew ? 'New admission application' : 'Edit application'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Personal information',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: 'Applicant name *',
                ),
                validator: _required,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _email,
                decoration: const InputDecoration(labelText: 'Email *'),
                validator: _emailCheck,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                decoration: const InputDecoration(labelText: 'Phone *'),
                validator: _required,
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 12),
              if (widget.courses.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No courses available for your department — add '
                    'courses first, then submit the application.',
                    style: TextStyle(color: AppTheme.error),
                  ),
                ),
              if (widget.courses.isNotEmpty &&
                  widget.existing != null &&
                  _courseId == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'This application is for a course outside your '
                    'department. Select one of your courses to save, '
                    'or cancel to leave it unchanged.',
                    style: TextStyle(color: AppTheme.error),
                  ),
                ),
              if (widget.courses.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: _courseId,
                  decoration: const InputDecoration(labelText: 'Course *'),
                  hint: const Text('Select a course'),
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
              const SizedBox(height: 16),
              Text(
                'Parent / guardian',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _guardianName,
                decoration: const InputDecoration(labelText: 'Guardian name'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _guardianPhone,
                decoration: const InputDecoration(labelText: 'Guardian phone'),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 16),
              Text(
                'Academic history',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _previousSchool,
                decoration: const InputDecoration(
                  labelText: 'Previous school / college',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _previousPercentage,
                decoration: const InputDecoration(
                  labelText: 'Previous percentage (%)',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Documents & photograph',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _photoName == null
                          ? 'No photograph selected'
                          : 'Photo: $_photoName',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _pickPhoto,
                    icon: const Icon(Icons.photo_outlined),
                    label: const Text('Photo'),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _documents.isEmpty
                          ? 'No documents attached'
                          : '${_documents.length} document(s): ${_documents.join(', ')}',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _pickDocuments,
                    icon: const Icon(Icons.attach_file_outlined),
                    label: const Text('Documents'),
                  ),
                ],
              ),
              const Text(
                'Files are recorded by name in this build; document '
                'storage upload is not wired to a cloud bucket yet.',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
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
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(isNew ? 'Submit application' : 'Save'),
        ),
      ],
    );
  }
}
