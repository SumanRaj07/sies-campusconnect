import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/notice_service.dart';
import '../../services/student_service.dart';
import '../../services/teacher_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Global search across students, faculty, departments, subjects,
/// courses, notices, examinations, notes and events.
///
/// Tapping a result navigates to that module. Results respect the
/// signed-in role: students and parents only see their own records
/// and public items (notices, events); HOD/teacher results are scoped
/// to their department.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchResult {
  final String type;
  final String title;
  final String subtitle;
  final String route;
  final DateTime? createdAt;

  const _SearchResult({
    required this.type,
    required this.title,
    required this.subtitle,
    required this.route,
    this.createdAt,
  });
}

class _SearchPageState extends State<SearchPage> {
  final _searchController = TextEditingController();
  String _query = '';
  String _typeFilter = 'all';
  String _sort = 'relevance';
  bool _loading = true;
  String? _error;

  List<_SearchResult> _allResults = [];

  User get _user => AuthService.instance.currentUser!;

  static const Map<String, String> _typeLabels = {
    'all': 'All',
    'student': 'Students',
    'teacher': 'Faculty',
    'department': 'Departments',
    'subject': 'Subjects',
    'course': 'Courses',
    'notice': 'Notices',
    'examination': 'Examinations',
    'note': 'Notes',
    'event': 'Events',
  };

  static const Map<String, IconData> _typeIcons = {
    'student': Icons.person_outlined,
    'teacher': Icons.school_outlined,
    'department': Icons.account_balance_outlined,
    'subject': Icons.menu_book_outlined,
    'course': Icons.class_outlined,
    'notice': Icons.campaign_outlined,
    'examination': Icons.assignment_outlined,
    'note': Icons.note_outlined,
    'event': Icons.event_outlined,
  };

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
      final role = _user.role;
      final deptId = AuthService.isDepartmentScoped(role)
          ? _user.departmentId
          : null;

      final results = <_SearchResult>[];
      String? ownCourseId;
      String? ownDivisionId;

      // Students (own record only for student/parent roles).
      if (AuthService.canAccess(role, AppModule.students) ||
          role == AppRole.student ||
          role == AppRole.parent) {
        final students = await StudentService.instance.listStudents(
          departmentId: deptId,
        );
        var scoped = students;
        if (role == AppRole.student) {
          scoped = students.where((s) => s['user_id'] == _user.id).toList();
        } else if (role == AppRole.parent) {
          final child = await AuthService.instance.childOfParent(_user.id);
          scoped = child == null
              ? []
              : students.where((s) => s['id'] == child.id).toList();
        }
        if ((role == AppRole.student || role == AppRole.parent) &&
            scoped.isNotEmpty) {
          ownCourseId = scoped.first['course_id'] as String?;
          ownDivisionId = scoped.first['division_id'] as String?;
        }
        for (final s in scoped) {
          results.add(
            _SearchResult(
              type: 'student',
              title: s['full_name'] as String? ?? 'Unknown',
              subtitle: 'Roll ${s['roll_number']} • Student',
              // Student/parent are denied the Students module; their
              // own/child record lives on the dashboard.
              route: AuthService.canAccess(role, AppModule.students)
                  ? '/students'
                  : '/',
              createdAt: _parseDate(s['created_at'] as String?),
            ),
          );
        }
      }

      // Faculty.
      if (AuthService.canAccess(role, AppModule.faculty)) {
        final teachers = await TeacherService.instance.listTeachers(
          departmentId: deptId,
        );
        for (final t in teachers) {
          results.add(
            _SearchResult(
              type: 'teacher',
              title: t['full_name'] as String? ?? 'Unknown',
              subtitle:
                  '${t['employee_id']} • ${t['designation'] ?? 'Faculty'}',
              route: '/teachers',
              createdAt: _parseDate(t['created_at'] as String?),
            ),
          );
        }
      }

      final courses = await db.fetchAll('courses');
      final ownDepartmentId = ownCourseId == null
          ? null
          : courses
                .where((c) => c['id'] == ownCourseId)
                .map((c) => c['department_id'] as String?)
                .firstOrNull;
      final departments = await db.fetchAll('departments');
      for (final d in departments) {
        if (deptId != null && d['id'] != deptId) continue;
        // Students/parents only see their own/child's department.
        if ((role == AppRole.student || role == AppRole.parent) &&
            d['id'] != ownDepartmentId) {
          continue;
        }
        results.add(
          _SearchResult(
            type: 'department',
            title: d['name'] as String,
            subtitle: 'Department • ${d['code']}',
            // The control center is principal-only; everyone else
            // lands on their dashboard instead of a lock screen.
            route: role == AppRole.principal ? '/admin' : '/',
            createdAt: _parseDate(d['created_at'] as String?),
          ),
        );
      }

      for (final c in courses) {
        if (deptId != null && c['department_id'] != deptId) continue;
        if ((role == AppRole.student || role == AppRole.parent) &&
            c['id'] != ownCourseId) {
          continue;
        }
        results.add(
          _SearchResult(
            type: 'course',
            title: c['name'] as String,
            subtitle: 'Course • ${c['code']} • ${c['duration_years']} years',
            route: role == AppRole.principal
                ? '/admin'
                : AuthService.canAccess(role, AppModule.syllabus)
                ? '/syllabus'
                : '/',
            createdAt: _parseDate(c['created_at'] as String?),
          ),
        );
      }

      final subjects = await db.fetchAll('subjects');
      for (final s in subjects) {
        // Parents are denied the syllabus module.
        if (!AuthService.canAccess(role, AppModule.syllabus)) break;
        if (role == AppRole.student && s['course_id'] != ownCourseId) {
          continue;
        }
        if (deptId != null) {
          final course = courses
              .where((c) => c['id'] == s['course_id'])
              .toList();
          if (course.isEmpty || course.first['department_id'] != deptId) {
            continue;
          }
        }
        results.add(
          _SearchResult(
            type: 'subject',
            title: s['name'] as String,
            subtitle:
                'Subject • ${s['code']} • Semester ${s['semester_number']}',
            route: '/syllabus',
            createdAt: _parseDate(s['created_at'] as String?),
          ),
        );
      }

      // Notices are audience-filtered, exactly like the notice board.
      Student? ownStudent;
      if (role == AppRole.student) {
        final rows = await db.fetchAll(
          'students',
          equals: {'user_id': _user.id},
        );
        if (rows.isNotEmpty) ownStudent = Student.fromJson(rows.first);
      } else if (role == AppRole.parent) {
        ownStudent = await AuthService.instance.childOfParent(_user.id);
      }
      final notices = AuthService.canAccess(role, AppModule.notices)
          ? await NoticeService.instance.noticesForUser(
              _user,
              student: ownStudent,
            )
          : <Map<String, dynamic>>[];
      for (final n in notices) {
        results.add(
          _SearchResult(
            type: 'notice',
            title: n['title'] as String,
            subtitle: 'Notice • ${n['category']}',
            route: '/notices',
            createdAt: _parseDate(n['published_at'] as String?),
          ),
        );
      }

      if (AuthService.canAccess(role, AppModule.examinations)) {
        final exams = await db.fetchAll('examinations');
        Set<String>? scopedDivisionIds;
        if (role == AppRole.student || role == AppRole.parent) {
          scopedDivisionIds = ownDivisionId == null ? {} : {ownDivisionId};
        } else if (deptId != null) {
          final deptCourseIds = courses
              .where((c) => c['department_id'] == deptId)
              .map((c) => c['id'] as String)
              .toSet();
          final divisions = await db.fetchAll('divisions');
          scopedDivisionIds = divisions
              .where((d) => deptCourseIds.contains(d['course_id']))
              .map((d) => d['id'] as String)
              .toSet();
        }
        for (final e in exams) {
          if (scopedDivisionIds != null &&
              !scopedDivisionIds.contains(e['division_id'])) {
            continue;
          }
          results.add(
            _SearchResult(
              type: 'examination',
              title: e['title'] as String,
              subtitle: 'Examination • ${e['exam_type']}',
              route: '/exams',
              createdAt: _parseDate(e['created_at'] as String?),
            ),
          );
        }
      }

      if (AuthService.canAccess(role, AppModule.notes)) {
        final notes = await db.fetchAll('study_materials');
        final subjectCourse = {
          for (final sub in subjects)
            sub['id'] as String: sub['course_id'] as String?,
        };
        final courseDept = {
          for (final c in courses)
            c['id'] as String: c['department_id'] as String?,
        };
        for (final n in notes) {
          final courseId = subjectCourse[n['subject_id']];
          if (deptId != null &&
              n['subject_id'] != null &&
              courseDept[courseId] != deptId) {
            continue;
          }
          // Own course's notes plus general (no-subject) notes.
          if (role == AppRole.student &&
              n['subject_id'] != null &&
              courseId != ownCourseId) {
            continue;
          }
          results.add(
            _SearchResult(
              type: 'note',
              title: n['title'] as String,
              subtitle:
                  'Study note${n['file_name'] != null ? ' • ${n['file_name']}' : ''}',
              route: '/notes',
              createdAt: _parseDate(n['created_at'] as String?),
            ),
          );
        }
      }

      // Parents are denied the events module.
      final events = AuthService.canAccess(role, AppModule.events)
          ? await db.fetchAll('events')
          : <Map<String, dynamic>>[];
      for (final e in events) {
        // Draft (unpublished) events are only for event managers.
        if (e['is_published'] != true &&
            !AuthService.canWrite(role, AppModule.events)) {
          continue;
        }
        results.add(
          _SearchResult(
            type: 'event',
            title: e['title'] as String,
            subtitle:
                'Event • ${e['event_type']}${e['venue'] != null ? ' • ${e['venue']}' : ''}',
            route: '/events',
            createdAt: _parseDate(e['starts_at'] as String?),
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _allResults = results;
        _loading = false;
        if (_typeFilter != 'all' &&
            !results.any((r) => r.type == _typeFilter)) {
          _typeFilter = 'all';
        }
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load search index: ${friendlyError(e)}';
      });
    }
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null) return null;
    return DateTime.tryParse(raw);
  }

  /// Filters + sorts the index for the current query. Pure over the
  /// loaded index — the ranking is also covered by unit tests via
  /// [rankResults].
  List<_SearchResult> get _filtered {
    final q = _query.trim().toLowerCase();
    var rows = _allResults;
    if (_typeFilter != 'all') {
      rows = rows.where((r) => r.type == _typeFilter).toList();
    }
    if (q.isNotEmpty) {
      rows = rows
          .where((r) => '${r.title} ${r.subtitle}'.toLowerCase().contains(q))
          .toList();
    }
    return rankResults(rows, q, _sort);
  }

  /// Ranking + sorting for search results. Pure function.
  static List<_SearchResult> rankResults(
    List<_SearchResult> rows,
    String query,
    String sort,
  ) {
    final sorted = List<_SearchResult>.from(rows);
    switch (sort) {
      case 'name':
        sorted.sort((a, b) => a.title.compareTo(b.title));
      case 'newest':
        sorted.sort(
          (a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
              .compareTo(a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0)),
        );
      case 'relevance':
      default:
        if (query.isEmpty) {
          sorted.sort((a, b) => a.title.compareTo(b.title));
        } else {
          sorted.sort((a, b) {
            final aStarts = a.title.toLowerCase().startsWith(query) ? 0 : 1;
            final bStarts = b.title.toLowerCase().startsWith(query) ? 0 : 1;
            if (aStarts != bStarts) return aStarts.compareTo(bStarts);
            return a.title.compareTo(b.title);
          });
        }
    }
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    if (lacksDepartment(_user)) {
      return const AppShell(title: 'Search', body: NoDepartmentView());
    }
    final rows = _filtered;
    final counts = <String, int>{};
    for (final r in _allResults) {
      counts[r.type] = (counts[r.type] ?? 0) + 1;
    }
    return AppShell(
      title: 'Search',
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
                    TextField(
                      controller: _searchController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'Search…',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final entry in _typeLabels.entries.where(
                            (e) => e.key == 'all' || (counts[e.key] ?? 0) > 0,
                          ))
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(
                                  entry.key == 'all'
                                      ? entry.value
                                      : '${entry.value} (${counts[entry.key] ?? 0})',
                                ),
                                selected: _typeFilter == entry.key,
                                onSelected: (_) =>
                                    setState(() => _typeFilter = entry.key),
                                selectedColor: AppTheme.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(
                          _query.isEmpty
                              ? '${_allResults.length} item(s) indexed'
                              : '${rows.length} result(s) for "$_query"',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Spacer(),
                        DropdownButton<String>(
                          value: _sort,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(
                              value: 'relevance',
                              child: Text('Most relevant'),
                            ),
                            DropdownMenuItem(
                              value: 'name',
                              child: Text('Name A–Z'),
                            ),
                            DropdownMenuItem(
                              value: 'newest',
                              child: Text('Newest first'),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _sort = v ?? 'relevance'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (rows.isEmpty)
                      AppTheme.card(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _query.isEmpty
                                  ? 'Type above to search across the college.'
                                  : 'No results for "$_query". Try a different spelling or a roll number.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      for (final result in rows)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: AppTheme.card(
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                _typeIcons[result.type] ??
                                    Icons.search_outlined,
                              ),
                              title: Text(result.title),
                              subtitle: Text(result.subtitle),
                              trailing: AppTheme.statusChip(
                                _typeLabels[result.type] ?? result.type,
                                AppTheme.textSecondary,
                              ),
                              onTap: () => context.go(result.route),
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
