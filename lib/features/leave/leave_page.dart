import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/leave_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Leave management page.
///
/// * Students and faculty apply for leave (dates, reason, supporting
///   document) and track approval status and history.
/// * Student leave is decided by the HOD of their department.
/// * Faculty leave is reviewed by the HOD first; leaves longer than
///   3 days then go to the Principal for final approval.
/// * Approvers only see requests in their scope.
class LeavePage extends ConsumerStatefulWidget {
  const LeavePage({super.key});

  @override
  ConsumerState<LeavePage> createState() => _LeavePageState();
}

class _LeavePageState extends ConsumerState<LeavePage> {
  final _service = LeaveService.instance;
  final _db = DatabaseService.instance;
  final _searchController = TextEditingController();

  bool _loading = true;
  String? _error;
  String _search = '';
  String _statusFilter = 'All';

  List<Map<String, dynamic>> _leaves = [];
  List<Map<String, dynamic>> _pendingReviews = [];
  Map<String, String> _userNames = {};
  Map<String, int> _counts = {};

  User? get _user => ref.watch(currentUserProvider);

  /// HOD, principal and administrator approve/reject. Teachers and
  /// students must never review leave.
  bool get _canReview {
    final role = _user?.role;
    return role != null && (role == AppRole.hod || AuthService.canManage(role));
  }

  /// Everyone except parents may apply for their own leave. Parents
  /// are view-only (their linked child's leave).
  bool get _canApply {
    final role = _user?.role;
    return role != null &&
        role != AppRole.parent &&
        AuthService.canWrite(role, AppModule.leave);
  }

  bool get _isFaculty =>
      _user?.role == AppRole.teacher || _user?.role == AppRole.hod;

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
      final users = await _db.fetchAll('users');
      final leaves = await _service.leavesFor(user);
      var pendingReviews = _canReview
          ? await _service.pendingReviewsFor(user)
          : <Map<String, dynamic>>[];
      // Never review your own application (HOD included), and an HOD
      // with no department reviews nothing.
      pendingReviews = pendingReviews
          .where((l) => l['applicant_user_id'] != user.id)
          .toList();
      if (lacksDepartment(user)) pendingReviews = [];
      final counts = await _service.countsForApplicant(user.id);
      if (!mounted) return;
      setState(() {
        _leaves = leaves;
        _pendingReviews = pendingReviews;
        _userNames = {
          for (final u in users) u['id'] as String: u['full_name'] as String,
        };
        _counts = counts;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load leave applications: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _filteredLeaves {
    final query = _search.toLowerCase();
    return _leaves.where((l) {
      final type = (l['leave_type'] as String? ?? '').toLowerCase();
      final reason = (l['reason'] as String? ?? '').toLowerCase();
      final applicant = (_userNames[l['applicant_user_id'] as String] ?? '')
          .toLowerCase();
      if (query.isNotEmpty &&
          !type.contains(query) &&
          !reason.contains(query) &&
          !applicant.contains(query)) {
        return false;
      }
      if (_statusFilter == 'All') return true;
      final wanted = switch (_statusFilter) {
        'Accepted' => 'approved',
        'Declined' => 'rejected',
        _ => _statusFilter.toLowerCase(),
      };
      return l['status'] == wanted;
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

  Color _statusColor(String status) {
    return switch (status) {
      'approved' => AppTheme.success,
      'rejected' => AppTheme.error,
      _ => AppTheme.warning,
    };
  }

  String _stageLabel(Map<String, dynamic> leave) {
    final stage = leave['review_stage'] as String? ?? 'hod';
    final status = leave['status'] as String? ?? 'pending';
    if (status != 'pending') return 'Decided';
    return switch (stage) {
      'hod' => 'With HOD for review',
      'principal' => 'With Principal for approval',
      _ => 'Decided',
    };
  }

  String _dateLabel(String? value) {
    if (value == null) return '';
    return DateFormat('d MMM yyyy').format(DateTime.parse(value));
  }

  int _daysOf(Map<String, dynamic> leave) {
    final start = DateTime.parse(leave['start_date'] as String);
    final end = DateTime.parse(leave['end_date'] as String);
    return LeaveService.leaveDays(start, end);
  }

  // ------------------------------------------------------------------
  // Apply for leave
  // ------------------------------------------------------------------

  Future<void> _showApplyDialog() async {
    final user = _user;
    if (user == null || !_canApply) {
      _snack('Parent accounts cannot apply for leave.', isError: true);
      return;
    }
    final reasonController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final types = _isFaculty
        ? LeaveService.facultyLeaveTypes
        : LeaveService.studentLeaveTypes;
    String leaveType = types.first;
    DateTime startDate = DateTime.now().add(const Duration(days: 1));
    DateTime endDate = DateTime.now().add(const Duration(days: 1));
    String? documentName;
    String? documentPath;
    var saving = false;

    Future<DateTime?> pickDate(DateTime initial) async {
      final first = DateTime.now().subtract(const Duration(days: 30));
      final last = DateTime.now().add(const Duration(days: 365));
      return showDatePicker(
        context: context,
        initialDate: clampPickerDate(initial, first, last),
        firstDate: first,
        lastDate: last,
      );
    }

    final applied = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Apply for leave'),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: leaveType,
                    decoration: const InputDecoration(labelText: 'Leave type'),
                    items: [
                      for (final t in types)
                        DropdownMenuItem(value: t, child: Text(t)),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => leaveType = v ?? types.first),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(
                      'From: ${DateFormat('d MMM yyyy').format(startDate)}',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final picked = await pickDate(startDate);
                        if (picked == null) return;
                        setDialogState(() {
                          startDate = picked;
                          if (endDate.isBefore(startDate)) {
                            endDate = startDate;
                          }
                        });
                      },
                      child: const Text('Change'),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(
                      'To: ${DateFormat('d MMM yyyy').format(endDate)}',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final picked = await pickDate(endDate);
                        if (picked == null) return;
                        setDialogState(() => endDate = picked);
                      },
                      child: const Text('Change'),
                    ),
                  ),
                  Text(
                    '${LeaveService.leaveDays(startDate, endDate)} day(s). '
                    '${_isFaculty && LeaveService.requiresPrincipalApproval(LeaveService.leaveDays(startDate, endDate)) ? 'Longer than 3 days — this will need Principal approval after the HOD review.' : ''}',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: reasonController,
                    decoration: const InputDecoration(labelText: 'Reason *'),
                    maxLines: 3,
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'A reason is required.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.attach_file_outlined),
                    title: Text(
                      documentName ?? 'Supporting document (optional)',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final result = await FilePicker.platform.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
                        );
                        if (result == null) return;
                        setDialogState(() {
                          documentName = result.files.first.name;
                          documentPath = result.files.first.path;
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
                      if (endDate.isBefore(startDate)) {
                        _snack(
                          'The end date cannot be before the start date.',
                          isError: true,
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        await _service.applyLeave(
                          applicant: user,
                          leaveType: leaveType,
                          startDate: startDate,
                          endDate: endDate,
                          reason: reasonController.text,
                          documentName: documentName,
                          documentPath: documentPath,
                        );
                        if (context.mounted) Navigator.of(context).pop(true);
                      } on Exception catch (e) {
                        setDialogState(() => saving = false);
                        _snack(
                          'Could not submit the application: ${friendlyError(e)}',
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
                  : const Text('Submit'),
            ),
          ],
        ),
      ),
    );
    if (applied == true) {
      _snack('Leave application submitted.');
      await _load();
    }
  }

  // ------------------------------------------------------------------
  // Review (approvers)
  // ------------------------------------------------------------------

  Future<void> _showReviewDialog(Map<String, dynamic> leave) async {
    final user = _user;
    if (user == null || !_canReview) {
      _snack(
        'Only HOD, principal or administrator can review leave.',
        isError: true,
      );
      return;
    }
    if (leave['applicant_user_id'] == user.id) {
      _snack('You cannot review your own leave application.', isError: true);
      return;
    }
    final noteController = TextEditingController();
    final days = _daysOf(leave);
    final willGoToPrincipal =
        (leave['review_stage'] as String? ?? 'hod') == 'hod' &&
        (leave['applicant_type'] as String?) == 'teacher' &&
        LeaveService.requiresPrincipalApproval(days);
    String decision = 'approved';

    final decided = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Review leave application'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Applicant: ${_userNames[leave['applicant_user_id'] as String] ?? ''}',
                ),
                Text('Type: ${leave['leave_type']} • $days day(s)'),
                Text(
                  '${_dateLabel(leave['start_date'] as String?)} – ${_dateLabel(leave['end_date'] as String?)}',
                ),
                const SizedBox(height: 8),
                Text('Reason: ${leave['reason']}'),
                if (leave['document_name'] != null)
                  Text(
                    'Document: ${leave['document_name']}',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                if (willGoToPrincipal)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Approving here sends this to the Principal for final approval (longer than 3 days).',
                      style: TextStyle(color: AppTheme.warning),
                    ),
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: decision,
                  decoration: const InputDecoration(labelText: 'Decision'),
                  items: const [
                    DropdownMenuItem(value: 'approved', child: Text('Approve')),
                    DropdownMenuItem(value: 'rejected', child: Text('Reject')),
                  ],
                  onChanged: (v) =>
                      setDialogState(() => decision = v ?? 'approved'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: noteController,
                  decoration: const InputDecoration(
                    labelText: 'Review note (optional)',
                  ),
                  maxLines: 3,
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
                try {
                  await _service.reviewLeave(
                    reviewer: user,
                    leave: leave,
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
              child: const Text('Save decision'),
            ),
          ],
        ),
      ),
    );
    if (decided == true) {
      _snack('Decision recorded.');
      await _load();
    }
  }

  // ------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final tabs = <Tab>[
      Tab(text: _canApply ? 'My Leave' : "Child's Leave"),
      if (_canReview) const Tab(text: 'Review'),
    ];
    return AppShell(
      title: 'Leave',
      floatingActionButton: _canApply
          ? FloatingActionButton(
              onPressed: _showApplyDialog,
              tooltip: 'Apply for leave',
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
                        _buildMyLeaveTab(),
                        if (_canReview) _buildReviewTab(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMyLeaveTab() {
    const statusFilters = ['All', 'Pending', 'Accepted', 'Declined'];
    return Padding(
      padding: AppTheme.pagePadding,
      child: Column(
        children: [
          // Counts are the applicant's own; parents (view-only, seeing
          // their child's leave) would see misleading zeroes.
          if (_canApply) ...[
            AppTheme.card(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _CountChip(label: 'Total', value: _counts['total'] ?? 0),
                  _CountChip(label: 'Pending', value: _counts['pending'] ?? 0),
                  _CountChip(
                    label: 'Approved',
                    value: _counts['approved'] ?? 0,
                  ),
                  _CountChip(
                    label: 'Rejected',
                    value: _counts['rejected'] ?? 0,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              hintText: 'Search by type, reason or applicant',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in statusFilters)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f),
                      selected: _statusFilter == f,
                      onSelected: (_) => setState(() => _statusFilter = f),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _filteredLeaves.isEmpty
                ? const Center(
                    child: Text(
                      'No leave applications found.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      itemCount: _filteredLeaves.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final l = _filteredLeaves[index];
                        final status = l['status'] as String? ?? 'pending';
                        final isOwn = l['applicant_user_id'] == _user?.id;
                        return AppTheme.card(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${l['leave_type']} leave • ${_daysOf(l)} day(s)',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ),
                                  AppTheme.statusChip(
                                    status,
                                    _statusColor(status),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${_dateLabel(l['start_date'] as String?)} – ${_dateLabel(l['end_date'] as String?)}',
                                style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              Text(
                                'Applicant: ${_userNames[l['applicant_user_id'] as String] ?? ''}',
                                style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              Text('Reason: ${l['reason']}'),
                              Text(
                                _stageLabel(l),
                                style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              if (l['document_name'] != null)
                                Text(
                                  'Document: ${l['document_name']}',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              if (l['review_note'] != null)
                                Text(
                                  'Review note: ${l['review_note']}',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              if (status == 'pending' &&
                                  isOwn &&
                                  _canApply) ...[
                                const SizedBox(height: 8),
                                OutlinedButton(
                                  onPressed: () async {
                                    if (!_canApply) return;
                                    final confirmed = await _confirm(
                                      'Cancel application?',
                                      'This withdraws your leave application.',
                                    );
                                    if (!confirmed) return;
                                    try {
                                      await _service.cancelLeave(
                                        cancelledBy: _user!,
                                        leave: l,
                                      );
                                      _snack('Application cancelled.');
                                      await _load();
                                    } on Exception catch (e) {
                                      _snack(
                                        'Could not cancel: ${friendlyError(e)}',
                                        isError: true,
                                      );
                                    }
                                  },
                                  child: const Text('Cancel application'),
                                ),
                              ],
                            ],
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

  Widget _buildReviewTab() {
    if (lacksDepartment(_user)) return const NoDepartmentView();
    return Padding(
      padding: AppTheme.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${_pendingReviews.length} request(s) waiting for your review.',
            style: const TextStyle(color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _pendingReviews.isEmpty
                ? const Center(
                    child: Text(
                      'Nothing to review right now.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                : ListView.separated(
                    itemCount: _pendingReviews.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final l = _pendingReviews[index];
                      return AppTheme.card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_userNames[l['applicant_user_id'] as String] ?? ''} • ${l['leave_type']} leave',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              '${_dateLabel(l['start_date'] as String?)} – ${_dateLabel(l['end_date'] as String?)} • ${_daysOf(l)} day(s)',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            Text('Reason: ${l['reason']}'),
                            Text(
                              _stageLabel(l),
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (l['applicant_user_id'] == _user?.id)
                              const Text(
                                'Your own application — reviewed by the '
                                'Principal/Administrator.',
                                style: TextStyle(color: AppTheme.textSecondary),
                              )
                            else
                              Row(
                                children: [
                                  ElevatedButton(
                                    onPressed: () => _showReviewDialog(l),
                                    child: const Text('Review'),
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
}

class _CountChip extends StatelessWidget {
  final String label;
  final int value;

  const _CountChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('$value', style: Theme.of(context).textTheme.headlineMedium),
        Text(label, style: const TextStyle(color: AppTheme.textSecondary)),
      ],
    );
  }
}
