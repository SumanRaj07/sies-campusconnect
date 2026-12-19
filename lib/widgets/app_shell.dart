import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/database_service.dart';

/// One bottom-navigation tab.
class AppTab {
  final String label;
  final IconData icon;
  final String route;
  final AppModule module;

  const AppTab({
    required this.label,
    required this.icon,
    required this.route,
    required this.module,
  });
}

/// The 5 main bottom-nav tabs per role. Feature agents: do not change the
/// tab count; add extra modules to the drawer only.
List<AppTab> mainTabsFor(AppRole role) {
  switch (role) {
    case AppRole.principal:
    case AppRole.administrator:
    case AppRole.hod:
      return const [
        AppTab(
          label: 'Dashboard',
          icon: Icons.dashboard_outlined,
          route: '/',
          module: AppModule.dashboards,
        ),
        AppTab(
          label: 'Students',
          icon: Icons.people_outlined,
          route: '/students',
          module: AppModule.students,
        ),
        AppTab(
          label: 'Attendance',
          icon: Icons.check_circle_outlined,
          route: '/attendance',
          module: AppModule.attendance,
        ),
        AppTab(
          label: 'Notices',
          icon: Icons.campaign_outlined,
          route: '/notices',
          module: AppModule.notices,
        ),
        AppTab(
          label: 'Settings',
          icon: Icons.settings_outlined,
          route: '/settings',
          module: AppModule.dashboards,
        ),
      ];
    case AppRole.teacher:
      return const [
        AppTab(
          label: 'Dashboard',
          icon: Icons.dashboard_outlined,
          route: '/',
          module: AppModule.dashboards,
        ),
        AppTab(
          label: 'Timetable',
          icon: Icons.calendar_month_outlined,
          route: '/timetable',
          module: AppModule.timetable,
        ),
        AppTab(
          label: 'Attendance',
          icon: Icons.check_circle_outlined,
          route: '/attendance',
          module: AppModule.attendance,
        ),
        AppTab(
          label: 'Notices',
          icon: Icons.campaign_outlined,
          route: '/notices',
          module: AppModule.notices,
        ),
        AppTab(
          label: 'Settings',
          icon: Icons.settings_outlined,
          route: '/settings',
          module: AppModule.dashboards,
        ),
      ];
    case AppRole.student:
      return const [
        AppTab(
          label: 'Dashboard',
          icon: Icons.dashboard_outlined,
          route: '/',
          module: AppModule.dashboards,
        ),
        AppTab(
          label: 'Timetable',
          icon: Icons.calendar_month_outlined,
          route: '/timetable',
          module: AppModule.timetable,
        ),
        AppTab(
          label: 'Attendance',
          icon: Icons.check_circle_outlined,
          route: '/attendance',
          module: AppModule.attendance,
        ),
        AppTab(
          label: 'Notices',
          icon: Icons.campaign_outlined,
          route: '/notices',
          module: AppModule.notices,
        ),
        AppTab(
          label: 'Fees',
          icon: Icons.payment_outlined,
          route: '/fees',
          module: AppModule.fees,
        ),
      ];
    case AppRole.parent:
      return const [
        AppTab(
          label: 'Dashboard',
          icon: Icons.dashboard_outlined,
          route: '/',
          module: AppModule.dashboards,
        ),
        AppTab(
          label: 'Attendance',
          icon: Icons.check_circle_outlined,
          route: '/attendance',
          module: AppModule.attendance,
        ),
        AppTab(
          label: 'Fees',
          icon: Icons.payment_outlined,
          route: '/fees',
          module: AppModule.fees,
        ),
        AppTab(
          label: 'Notices',
          icon: Icons.campaign_outlined,
          route: '/notices',
          module: AppModule.notices,
        ),
        AppTab(
          label: 'Settings',
          icon: Icons.settings_outlined,
          route: '/settings',
          module: AppModule.dashboards,
        ),
      ];
  }
}

/// Drawer entry for every module the role may open.
class DrawerEntry {
  final String label;
  final IconData icon;
  final String route;
  final AppModule module;

  const DrawerEntry({
    required this.label,
    required this.icon,
    required this.route,
    required this.module,
  });
}

const List<DrawerEntry> _allDrawerEntries = [
  DrawerEntry(
    label: 'Dashboard',
    icon: Icons.dashboard_outlined,
    route: '/',
    module: AppModule.dashboards,
  ),
  DrawerEntry(
    label: 'Admissions',
    icon: Icons.how_to_reg_outlined,
    route: '/admissions',
    module: AppModule.admissions,
  ),
  DrawerEntry(
    label: 'Students',
    icon: Icons.people_outlined,
    route: '/students',
    module: AppModule.students,
  ),
  DrawerEntry(
    label: 'Faculty',
    icon: Icons.school_outlined,
    route: '/teachers',
    module: AppModule.faculty,
  ),
  DrawerEntry(
    label: 'Attendance',
    icon: Icons.check_circle_outlined,
    route: '/attendance',
    module: AppModule.attendance,
  ),
  DrawerEntry(
    label: 'Timetable',
    icon: Icons.calendar_month_outlined,
    route: '/timetable',
    module: AppModule.timetable,
  ),
  DrawerEntry(
    label: 'Syllabus',
    icon: Icons.menu_book_outlined,
    route: '/syllabus',
    module: AppModule.syllabus,
  ),
  DrawerEntry(
    label: 'Notices',
    icon: Icons.campaign_outlined,
    route: '/notices',
    module: AppModule.notices,
  ),
  DrawerEntry(
    label: 'Notes',
    icon: Icons.note_outlined,
    route: '/notes',
    module: AppModule.notes,
  ),
  DrawerEntry(
    label: 'Feedback',
    icon: Icons.feedback_outlined,
    route: '/feedback',
    module: AppModule.feedback,
  ),
  DrawerEntry(
    label: 'Notifications',
    icon: Icons.notifications_outlined,
    route: '/notifications',
    module: AppModule.notifications,
  ),
  DrawerEntry(
    label: 'Examinations',
    icon: Icons.assignment_outlined,
    route: '/exams',
    module: AppModule.examinations,
  ),
  DrawerEntry(
    label: 'Events',
    icon: Icons.event_outlined,
    route: '/events',
    module: AppModule.events,
  ),
  DrawerEntry(
    label: 'Faculty Logbook',
    icon: Icons.book_outlined,
    route: '/logbook',
    module: AppModule.logbook,
  ),
  DrawerEntry(
    label: 'Fees & Payments',
    icon: Icons.payment_outlined,
    route: '/fees',
    module: AppModule.fees,
  ),
  DrawerEntry(
    label: 'Assignments',
    icon: Icons.task_outlined,
    route: '/assignments',
    module: AppModule.assignments,
  ),
  DrawerEntry(
    label: 'Leave',
    icon: Icons.time_to_leave_outlined,
    route: '/leave',
    module: AppModule.leave,
  ),
  DrawerEntry(
    label: 'Reports',
    icon: Icons.bar_chart_outlined,
    route: '/reports',
    module: AppModule.reports,
  ),
  DrawerEntry(
    label: 'Search',
    icon: Icons.search_outlined,
    route: '/search',
    module: AppModule.dashboards,
  ),
  DrawerEntry(
    label: 'Control Center',
    icon: Icons.admin_panel_settings_outlined,
    route: '/admin',
    module: AppModule.dashboards,
  ),
  DrawerEntry(
    label: 'Settings',
    icon: Icons.settings_outlined,
    route: '/settings',
    module: AppModule.dashboards,
  ),
];

List<DrawerEntry> drawerEntriesFor(AppRole role) {
  return _allDrawerEntries.where((e) {
    // Principal Control Center is principal-only: nobody else (not even
    // the administrator) gets a drawer entry that dead-ends.
    if (e.route == '/admin') return role == AppRole.principal;
    return AuthService.canAccess(role, e.module);
  }).toList();
}

/// "Demo mode" banner shown at the top of every authenticated screen when
/// Supabase is not configured. Never shown in Supabase mode.
class DemoModeBanner extends StatelessWidget {
  const DemoModeBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: AppTheme.secondary,
      child: const Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: AppTheme.textPrimary),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Demo mode — data is stored locally on this device only.',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small sync-state indicator for app bars.
class SyncStatusChip extends StatelessWidget {
  const SyncStatusChip({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DatabaseService.instance,
      builder: (context, _) {
        final status = DatabaseService.instance.syncStatus;
        // Offline (no connection, will retry) is distinct from a sync
        // error; never surface raw error text here.
        final (label, color, tip) = switch (status) {
          SyncStatus.synced => (
            'Synced',
            AppTheme.success,
            'All changes are synced.',
          ),
          SyncStatus.pending => (
            'Pending sync',
            AppTheme.warning,
            'Changes are saved on this device and will sync soon.',
          ),
          SyncStatus.offline => (
            'Offline',
            AppTheme.error,
            'No connection. Changes are saved on this device and will '
                'sync when you are back online.',
          ),
        };
        return Tooltip(message: tip, child: AppTheme.statusChip(label, color));
      },
    );
  }
}

/// Shared scaffold for authenticated pages: app bar, demo-mode banner,
/// bottom navigation (5 main tabs for the role) and a drawer with the
/// remaining modules the role may open.
class AppShell extends StatelessWidget {
  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? floatingActionButton;

  const AppShell({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.floatingActionButton,
  });

  @override
  Widget build(BuildContext context) {
    final auth = AuthService.instance;
    final user = auth.currentUser;
    final role = user?.role ?? AppRole.student;
    final tabs = mainTabsFor(role);
    final location = GoRouterState.of(context).uri.path;
    var currentIndex = tabs.indexWhere((t) => t.route == location);
    if (currentIndex < 0) currentIndex = 0;
    final drawerEntries = drawerEntriesFor(role);

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          const Padding(
            padding: EdgeInsets.only(right: 8),
            child: SyncStatusChip(),
          ),
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: 'Search',
            onPressed: () => context.go('/search'),
          ),
          IconButton(
            icon: const Icon(Icons.notifications_outlined),
            tooltip: 'Notifications',
            onPressed: () => context.go('/notifications'),
          ),
          ...?actions,
        ],
      ),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            DrawerHeader(
              decoration: const BoxDecoration(color: AppTheme.primary),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  const Text(
                    'SIES CampusConnect',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    user?.fullName ?? '',
                    style: const TextStyle(color: AppTheme.textPrimary),
                  ),
                  Text(
                    '${role.label}${user?.departmentId != null ? ' • ${user!.departmentId}' : ''}',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            for (final entry in drawerEntries)
              ListTile(
                leading: Icon(entry.icon),
                title: Text(entry.label),
                selected: location == entry.route,
                onTap: () {
                  Navigator.of(context).pop();
                  context.go(entry.route);
                },
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Log out'),
              onTap: () async {
                Navigator.of(context).pop();
                await AuthService.instance.logout();
              },
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (auth.isDemoMode) const DemoModeBanner(),
          Expanded(child: body),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: currentIndex,
        onTap: (index) => context.go(tabs[index].route),
        items: [
          for (final tab in tabs)
            BottomNavigationBarItem(icon: Icon(tab.icon), label: tab.label),
        ],
      ),
      floatingActionButton: floatingActionButton,
    );
  }
}
