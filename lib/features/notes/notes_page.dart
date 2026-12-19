import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/auth_service.dart';
import '../../services/notes_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Notes sharing.
///
/// Upload PDF / DOC / DOCX / PPT / images, organised subject-wise and
/// semester-wise, with search and filtering, download counts and
/// delete. Only faculty and administrators can publish.
class NotesPage extends ConsumerStatefulWidget {
  const NotesPage({super.key});

  @override
  ConsumerState<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends ConsumerState<NotesPage> {
  bool _loading = true;
  String? _error;
  bool _uploading = false;

  List<Map<String, dynamic>> _materials = [];
  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _users = [];
  Student? _myStudent;

  String? _subjectId;
  int? _semesterNumber;
  String _search = '';

  User? get _user => ref.watch(currentUserProvider);
  NotesService get _service => NotesService.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = ref.read(databaseServiceProvider);
      final user = AuthService.instance.currentUser;
      Student? myStudent;
      if (user != null && user.role == AppRole.student) {
        final rows = await db.fetchAll(
          'students',
          equals: {'user_id': user.id},
        );
        if (rows.isNotEmpty) myStudent = Student.fromJson(rows.first);
      } else if (user != null && user.role == AppRole.parent) {
        myStudent = await AuthService.instance.childOfParent(user.id);
      }
      final results = await Future.wait([
        db.fetchAll('study_materials', orderBy: 'created_at', ascending: false),
        db.fetchAll('subjects', orderBy: 'code'),
        db.fetchAll('courses'),
        db.fetchAll('users'),
      ]);
      if (!mounted) return;
      setState(() {
        _materials = results[0];
        _subjects = results[1];
        _courses = results[2];
        _users = results[3];
        _myStudent = myStudent;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load notes. ${friendlyError(e)}';
      });
    }
  }

  String _userName(String? userId) {
    if (userId == null) return '—';
    final row = _users.where((u) => u['id'] == userId).firstOrNull;
    return row?['full_name'] as String? ?? '—';
  }

  String _subjectLabel(String? subjectId) {
    if (subjectId == null) return 'General';
    final row = _subjects.where((s) => s['id'] == subjectId).firstOrNull;
    if (row == null) return 'General';
    return '${row['code']} — ${row['name']}';
  }

  int? _subjectSemester(String? subjectId) {
    if (subjectId == null) return null;
    final row = _subjects.where((s) => s['id'] == subjectId).firstOrNull;
    return row?['semester_number'] as int?;
  }

  /// Upload: principal, administrator, HOD, teacher.
  /// Students view/download only; parents have no access.
  bool get _canPublish {
    final role = _user?.role;
    return role != null && AuthService.canWrite(role, AppModule.notes);
  }

  /// Delete: a staff uploader, or principal/administrator. (HODs and
  /// teachers delete their own uploads; a note left over from a
  /// student/parent account is never deletable by that account.)
  bool _canDelete(Map<String, dynamic> material) {
    final user = _user;
    if (user == null) return false;
    return AuthService.canManageOwnContent(
      user,
      material['uploaded_by'] as String?,
    );
  }

  /// Subjects this user may pick/see: HOD/teacher only their
  /// department's subjects, student/parent only their own course's.
  List<Map<String, dynamic>> get _scopedSubjects {
    final user = _user;
    if (user == null) return const [];
    if (AuthService.canManage(user.role)) return _subjects;
    if (user.role == AppRole.hod || user.role == AppRole.teacher) {
      if (user.departmentId == null) return const [];
      final deptCourseIds = _courses
          .where((c) => c['department_id'] == user.departmentId)
          .map((c) => c['id'])
          .toSet();
      return _subjects
          .where((s) => deptCourseIds.contains(s['course_id']))
          .toList();
    }
    // Student / parent: own course only.
    final courseId = _myStudent?.courseId;
    if (courseId == null) return const [];
    return _subjects.where((s) => s['course_id'] == courseId).toList();
  }

  List<Map<String, dynamic>> get _filteredMaterials {
    var rows = _materials;
    final user = _user;
    if (user != null &&
        (user.role == AppRole.student || user.role == AppRole.parent)) {
      // Own course's subject notes plus general (no-subject) notes.
      final ownSubjectIds = _scopedSubjects.map((s) => s['id']).toSet();
      rows = rows
          .where(
            (m) =>
                m['subject_id'] == null ||
                ownSubjectIds.contains(m['subject_id']),
          )
          .toList();
    }
    if (_subjectId != null) {
      rows = rows.where((m) => m['subject_id'] == _subjectId).toList();
    }
    if (_semesterNumber != null) {
      rows = rows.where((m) {
        return _subjectSemester(m['subject_id'] as String?) == _semesterNumber;
      }).toList();
    }
    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      rows = rows.where((m) {
        final title = (m['title'] as String? ?? '').toLowerCase();
        final file = (m['file_name'] as String? ?? '').toLowerCase();
        final subject = _subjectLabel(m['subject_id'] as String?).toLowerCase();
        return title.contains(q) || file.contains(q) || subject.contains(q);
      }).toList();
    }
    return rows;
  }

  // ------------------------------------------------------------------
  // Actions
  // ------------------------------------------------------------------

  void _showMessage(String message, {bool isError = false}) {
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _uploadNote() async {
    final user = _user;
    if (user == null) return;
    if (!_canPublish) {
      _showMessage(
        'You do not have permission to upload notes.',
        isError: true,
      );
      return;
    }
    final titleController = TextEditingController();
    final descController = TextEditingController();
    String? subjectId;
    final formKey = GlobalKey<FormState>();
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Upload note'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: titleController,
                    decoration: const InputDecoration(labelText: 'Title'),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Enter a title.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: descController,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                    maxLines: 3,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: subjectId,
                    decoration: const InputDecoration(labelText: 'Subject'),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('General (no subject)'),
                      ),
                      ..._scopedSubjects.map(
                        (s) => DropdownMenuItem(
                          value: s['id'] as String,
                          child: Text(_subjectLabel(s['id'] as String)),
                        ),
                      ),
                    ],
                    onChanged: (v) => setDialogState(() => subjectId = v),
                  ),
                  if (_scopedSubjects.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'No subjects found, so this note will be '
                        'uploaded as General.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                  const SizedBox(height: 12),
                  const Text(
                    'Next, pick a file: PDF, DOC, DOCX, PPT or an image.',
                    style: TextStyle(color: AppTheme.textSecondary),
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
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(context).pop(true);
                }
              },
              child: const Text('Pick file'),
            ),
          ],
        ),
      ),
    );
    if (proceed != true) return;
    setState(() => _uploading = true);
    try {
      await _service.uploadNote(
        uploadedBy: user,
        title: titleController.text,
        description: descController.text.isEmpty ? null : descController.text,
        subjectId: subjectId,
      );
      _showMessage('Note uploaded.');
      await _load();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not upload the note. ${friendlyError(e)}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _downloadNote(Map<String, dynamic> material) async {
    final user = _user;
    if (user == null) return;
    if (!AuthService.canAccess(user.role, AppModule.notes)) {
      _showMessage('You do not have access to Notes Sharing.', isError: true);
      return;
    }
    try {
      final saved = await _service.downloadNote(
        downloadedBy: user,
        materialId: material['id'] as String,
      );
      if (saved) {
        _showMessage('Note saved. Download count updated.');
        await _load();
      } else {
        _showMessage(
          'The file is stored on the uploader\'s device and is not '
          'available for download on this device.',
          isError: true,
        );
      }
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not download the note. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _deleteNote(Map<String, dynamic> material) async {
    final user = _user;
    if (user == null) return;
    if (!_canDelete(material)) {
      _showMessage(
        'Only the uploader, Principal or Administrator can delete '
        'this note.',
        isError: true,
      );
      return;
    }
    final ok = await _confirm(
      'Delete note',
      'Delete "${material['title']}"? Outdated notes should be removed, '
          'but this cannot be undone.',
    );
    if (!ok) return;
    try {
      await _service.deleteNote(
        deletedBy: user,
        materialId: material['id'] as String,
      );
      _showMessage('Note deleted.');
      await _load();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not delete the note. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  String _formatDate(String? iso) {
    if (iso == null) return '';
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return '';
    return DateFormat('d MMM yyyy').format(parsed);
  }

  // ------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (user == null) {
      return AppShell(
        title: 'Notes',
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!AuthService.canAccess(user.role, AppModule.notes)) {
      return AppShell(
        title: 'Notes',
        body: Padding(
          padding: AppTheme.pagePadding,
          child: AppTheme.card(
            child: const Text('You do not have access to Notes Sharing.'),
          ),
        ),
      );
    }
    if (lacksDepartment(user)) {
      return const AppShell(title: 'Notes', body: NoDepartmentView());
    }
    return AppShell(
      title: 'Notes',
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh_outlined),
          tooltip: 'Refresh',
          onPressed: _load,
        ),
      ],
      floatingActionButton: _canPublish
          ? FloatingActionButton(
              onPressed: _uploading ? null : _uploadNote,
              tooltip: 'Upload note',
              child: _uploading
                  ? const CircularProgressIndicator()
                  : const Icon(Icons.upload_outlined),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Padding(
              padding: AppTheme.pagePadding,
              child: AppTheme.card(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : Padding(
              padding: AppTheme.pagePadding,
              child: ListView(
                children: [
                  AppTheme.card(
                    child: Column(
                      children: [
                        TextField(
                          decoration: const InputDecoration(
                            labelText: 'Search notes',
                            prefixIcon: Icon(Icons.search),
                          ),
                          onChanged: (v) => setState(() => _search = v),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: safeDropdownValue(_subjectId, [
                                  null,
                                  ..._scopedSubjects.map(
                                    (s) => s['id'] as String?,
                                  ),
                                ]),
                                decoration: const InputDecoration(
                                  labelText: 'Subject',
                                  hintText: 'Select a subject',
                                ),
                                items: [
                                  const DropdownMenuItem(
                                    value: null,
                                    child: Text('All subjects'),
                                  ),
                                  ..._scopedSubjects.map(
                                    (s) => DropdownMenuItem(
                                      value: s['id'] as String,
                                      child: Text(
                                        _subjectLabel(s['id'] as String),
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: (v) =>
                                    setState(() => _subjectId = v),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                initialValue: safeDropdownValue(
                                  _semesterNumber,
                                  [null, 1, 2, 3, 4, 5, 6],
                                ),
                                decoration: const InputDecoration(
                                  labelText: 'Semester',
                                  hintText: 'Select a semester',
                                ),
                                items: [
                                  const DropdownMenuItem(
                                    value: null,
                                    child: Text('All semesters'),
                                  ),
                                  for (var n = 1; n <= 6; n++)
                                    DropdownMenuItem(
                                      value: n,
                                      child: Text('Semester $n'),
                                    ),
                                ],
                                onChanged: (v) =>
                                    setState(() => _semesterNumber = v),
                              ),
                            ),
                          ],
                        ),
                        if (_scopedSubjects.isEmpty)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'No subjects found, so notes cannot be '
                              'filtered by subject yet.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_filteredMaterials.isEmpty)
                    AppTheme.card(
                      child: Text(
                        _materials.isEmpty
                            ? 'No notes have been uploaded yet.'
                            : 'No notes match the current filters.',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                  for (final material in _filteredMaterials)
                    _noteCard(material),
                ],
              ),
            ),
    );
  }

  Widget _noteCard(Map<String, dynamic> material) {
    final downloads = (material['download_count'] as num?)?.toInt() ?? 0;
    final size = (material['file_size_bytes'] as num?)?.toInt() ?? 0;
    final semester = _subjectSemester(material['subject_id'] as String?);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppTheme.card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    material['title'] as String? ?? 'Untitled note',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                AppTheme.statusChip(
                  '$downloads downloads',
                  AppTheme.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _subjectLabel(material['subject_id'] as String?),
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            if (semester != null)
              Text(
                'Semester $semester',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            Text(
              '${material['file_name'] ?? ''} • '
              '${NotesService.formatSize(size)}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            if ((material['description'] as String?)?.isNotEmpty ?? false)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(material['description'] as String),
              ),
            Text(
              'Uploaded by ${_userName(material['uploaded_by'] as String?)} • '
              '${_formatDate(material['created_at'] as String?)}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                OutlinedButton(
                  onPressed: () => _downloadNote(material),
                  child: const Text('Download'),
                ),
                if (_canDelete(material)) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => _deleteNote(material),
                    child: const Text(
                      'Delete',
                      style: TextStyle(color: AppTheme.error),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
