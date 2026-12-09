import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'features/admin/admin_page.dart';
import 'features/admissions/admissions_page.dart';
import 'features/assignments/assignments_page.dart';
import 'features/attendance/attendance_page.dart';
import 'features/auth/login_page.dart';
import 'features/auth/unauthorized_page.dart';
import 'features/dashboard/dashboard_page.dart';
import 'features/events/events_page.dart';
import 'features/exams/exams_page.dart';
import 'features/fees/fees_page.dart';
import 'features/feedback/feedback_page.dart';
import 'features/leave/leave_page.dart';
import 'features/logbook/logbook_page.dart';
import 'features/notices/notices_page.dart';
import 'features/notes/notes_page.dart';
import 'features/notifications/notifications_page.dart';
import 'features/reports/reports_page.dart';
import 'features/search/search_page.dart';
import 'features/settings/settings_page.dart';
import 'features/students/students_page.dart';
import 'features/syllabus/syllabus_page.dart';
import 'features/teachers/teachers_page.dart';
import 'features/timetable/timetable_page.dart';
import 'models/models.dart';
import 'services/auth_service.dart';

/// Route table for SIES CampusConnect.
///
/// Rules (enforced in [buildRouter] via redirect):
/// * Unauthenticated users are sent to /login.
/// * A signed-in user visiting /login is sent to / (dashboard).
/// * Every route checks the current role against its [AppModule] and
///   redirects to /unauthorized when the role may not open it.
///
/// Feature agents: DO NOT modify this file. Add new screens under your
/// own feature folder and ask the router owner (Phase 1) to register a
/// route, or use a sub-route of your module route.
class AppRoute {
  final String path;
  final AppModule module;
  final Widget Function() builder;

  const AppRoute({
    required this.path,
    required this.module,
    required this.builder,
  });
}

/// The full route table. Keep in sync with docs/CONTRACTS.md.
final List<AppRoute> appRoutes = [
  AppRoute(
    path: '/',
    module: AppModule.dashboards,
    builder: () => const DashboardPage(),
  ),
  AppRoute(
    path: '/admin',
    module: AppModule.dashboards,
    builder: () => const AdminPage(),
  ),
  AppRoute(
    path: '/admissions',
    module: AppModule.admissions,
    builder: () => const AdmissionsPage(),
  ),
  AppRoute(
    path: '/assignments',
    module: AppModule.assignments,
    builder: () => const AssignmentsPage(),
  ),
  AppRoute(
    path: '/attendance',
    module: AppModule.attendance,
    builder: () => const AttendancePage(),
  ),
  AppRoute(
    path: '/events',
    module: AppModule.events,
    builder: () => const EventsPage(),
  ),
  AppRoute(
    path: '/exams',
    module: AppModule.examinations,
    builder: () => const ExamsPage(),
  ),
  AppRoute(
    path: '/fees',
    module: AppModule.fees,
    builder: () => const FeesPage(),
  ),
  AppRoute(
    path: '/feedback',
    module: AppModule.feedback,
    builder: () => const FeedbackPage(),
  ),
  AppRoute(
    path: '/leave',
    module: AppModule.leave,
    builder: () => const LeavePage(),
  ),
  AppRoute(
    path: '/logbook',
    module: AppModule.logbook,
    builder: () => const LogbookPage(),
  ),
  AppRoute(
    path: '/notices',
    module: AppModule.notices,
    builder: () => const NoticesPage(),
  ),
  AppRoute(
    path: '/notes',
    module: AppModule.notes,
    builder: () => const NotesPage(),
  ),
  AppRoute(
    path: '/notifications',
    module: AppModule.notifications,
    builder: () => const NotificationsPage(),
  ),
  AppRoute(
    path: '/reports',
    module: AppModule.reports,
    builder: () => const ReportsPage(),
  ),
  AppRoute(
    path: '/search',
    module: AppModule.dashboards,
    builder: () => const SearchPage(),
  ),
  AppRoute(
    path: '/settings',
    module: AppModule.dashboards,
    builder: () => const SettingsPage(),
  ),
  AppRoute(
    path: '/students',
    module: AppModule.students,
    builder: () => const StudentsPage(),
  ),
  AppRoute(
    path: '/syllabus',
    module: AppModule.syllabus,
    builder: () => const SyllabusPage(),
  ),
  AppRoute(
    path: '/teachers',
    module: AppModule.faculty,
    builder: () => const TeachersPage(),
  ),
  AppRoute(
    path: '/timetable',
    module: AppModule.timetable,
    builder: () => const TimetablePage(),
  ),
];

/// /admin (Principal Control Center) is principal + administrator only.
/// It is registered with the dashboards module above; this extra guard
/// keeps teachers/HODs out even though dashboards are otherwise open.
bool _mayOpenAdmin(AppRole role) {
  return role == AppRole.principal || role == AppRole.administrator;
}

GoRouter buildRouter() {
  return GoRouter(
    initialLocation: '/login',
    refreshListenable: AuthService.instance,
    redirect: (context, state) {
      final auth = AuthService.instance;
      final location = state.uri.path;
      final isLogin = location == '/login';
      final isUnauthorized = location == '/unauthorized';

      if (!auth.isLoggedIn) {
        if (isLogin || isUnauthorized) return null;
        return '/login';
      }
      if (isLogin) return '/';

      final user = auth.currentUser!;
      if (isUnauthorized) return null;

      final route = appRoutes.where((r) => r.path == location).firstOrNull;
      if (route == null) return '/';
      if (location == '/admin' && !_mayOpenAdmin(user.role)) {
        return '/unauthorized';
      }
      if (!AuthService.canAccess(user.role, route.module)) {
        return '/unauthorized';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginPage(),
      ),
      GoRoute(
        path: '/unauthorized',
        builder: (context, state) => const UnauthorizedPage(),
      ),
      for (final route in appRoutes)
        GoRoute(
          path: route.path,
          builder: (context, state) => route.builder(),
        ),
    ],
    errorBuilder: (context, state) => const UnauthorizedPage(),
  );
}
