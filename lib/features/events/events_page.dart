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
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/event_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Events page: college events, publishing as notices, participant
/// registration, attendance, photos and participation certificates.
class EventsPage extends ConsumerStatefulWidget {
  const EventsPage({super.key});

  @override
  ConsumerState<EventsPage> createState() => _EventsPageState();
}

class _EventsPageState extends ConsumerState<EventsPage> {
  final _service = EventService.instance;
  final _db = DatabaseService.instance;
  final _searchController = TextEditingController();

  bool _loading = true;
  String? _error;
  String _search = '';
  String _filter = 'All';

  List<Map<String, dynamic>> _events = [];
  List<Map<String, dynamic>> _users = [];
  Map<String, String> _userNames = {};
  Map<String, bool> _myRegistered = {};
  Map<String, Map<String, int>> _counts = {};

  User? get _user => ref.watch(currentUserProvider);

  bool get _isStaff {
    final role = _user?.role;
    return role != null && AuthService.isStaff(role);
  }

  /// Principal / Administrator / HOD create, edit and delete events;
  /// teacher and student are view-only (registering to attend is
  /// participation, not event management); parent has no access.
  bool get _canWrite {
    final role = _user?.role;
    return role != null && AuthService.canWrite(role, AppModule.events);
  }

  bool get _canAccess {
    final role = _user?.role;
    return role != null && AuthService.canAccess(role, AppModule.events);
  }

  /// Defence in depth: write handlers re-check permission even though
  /// their buttons are already hidden for read-only roles.
  bool _guardWrite() {
    if (_canWrite) return true;
    _snack('You do not have permission to change events.', isError: true);
    return false;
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
    if (!_canAccess) {
      // Parent (events module denied): load nothing.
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
      final user = _user;
      if (user == null) throw StateError('Not signed in.');
      var events = await _service.eventsFor(user);
      // Drafts are only for roles that manage events (principal /
      // administrator / HOD); teacher and student see published only.
      if (!_canWrite) {
        events = events.where((e) => e['is_published'] == true).toList();
      }
      final users = await _db.fetchAll('users');
      final myRegistered = <String, bool>{};
      final counts = <String, Map<String, int>>{};
      for (final e in events) {
        final id = e['id'] as String;
        myRegistered[id] = await _service.myRegistration(id, user.id) != null;
        if (_isStaff) counts[id] = await _service.countsFor(id);
      }
      if (!mounted) return;
      setState(() {
        _events = events;
        _users = users;
        _userNames = {
          for (final u in users) u['id'] as String: u['full_name'] as String,
        };
        _myRegistered = myRegistered;
        _counts = counts;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load events: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final query = _search.toLowerCase();
    final now = DateTime.now();
    return _events.where((e) {
      final title = (e['title'] as String? ?? '').toLowerCase();
      final venue = (e['venue'] as String? ?? '').toLowerCase();
      if (query.isNotEmpty &&
          !title.contains(query) &&
          !venue.contains(query)) {
        return false;
      }
      final starts =
          DateTime.tryParse(e['starts_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      switch (_filter) {
        case 'Upcoming':
          return starts.isAfter(now);
        case 'Past':
          return starts.isBefore(now);
        case 'Registered':
          return _myRegistered[e['id'] as String] == true;
        case 'Drafts':
          return e['is_published'] != true;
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

  String _formatDateTime(String? raw) {
    final parsed = DateTime.tryParse(raw ?? '');
    return parsed == null
        ? 'Date to be announced'
        : DateFormat('d MMM yyyy, h:mm a').format(parsed);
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

  /// Only principal / administrator / HOD manage an event (publish,
  /// attendance, photos, delete). Being organiser/coordinator does not
  /// grant a teacher or student write access.
  bool _canManageEvent(Map<String, dynamic> _) => _canWrite;

  // ------------------------------------------------------------------
  // Create event
  // ------------------------------------------------------------------

  Future<void> _showCreateDialog() async {
    if (!_guardWrite()) return;
    final user = _user;
    if (user == null) return;
    // Coordinator must be a staff member, not any user row.
    final coordinators = _users.where((u) {
      final role = AppRole.fromString(u['role'] as String? ?? '');
      if (!AuthService.isStaff(role)) return false;
      // HOD picks a coordinator from their own department.
      if (user.role == AppRole.hod && u['department_id'] != user.departmentId) {
        return false;
      }
      return true;
    }).toList();
    final titleController = TextEditingController();
    final descController = TextEditingController();
    final venueController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    String eventType = 'cultural';
    String? coordinatorId = coordinators.any((u) => u['id'] == user.id)
        ? user.id
        : (coordinators.isEmpty ? null : coordinators.first['id'] as String);
    String? formError;
    DateTime startsAt = DateTime.now().add(const Duration(days: 7));
    DateTime endsAt = DateTime.now().add(const Duration(days: 7, hours: 3));
    var publishNow = true;
    var saving = false;

    Future<DateTime?> pickDateTime(DateTime initial) async {
      final first = DateTime.now();
      final last = first.add(const Duration(days: 365));
      final date = await showDatePicker(
        context: context,
        initialDate: clampPickerDate(initial, first, last),
        firstDate: first,
        lastDate: last,
      );
      if (date == null) return null;
      if (!mounted) return null;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(initial),
      );
      return DateTime(
        date.year,
        date.month,
        date.day,
        time?.hour ?? 9,
        time?.minute ?? 0,
      );
    }

    final created = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('New event'),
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
                  DropdownButtonFormField<String>(
                    initialValue: eventType,
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: const [
                      DropdownMenuItem(
                        value: 'cultural',
                        child: Text('Cultural'),
                      ),
                      DropdownMenuItem(
                        value: 'academic',
                        child: Text('Academic'),
                      ),
                      DropdownMenuItem(value: 'sports', child: Text('Sports')),
                      DropdownMenuItem(
                        value: 'workshop',
                        child: Text('Workshop'),
                      ),
                      DropdownMenuItem(value: 'other', child: Text('Other')),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => eventType = v ?? 'cultural'),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: venueController,
                    decoration: const InputDecoration(labelText: 'Venue'),
                  ),
                  const SizedBox(height: 12),
                  if (coordinators.isEmpty)
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'No staff available as coordinator — '
                        'add faculty first.',
                        style: TextStyle(color: AppTheme.error),
                      ),
                    )
                  else
                    DropdownButtonFormField<String>(
                      initialValue: coordinatorId,
                      decoration: const InputDecoration(
                        labelText: 'Coordinator',
                        hintText: 'Select a coordinator',
                      ),
                      items: [
                        for (final u in coordinators)
                          DropdownMenuItem(
                            value: u['id'] as String,
                            child: Text(u['full_name'] as String),
                          ),
                      ],
                      onChanged: (v) => setDialogState(() => coordinatorId = v),
                    ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(
                      'Starts: ${DateFormat('d MMM yyyy, h:mm a').format(startsAt)}',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final picked = await pickDateTime(startsAt);
                        if (picked != null) {
                          setDialogState(() => startsAt = picked);
                        }
                      },
                      child: const Text('Change'),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(
                      'Ends: ${DateFormat('d MMM yyyy, h:mm a').format(endsAt)}',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final picked = await pickDateTime(endsAt);
                        if (picked != null) {
                          setDialogState(() => endsAt = picked);
                        }
                      },
                      child: const Text('Change'),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Publish now'),
                    subtitle: const Text(
                      'Published events appear on the notice board.',
                    ),
                    value: publishNow,
                    onChanged: (v) => setDialogState(() => publishNow = v),
                  ),
                  if (formError != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        formError!,
                        style: const TextStyle(color: AppTheme.error),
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
                      if (!_canWrite) {
                        setDialogState(
                          () => formError =
                              'You do not have permission to create events.',
                        );
                        return;
                      }
                      if (!endsAt.isAfter(startsAt)) {
                        setDialogState(
                          () => formError =
                              'End time must be after the start time.',
                        );
                        return;
                      }
                      setDialogState(() {
                        saving = true;
                        formError = null;
                      });
                      try {
                        await _service.createEvent(
                          createdBy: user,
                          title: titleController.text,
                          description: descController.text,
                          eventType: eventType,
                          venue: venueController.text.isEmpty
                              ? null
                              : venueController.text,
                          startsAt: startsAt,
                          endsAt: endsAt,
                          coordinatorUserId: coordinatorId,
                          publishNow: publishNow,
                        );
                        if (context.mounted) Navigator.of(context).pop(true);
                      } on Exception catch (e) {
                        setDialogState(() => saving = false);
                        _snack(
                          'Could not create the event: ${friendlyError(e)}',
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
      _snack('Event created.');
      await _load();
    }
  }

  // ------------------------------------------------------------------
  // Event detail
  // ------------------------------------------------------------------

  Future<void> _showDetail(Map<String, dynamic> event) async {
    final user = _user;
    if (user == null) return;
    final eventId = event['id'] as String;
    final canManage = _canManageEvent(event);
    List<Map<String, dynamic>> registrations = [];
    List<Map<String, dynamic>> attendance = [];
    Map<String, dynamic>? myAttendance;
    try {
      registrations = await _service.registrationsFor(eventId);
      attendance = await _service.attendanceFor(eventId);
      myAttendance = await _service.myAttendance(eventId, user.id);
    } on Exception catch (e) {
      _snack('Could not load participants: ${friendlyError(e)}', isError: true);
    }
    final attendanceByUser = {
      for (final a in attendance) a['user_id'] as String: a['status'] as String,
    };
    final isRegistered = _myRegistered[eventId] == true;
    final photos = List<String>.from(
      (event['photo_names'] as List?)?.cast<String>() ?? [],
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(event['title'] as String? ?? 'Event'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${event['event_type']} • ${event['venue'] ?? 'Venue to be announced'}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              Text(
                '${_formatDateTime(event['starts_at'] as String?)}'
                '${event['ends_at'] == null ? '' : ' – ${_formatDateTime(event['ends_at'] as String?)}'}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              Text(
                'Coordinator: ${_userNames[event['coordinator_user_id'] as String?] ?? '—'}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 8),
              Text(event['description'] as String? ?? ''),
              const SizedBox(height: 16),
              if (photos.isNotEmpty) ...[
                Text(
                  'Photos (${photos.length})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                for (final p in photos)
                  Text(
                    '• $p',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                const SizedBox(height: 12),
              ],
              Text(
                'Participants (${registrations.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (registrations.isEmpty)
                const Text(
                  'No registrations yet.',
                  style: TextStyle(color: AppTheme.textSecondary),
                )
              else
                for (final r in registrations)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_userNames[r['user_id'] as String] ?? ''),
                    subtitle: Text(
                      // Attendance status is for managers and the
                      // participant themselves only.
                      canManage || r['user_id'] == user.id
                          ? (attendanceByUser[r['user_id'] as String] ??
                                'Attendance not marked')
                          : 'Registered',
                    ),
                    trailing: canManage
                        ? TextButton(
                            onPressed: () async {
                              if (!_guardWrite()) return;
                              final current =
                                  attendanceByUser[r['user_id'] as String];
                              try {
                                await _service.markAttendance(
                                  markedBy: user,
                                  eventId: eventId,
                                  userId: r['user_id'] as String,
                                  status: current == 'present'
                                      ? 'absent'
                                      : 'present',
                                );
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                                _snack('Attendance updated.');
                                await _load();
                                await _showDetail(event);
                              } on Exception catch (e) {
                                _snack(
                                  'Could not mark attendance: ${friendlyError(e)}',
                                  isError: true,
                                );
                              }
                            },
                            child: Text(
                              attendanceByUser[r['user_id'] as String] ==
                                      'present'
                                  ? 'Mark absent'
                                  : 'Mark present',
                            ),
                          )
                        : null,
                  ),
            ],
          ),
        ),
        actions: [
          if (event['is_published'] != true && canManage)
            TextButton(
              onPressed: () async {
                if (!_guardWrite()) return;
                Navigator.of(context).pop();
                try {
                  await _service.publishEvent(event: event, publishedBy: user);
                  _snack('Event published to the notice board.');
                  await _load();
                } on Exception catch (e) {
                  _snack(
                    'Could not publish: ${friendlyError(e)}',
                    isError: true,
                  );
                }
              },
              child: const Text('Publish'),
            ),
          if (canManage)
            TextButton(
              onPressed: () async {
                if (!_guardWrite()) return;
                Navigator.of(context).pop();
                await _showAddPhotoDialog(event);
              },
              child: const Text('Add photo'),
            ),
          if (canManage)
            TextButton(
              onPressed: () async {
                if (!_guardWrite()) return;
                Navigator.of(context).pop();
                final csv = EventService.participationReportCsv(
                  event: event,
                  registrations: registrations,
                  attendance: attendance,
                  userNames: _userNames,
                );
                await _saveTextFile(
                  'event-participation-${event['id']}.csv',
                  csv,
                );
              },
              child: const Text('Participation report (CSV)'),
            ),
          if (myAttendance != null && myAttendance['status'] == 'present')
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                _showCertificateDialog(event);
              },
              child: const Text('My certificate'),
            ),
          if (canManage)
            TextButton(
              onPressed: () async {
                if (!_guardWrite()) return;
                final confirmed = await _confirm(
                  'Delete event?',
                  'This deletes the event, its registrations and attendance records. This cannot be undone.',
                );
                if (!confirmed) return;
                if (!context.mounted) return;
                Navigator.of(context).pop();
                try {
                  await _service.deleteEvent(event, user);
                  _snack('Event deleted.');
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
          if (isRegistered && _canAccess)
            TextButton(
              onPressed: () async {
                Navigator.of(context).pop();
                try {
                  await _service.unregister(event: event, user: user);
                  _snack('Registration cancelled.');
                  await _load();
                } on Exception catch (e) {
                  _snack(
                    'Could not cancel: ${friendlyError(e)}',
                    isError: true,
                  );
                }
              },
              child: const Text('Cancel registration'),
            )
          else if (_canAccess)
            ElevatedButton(
              onPressed: () async {
                Navigator.of(context).pop();
                try {
                  await _service.register(event: event, user: user);
                  _snack('Registered for the event.');
                  await _load();
                } on Exception catch (e) {
                  _snack(
                    'Could not register: ${friendlyError(e)}',
                    isError: true,
                  );
                }
              },
              child: const Text('Register'),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddPhotoDialog(Map<String, dynamic> event) async {
    if (!_guardWrite()) return;
    final user = _user;
    if (user == null) return;
    final result = await FilePicker.platform.pickFiles(type: FileType.image);
    if (result == null) return;
    try {
      await _service.addPhoto(
        addedBy: user,
        event: event,
        photoName: result.files.first.name,
      );
      _snack('Photo added to the event.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not add the photo: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _showCertificateDialog(Map<String, dynamic> event) async {
    final user = _user;
    if (user == null) return;
    final data = await _service.certificateFor(
      eventId: event['id'] as String,
      userId: user.id,
    );
    if (data == null) {
      _snack(
        'A certificate is available only after attendance is marked present.',
        isError: true,
      );
      return;
    }
    if (!mounted) return;
    final eventRow = data['event'] as Map<String, dynamic>;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  border: Border.all(color: AppTheme.primary, width: 3),
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                ),
                child: Column(
                  children: [
                    const Text(
                      'SIES College of Commerce and Economics',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Certificate of Participation',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text('This certificate is awarded to'),
                    const SizedBox(height: 8),
                    Text(
                      data['participant_name'] as String,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text('for participating in'),
                    const SizedBox(height: 8),
                    Text(
                      eventRow['title'] as String? ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'held on ${DateFormat('d MMMM yyyy').format(DateTime.tryParse(eventRow['starts_at'] as String? ?? '') ?? DateTime.now())}'
                      '${eventRow['venue'] != null ? ' at ${eventRow['venue']}' : ''}.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // HOD manages their department's events; without a department
    // there is no scope to manage (teachers/students still see
    // published college events).
    if (_user?.role == AppRole.hod && lacksDepartment(_user)) {
      return const AppShell(title: 'Events', body: NoDepartmentView());
    }
    if (!_canAccess) {
      return const AppShell(
        title: 'Events',
        body: Center(
          child: Padding(
            padding: AppTheme.pagePadding,
            child: Text(
              'You do not have access to events.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        ),
      );
    }
    final filters = _canWrite
        ? const ['All', 'Upcoming', 'Past', 'Registered', 'Drafts']
        : const ['All', 'Upcoming', 'Past', 'Registered'];
    return AppShell(
      title: 'Events',
      floatingActionButton: _canWrite
          ? FloatingActionButton(
              onPressed: _showCreateDialog,
              tooltip: 'New event',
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
                hintText: 'Search events or venues',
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
                        'No events found.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        itemCount: _filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final e = _filtered[index];
                          final starts =
                              DateTime.tryParse(
                                e['starts_at'] as String? ?? '',
                              ) ??
                              DateTime.fromMillisecondsSinceEpoch(0);
                          final counts = _counts[e['id'] as String];
                          return AppTheme.card(
                            child: InkWell(
                              onTap: () => _showDetail(e),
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
                                        e['is_published'] == true
                                            ? 'Published'
                                            : 'Draft',
                                        e['is_published'] == true
                                            ? AppTheme.success
                                            : AppTheme.warning,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${e['event_type']} • ${e['venue'] ?? 'Venue to be announced'}',
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  Text(
                                    DateFormat('d MMM yyyy, h:mm a')
                                        .format(starts),
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      if (_myRegistered[e['id'] as String] ==
                                          true)
                                        AppTheme.statusChip(
                                          'Registered',
                                          AppTheme.success,
                                        ),
                                      if (counts != null) ...[
                                        if (_myRegistered[e['id'] as String] ==
                                            true)
                                          const SizedBox(width: 8),
                                        Text(
                                          '${counts['registered']} registered • ${counts['attended']} attended',
                                          style: const TextStyle(
                                            color: AppTheme.textSecondary,
                                          ),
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
      ),
    );
  }
}
