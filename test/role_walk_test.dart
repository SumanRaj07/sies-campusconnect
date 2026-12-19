import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sies_campusconnect/main.dart';
import 'package:sies_campusconnect/models/models.dart';
import 'package:sies_campusconnect/services/auth_service.dart';
import 'package:sies_campusconnect/services/database_service.dart';

/// Runtime role walkthrough.
///
/// This intentionally pumps the real [CampusConnectApp] in demo mode,
/// signs in through the login UI, opens the drawer, visits every route,
/// probes tabs/views/detail cards/popup menus, and prints a structured
/// report. It does not modify lib/ code. Violations are collected so one
/// bad surface does not stop the rest of the walk; each role test then
/// fails with the complete list for that role.

class _RoleSpec {
  final AppRole role;
  final String email;
  const _RoleSpec(this.role, this.email);
  String get label => role.label;
}

class _ModuleSpec {
  final String label;
  final String route;
  final AppModule module;
  const _ModuleSpec(this.label, this.route, this.module);
}

class _Capture {
  final Set<String> texts = <String>{};
  final Set<String> actions = <String>{};
  final Set<String> tabs = <String>{};
  final Set<String> chips = <String>{};
  final Set<String> fabs = <String>{};
  final Set<String> dropdowns = <String>{};
  final Set<String> errors = <String>{};
  final Set<String> emptyStates = <String>{};
  final Set<String> exceptions = <String>{};

  void merge(_Capture other) {
    texts.addAll(other.texts);
    actions.addAll(other.actions);
    tabs.addAll(other.tabs);
    chips.addAll(other.chips);
    fabs.addAll(other.fabs);
    dropdowns.addAll(other.dropdowns);
    errors.addAll(other.errors);
    emptyStates.addAll(other.emptyStates);
    exceptions.addAll(other.exceptions);
  }

  bool get unauthorized => texts.any(
    (t) =>
        t == 'Not allowed' ||
        t.contains('You do not have access') ||
        t.contains('not available for parent accounts') ||
        t.contains('not available for your role'),
  );

  bool get principalOnly => texts.any((t) => t.contains('Principal only'));

  bool hasAction(String needle) {
    final n = needle.toLowerCase();
    return actions.any((a) => a.toLowerCase().contains(n)) ||
        fabs.any((a) => a.toLowerCase().contains(n));
  }

  bool hasExactAction(String label) {
    final n = label.toLowerCase();
    return actions.any((a) {
          final clean = a
              .replaceFirst(RegExp(r'^(FAB|Menu):\s*'), '')
              .replaceAll(' (disabled)', '')
              .toLowerCase();
          return clean == n;
        }) ||
        fabs.any(
          (a) =>
              a
                  .replaceFirst(RegExp(r'^FAB:\s*'), '')
                  .replaceAll(' (disabled)', '')
                  .toLowerCase() ==
              n,
        );
  }
}

const _roles = <_RoleSpec>[
  _RoleSpec(AppRole.principal, 'principal@demo.sies.edu'),
  _RoleSpec(AppRole.administrator, 'admin@demo.sies.edu'),
  _RoleSpec(AppRole.hod, 'hod@demo.sies.edu'),
  _RoleSpec(AppRole.teacher, 'teacher@demo.sies.edu'),
  _RoleSpec(AppRole.student, 'student@demo.sies.edu'),
  _RoleSpec(AppRole.parent, 'parent@demo.sies.edu'),
];

const _modules = <_ModuleSpec>[
  _ModuleSpec('Dashboard', '/', AppModule.dashboards),
  _ModuleSpec('Admissions', '/admissions', AppModule.admissions),
  _ModuleSpec('Students', '/students', AppModule.students),
  _ModuleSpec('Faculty', '/teachers', AppModule.faculty),
  _ModuleSpec('Attendance', '/attendance', AppModule.attendance),
  _ModuleSpec('Timetable', '/timetable', AppModule.timetable),
  _ModuleSpec('Syllabus', '/syllabus', AppModule.syllabus),
  _ModuleSpec('Notices', '/notices', AppModule.notices),
  _ModuleSpec('Notes', '/notes', AppModule.notes),
  _ModuleSpec('Feedback', '/feedback', AppModule.feedback),
  _ModuleSpec('Notifications', '/notifications', AppModule.notifications),
  _ModuleSpec('Examinations', '/exams', AppModule.examinations),
  _ModuleSpec('Events', '/events', AppModule.events),
  _ModuleSpec('Logbook', '/logbook', AppModule.logbook),
  _ModuleSpec('Fees', '/fees', AppModule.fees),
  _ModuleSpec('Assignments', '/assignments', AppModule.assignments),
  _ModuleSpec('Leave', '/leave', AppModule.leave),
  _ModuleSpec('Reports', '/reports', AppModule.reports),
  _ModuleSpec('Admin', '/admin', AppModule.dashboards),
  _ModuleSpec('Search', '/search', AppModule.dashboards),
  _ModuleSpec('Settings', '/settings', AppModule.dashboards),
];

const _knownViews = <String>{
  'Mark',
  'Overview',
  'History',
  'Corrections',
  'My Attendance',
  'Daily',
  'Weekly',
  'Monthly',
  'Fee structures',
  'Student accounts',
  'Payments',
  'My fees',
  'Payment history',
};

const _detailProbeModules = <String>{
  'Admissions',
  'Students',
  'Faculty',
  'Syllabus',
  'Notices',
  'Feedback',
  'Examinations',
  'Events',
  'Assignments',
};

String _clean(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();

void _print(String line) => debugPrint(line, wrapWidth: 1200);

String _join(Iterable<String> values, {int? limit}) {
  final list = values.where((v) => v.isNotEmpty).toList();
  if (list.isEmpty) return '[]';
  final shown = limit == null ? list : list.take(limit).toList();
  final suffix = limit != null && list.length > limit
      ? ', … +${list.length - limit} more'
      : '';
  return '[${shown.join(' | ')}$suffix]';
}

Rect? _rectOf(Element element) {
  final renderObject = element.renderObject;
  if (renderObject is! RenderBox || !renderObject.hasSize) return null;
  return renderObject.localToGlobal(Offset.zero) & renderObject.size;
}

Size _surfaceSize(WidgetTester tester) =>
    tester.view.physicalSize / tester.view.devicePixelRatio;

bool _rectVisible(WidgetTester tester, Rect? rect) {
  if (rect == null || rect.width <= 0 || rect.height <= 0) return false;
  return rect.overlaps(Offset.zero & _surfaceSize(tester));
}

bool _hasAncestor(Element element, bool Function(Widget widget) test) {
  var found = false;
  element.visitAncestorElements((ancestor) {
    if (test(ancestor.widget)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

bool _isShellChrome(Element element) => _hasAncestor(
  element,
  (w) => w is AppBar || w is BottomNavigationBar || w is Drawer,
);

List<Element> _sortedVisibleElements(
  WidgetTester tester,
  Iterable<Element> elements, {
  bool bodyOnly = true,
}) {
  final list = elements.where((element) {
    if (bodyOnly && _isShellChrome(element)) return false;
    return _rectVisible(tester, _rectOf(element));
  }).toList();
  list.sort((a, b) {
    final ar = _rectOf(a)!;
    final br = _rectOf(b)!;
    final byTop = ar.top.compareTo(br.top);
    return byTop != 0 ? byTop : ar.left.compareTo(br.left);
  });
  return list;
}

String _textOfWidget(Widget widget) {
  if (widget is Text) {
    return _clean(widget.data ?? widget.textSpan?.toPlainText() ?? '');
  }
  return '';
}

List<String> _visibleTexts(WidgetTester tester, {bool bodyOnly = true}) {
  final values = <String>[];
  final seen = <String>{};
  for (final element in _sortedVisibleElements(
    tester,
    find.byType(Text).evaluate(),
    bodyOnly: bodyOnly,
  )) {
    final value = _textOfWidget(element.widget);
    if (value.isNotEmpty && seen.add(value)) values.add(value);
  }
  return values;
}

String _descendantText(Element root) {
  final values = <String>[];
  void visit(Element element) {
    final value = _textOfWidget(element.widget);
    if (value.isNotEmpty && !values.contains(value)) values.add(value);
    element.visitChildren(visit);
  }

  root.visitChildren(visit);
  return values.join(' / ');
}

IconData? _descendantIcon(Element root) {
  IconData? found;
  void visit(Element element) {
    if (found != null) return;
    final widget = element.widget;
    if (widget is Icon && widget.icon != null) {
      found = widget.icon;
      return;
    }
    element.visitChildren(visit);
  }

  root.visitChildren(visit);
  return found;
}

String _iconName(IconData? icon) {
  if (icon == null) return 'icon';
  final known = <IconData, String>{
    Icons.add: 'add icon',
    Icons.edit: 'edit icon',
    Icons.edit_outlined: 'edit icon',
    Icons.delete: 'delete icon',
    Icons.delete_outline: 'delete icon',
    Icons.more_vert: 'more icon',
    Icons.more_horiz: 'more icon',
    Icons.search: 'search icon',
    Icons.notifications_outlined: 'notifications icon',
    Icons.refresh: 'refresh icon',
    Icons.download: 'download icon',
    Icons.download_outlined: 'download icon',
    Icons.upload: 'upload icon',
    Icons.upload_outlined: 'upload icon',
    Icons.filter_list: 'filter icon',
    Icons.check: 'check icon',
    Icons.close: 'close icon',
    Icons.calendar_month_outlined: 'calendar icon',
    Icons.attach_file: 'attach icon',
    Icons.attach_file_outlined: 'attach icon',
    Icons.push_pin: 'pin icon',
    Icons.push_pin_outlined: 'pin icon',
    Icons.campaign_outlined: 'announce icon',
    Icons.backup_outlined: 'backup icon',
    Icons.logout: 'logout icon',
  };
  return known[icon] ?? 'icon:${icon.codePoint.toRadixString(16)}';
}

bool _actionDisabled(Widget widget) {
  if (widget is ButtonStyleButton) return widget.onPressed == null;
  if (widget is IconButton) return widget.onPressed == null;
  if (widget is FloatingActionButton) return widget.onPressed == null;
  if (widget is ChoiceChip) return widget.onSelected == null;
  if (widget is FilterChip) return widget.onSelected == null;
  if (widget is ActionChip) return widget.onPressed == null;
  if (widget is InputChip) {
    return widget.onPressed == null && widget.onSelected == null;
  }
  return false;
}

String _actionLabel(Element element) {
  final widget = element.widget;
  final text = _descendantText(element);
  String label;
  if (widget is IconButton) {
    label =
        widget.tooltip ??
        (text.isNotEmpty ? text : _iconName(_descendantIcon(element)));
  } else if (widget is FloatingActionButton) {
    label =
        'FAB: ${widget.tooltip ?? (text.isNotEmpty ? text : _iconName(_descendantIcon(element)))}';
  } else if (widget is PopupMenuButton) {
    label =
        'Menu: ${widget.tooltip ?? (text.isNotEmpty ? text : _iconName(_descendantIcon(element)))}';
  } else {
    label = text.isNotEmpty ? text : _iconName(_descendantIcon(element));
  }
  if (_actionDisabled(widget)) label = '$label (disabled)';
  return _clean(label);
}

bool _isActionWidget(Widget widget) =>
    widget is ButtonStyleButton ||
    widget is IconButton ||
    widget is FloatingActionButton ||
    widget is PopupMenuButton ||
    widget is PopupMenuItem ||
    widget is ChoiceChip ||
    widget is FilterChip ||
    widget is ActionChip ||
    widget is InputChip ||
    widget is SwitchListTile ||
    widget is CheckboxListTile ||
    widget is RadioListTile;

bool _isErrorText(String text) => RegExp(
  r'could not|failed|error|exception|not allowed|do not have access|principal only|unauthorized|invalid|postgrest',
  caseSensitive: false,
).hasMatch(text);

bool _isEmptyText(String text) {
  final lower = text.toLowerCase();
  return lower.startsWith('no ') ||
      lower.startsWith('nothing ') ||
      lower.contains('not available') ||
      lower.contains('no records') ||
      lower.contains('no data');
}

_Capture _capture(WidgetTester tester, {String? exception}) {
  final capture = _Capture();
  if (exception != null && exception.isNotEmpty) {
    capture.exceptions.add(_clean(exception));
  }

  capture.texts.addAll(_visibleTexts(tester));
  for (final text in capture.texts) {
    if (_isErrorText(text)) capture.errors.add(text);
    if (_isEmptyText(text)) capture.emptyStates.add(text);
  }

  final actionElements = _sortedVisibleElements(
    tester,
    find.byWidgetPredicate(_isActionWidget).evaluate(),
  );
  for (final element in actionElements) {
    final label = _actionLabel(element);
    if (label.isEmpty) continue;
    capture.actions.add(label);
    if (element.widget is FloatingActionButton) capture.fabs.add(label);
  }

  for (final element in _sortedVisibleElements(
    tester,
    find.byType(Tab).evaluate(),
  )) {
    final tab = element.widget as Tab;
    final label = _clean(tab.text ?? _descendantText(element));
    if (label.isNotEmpty) capture.tabs.add(label);
  }

  for (final element in _sortedVisibleElements(
    tester,
    find
        .byWidgetPredicate(
          (w) =>
              w is ChoiceChip ||
              w is FilterChip ||
              w is ActionChip ||
              w is InputChip,
        )
        .evaluate(),
  )) {
    final label = _descendantText(element);
    if (label.isNotEmpty) capture.chips.add(label);
  }

  final dropdownElements = _sortedVisibleElements(
    tester,
    find
        .byWidgetPredicate(
          (w) => w is DropdownButtonFormField || w is DropdownButton,
        )
        .evaluate(),
  );
  for (final element in dropdownElements) {
    final dynamic widget = element.widget;
    String label = '';
    int? optionCount;
    try {
      label =
          (widget.decoration?.labelText as String?) ??
          (widget.decoration?.hintText as String?) ??
          '';
    } catch (_) {
      // DropdownButton has no decoration; fall through to visible text.
    }
    try {
      final items = widget.items as List?;
      optionCount = items?.length;
    } catch (_) {
      optionCount = null;
    }
    if (label.isEmpty) label = _descendantText(element);
    if (label.isEmpty) label = 'dropdown';
    capture.dropdowns.add(
      optionCount == null ? label : '$label ($optionCount options)',
    );
  }

  return capture;
}

Future<String?> _settle(WidgetTester tester, {int maxSteps = 45}) async {
  String? exception;
  for (var i = 0; i < maxSteps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    exception ??= tester.takeException()?.toString();
    final loading = find
        .byType(CircularProgressIndicator)
        .evaluate()
        .isNotEmpty;
    if (i >= 5 && !loading) break;
  }
  exception ??= tester.takeException()?.toString();
  return exception;
}

Future<void> _finish(WidgetTester tester) async {
  // Let snackbars and short animations expire so no fake timers leak.
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  }
}

void _setSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1600, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpApp(WidgetTester tester) async {
  _setSurface(tester);
  await tester.pumpWidget(const ProviderScope(child: CampusConnectApp()));
  await _settle(tester);
}

Future<bool> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  int maxSteps = 60,
}) async {
  for (var i = 0; i < maxSteps; i++) {
    if (condition()) return true;
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  }
  return condition();
}

Future<String?> _tapFinder(
  WidgetTester tester,
  Finder finder, {
  bool ensureVisible = true,
}) async {
  if (finder.evaluate().isEmpty) return 'finder not found';
  try {
    if (ensureVisible) {
      await tester.ensureVisible(finder.first);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(finder.first, warnIfMissed: false);
  } catch (e) {
    return e.toString();
  }
  return _settle(tester);
}

Finder _buttonWithText(String text) {
  return find.ancestor(
    of: find.text(text),
    matching: find.byWidgetPredicate(_isActionWidget),
  );
}

Future<String?> _tapActionText(WidgetTester tester, String text) async {
  final candidates = _sortedVisibleElements(
    tester,
    _buttonWithText(text).evaluate(),
  );
  if (candidates.isEmpty) return 'action "$text" not found';
  final rect = _rectOf(candidates.first)!;
  await tester.tapAt(rect.center);
  return _settle(tester);
}

Future<void> _login(WidgetTester tester, _RoleSpec spec) async {
  if (AuthService.instance.isLoggedIn) {
    await AuthService.instance.logout();
    await _settle(tester);
  }
  final onLogin = await _waitFor(
    tester,
    () => find.text('Sign in').evaluate().isNotEmpty,
  );
  expect(
    onLogin,
    isTrue,
    reason: 'Login screen did not appear for ${spec.label}',
  );

  final demoButton = find.ancestor(
    of: find.text(spec.label),
    matching: find.byType(OutlinedButton),
  );
  expect(
    demoButton.evaluate().isNotEmpty,
    isTrue,
    reason: 'Demo account button for ${spec.label} missing',
  );
  await _tapFinder(tester, demoButton);
  await _tapFinder(tester, find.widgetWithText(ElevatedButton, 'Sign in'));
  final loggedIn = await _waitFor(
    tester,
    () => AuthService.instance.currentRole == spec.role,
  );
  expect(
    loggedIn,
    isTrue,
    reason:
        'UI login failed for ${spec.label}; visible texts: ${_visibleTexts(tester, bodyOnly: false)}',
  );
  await _settle(tester);
}

Future<void> _logout(WidgetTester tester) async {
  await AuthService.instance.logout();
  await _settle(tester);
  await _waitFor(tester, () => find.text('Sign in').evaluate().isNotEmpty);
}

String _currentRoute(WidgetTester tester) {
  final scaffolds = find.byType(Scaffold).evaluate();
  if (scaffolds.isEmpty) return '<no scaffold>';
  try {
    return GoRouterState.of(scaffolds.first).uri.path;
  } catch (_) {
    return '<unknown>';
  }
}

Future<String?> _go(WidgetTester tester, String route) async {
  final scaffolds = find.byType(Scaffold).evaluate();
  if (scaffolds.isEmpty) return 'no scaffold for router navigation';
  try {
    GoRouter.of(scaffolds.first).go(route);
  } catch (e) {
    return e.toString();
  }
  return _settle(tester);
}

Future<List<String>> _drawerItems(WidgetTester tester) async {
  final menu = find.byIcon(Icons.menu);
  if (menu.evaluate().isEmpty) return const [];
  await _tapFinder(tester, menu, ensureVisible: false);
  await tester.pump(const Duration(milliseconds: 350));
  await _settle(tester, maxSteps: 12);

  final items = <String>[];
  for (var scroll = 0; scroll < 4; scroll++) {
    final tiles = find
        .descendant(of: find.byType(Drawer), matching: find.byType(ListTile))
        .evaluate();
    for (final element in _sortedVisibleElements(
      tester,
      tiles,
      bodyOnly: false,
    )) {
      final label = _descendantText(element);
      if (label.isNotEmpty && !items.contains(label)) items.add(label);
    }
    final drawerScrollable = find
        .descendant(of: find.byType(Drawer), matching: find.byType(Scrollable))
        .evaluate();
    if (drawerScrollable.isEmpty) break;
    final state = (drawerScrollable.first as StatefulElement).state;
    if (state is! ScrollableState) break;
    final before = state.position.pixels;
    if (before >= state.position.maxScrollExtent - 1) break;
    final rect = _rectOf(drawerScrollable.first);
    if (rect == null) break;
    await tester.dragFrom(rect.center, const Offset(0, -900));
    await _settle(tester, maxSteps: 12);
    if (state.position.pixels <= before + 1) break;
  }

  // Close drawer by tapping the scrim on the right.
  await tester.tapAt(Offset(_surfaceSize(tester).width - 20, 300));
  await tester.pump(const Duration(milliseconds: 350));
  await _settle(tester, maxSteps: 12);
  return items;
}

List<String> _bottomNavItems(WidgetTester tester) {
  final items = <String>[];
  final nav = find.byType(BottomNavigationBar).evaluate();
  if (nav.isEmpty) return items;
  final texts = find
      .descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.byType(Text),
      )
      .evaluate();
  for (final element in _sortedVisibleElements(
    tester,
    texts,
    bodyOnly: false,
  )) {
    final value = _textOfWidget(element.widget);
    if (value.isNotEmpty && !items.contains(value)) items.add(value);
  }
  return items;
}

Future<_Capture> _captureWithScroll(
  WidgetTester tester, {
  int maxScrolls = 3,
}) async {
  final capture = _capture(tester);
  for (var i = 0; i < maxScrolls; i++) {
    final candidates =
        <({Element element, ScrollableState state, Rect rect})>[];
    for (final element in find.byType(Scrollable).evaluate()) {
      if (_isShellChrome(element)) continue;
      final rect = _rectOf(element);
      if (!_rectVisible(tester, rect) || rect!.height < 300) continue;
      if (element is! StatefulElement) continue;
      final state = element.state;
      if (state is! ScrollableState) continue;
      final axis = state.widget.axisDirection;
      if (axis != AxisDirection.down && axis != AxisDirection.up) continue;
      candidates.add((element: element, state: state, rect: rect));
    }
    if (candidates.isEmpty) break;
    candidates.sort(
      (a, b) => (b.rect.width * b.rect.height).compareTo(
        a.rect.width * a.rect.height,
      ),
    );
    final chosen = candidates.first;
    final before = chosen.state.position.pixels;
    if (before >= chosen.state.position.maxScrollExtent - 1) break;
    await tester.dragFrom(
      Offset(chosen.rect.left + 24, chosen.rect.center.dy),
      const Offset(0, -1000),
    );
    final exception = await _settle(tester, maxSteps: 18);
    capture.merge(_capture(tester, exception: exception));
    if (chosen.state.position.pixels <= before + 1) break;
  }
  return capture;
}

Future<void> _dismissOverlay(WidgetTester tester, String moduleRoute) async {
  final hasDialog = find.byType(AlertDialog).evaluate().isNotEmpty;
  final hasSheet = find.byType(BottomSheet).evaluate().isNotEmpty;
  if (hasDialog || hasSheet) {
    for (final label in ['Close', 'Cancel', 'Back']) {
      final finder = find.descendant(
        of: hasDialog ? find.byType(AlertDialog) : find.byType(BottomSheet),
        matching: _buttonWithText(label),
      );
      if (finder.evaluate().isNotEmpty) {
        await _tapFinder(tester, finder);
        break;
      }
    }
    if (find.byType(AlertDialog).evaluate().isNotEmpty ||
        find.byType(BottomSheet).evaluate().isNotEmpty) {
      await tester.tapAt(const Offset(12, 12));
      await _settle(tester, maxSteps: 18);
    }
    if (find.byType(AlertDialog).evaluate().isNotEmpty) {
      final context = tester.element(find.byType(AlertDialog).first);
      Navigator.of(context).pop();
      await _settle(tester, maxSteps: 18);
    }
  }
  if (_currentRoute(tester) != moduleRoute) {
    await _go(tester, moduleRoute);
  }
}

Future<_Capture> _probePopupMenus(WidgetTester tester) async {
  final capture = _Capture();
  final candidates = _sortedVisibleElements(
    tester,
    find.byWidgetPredicate((w) => w is PopupMenuButton).evaluate(),
  ).take(3).toList();
  final centers = candidates.map((e) => _rectOf(e)!.center).toList();
  for (final center in centers) {
    await tester.tapAt(center);
    final exception = await _settle(tester, maxSteps: 18);
    final menuCapture = _capture(tester, exception: exception);
    capture.merge(menuCapture);
    // PopupMenuItem labels are already in actions; make the source clear.
    for (final element
        in find.byWidgetPredicate((w) => w is PopupMenuItem).evaluate()) {
      final label = _descendantText(element);
      if (label.isNotEmpty) capture.actions.add('Menu item: $label');
    }
    await tester.tapAt(const Offset(12, 12));
    await _settle(tester, maxSteps: 18);
  }
  return capture;
}

Future<_Capture> _probeFirstDetail(
  WidgetTester tester,
  _ModuleSpec module,
) async {
  final capture = _Capture();
  if (!_detailProbeModules.contains(module.label)) return capture;
  final size = _surfaceSize(tester);
  final candidates = <Element>[];
  for (final element in find.byType(InkWell).evaluate()) {
    final widget = element.widget as InkWell;
    if (widget.onTap == null || _isShellChrome(element)) continue;
    if (_hasAncestor(
      element,
      (w) =>
          w is ButtonStyleButton ||
          w is IconButton ||
          w is ChoiceChip ||
          w is FilterChip ||
          w is DropdownButtonFormField ||
          w is DropdownButton,
    )) {
      continue;
    }
    final rect = _rectOf(element);
    if (!_rectVisible(tester, rect)) continue;
    if (rect!.width < 320 || rect.height < 55) continue;
    if (rect.top < 130 || rect.bottom > size.height - 90) continue;
    candidates.add(element);
  }
  if (candidates.isEmpty) return capture;
  candidates.sort((a, b) {
    final ar = _rectOf(a)!;
    final br = _rectOf(b)!;
    final byTop = ar.top.compareTo(br.top);
    return byTop != 0 ? byTop : ar.left.compareTo(br.left);
  });
  await tester.tapAt(_rectOf(candidates.first)!.center);
  final exception = await _settle(tester);
  capture.merge(_capture(tester, exception: exception));
  capture.merge(await _captureWithScroll(tester, maxScrolls: 2));
  await _dismissOverlay(tester, module.route);
  return capture;
}

Future<Map<String, _Capture>> _probeTabsAndViews(
  WidgetTester tester,
  _ModuleSpec module,
  _Capture initial,
) async {
  final results = <String, _Capture>{};

  for (final tab in initial.tabs) {
    final finder = find.ancestor(
      of: find.text(tab),
      matching: find.byType(Tab),
    );
    if (finder.evaluate().isEmpty) continue;
    final exception = await _tapFinder(tester, finder);
    final capture = _capture(tester, exception: exception);
    capture.merge(await _captureWithScroll(tester, maxScrolls: 1));
    capture.merge(await _probePopupMenus(tester));
    results['Tab: $tab'] = capture;
    await _dismissOverlay(tester, module.route);
  }

  // Return to the first tab before probing chip views where possible.
  if (initial.tabs.isNotEmpty) {
    final first = find.ancestor(
      of: find.text(initial.tabs.first),
      matching: find.byType(Tab),
    );
    if (first.evaluate().isNotEmpty) await _tapFinder(tester, first);
  }

  for (final view in initial.chips.where(_knownViews.contains)) {
    final finder = find.ancestor(
      of: find.text(view),
      matching: find.byType(ChoiceChip),
    );
    if (finder.evaluate().isEmpty) continue;
    final exception = await _tapFinder(tester, finder);
    final capture = _capture(tester, exception: exception);
    capture.merge(await _captureWithScroll(tester, maxScrolls: 1));
    results['View: $view'] = capture;
    await _dismissOverlay(tester, module.route);
  }

  if (module.label == 'Admin') {
    for (final label in ['Security', 'Audit History']) {
      if (!initial.hasExactAction(label)) continue;
      final exception = await _tapActionText(tester, label);
      final capture = _capture(tester, exception: exception);
      capture.merge(await _captureWithScroll(tester, maxScrolls: 1));
      results['Admin view: $label'] = capture;
      if (find.text('All areas').evaluate().isNotEmpty) {
        await _tapActionText(tester, 'All areas');
      } else {
        await _go(tester, module.route);
      }
    }
  }

  return results;
}

bool _actionMatches(String action, List<String> needles) {
  final lower = action.toLowerCase().replaceAll(' (disabled)', '');
  if (lower.endsWith('(disabled)')) return false;
  return needles.any((needle) => lower.contains(needle.toLowerCase()));
}

void _addBug(List<String> bugs, String bug) {
  if (!bugs.contains(bug)) bugs.add(bug);
}

void _checkModuleAccess(
  _RoleSpec role,
  _ModuleSpec module,
  _Capture capture,
  List<String> bugs,
) {
  if (capture.exceptions.isNotEmpty) {
    _addBug(
      bugs,
      '${role.label}/${module.label}: exception ${capture.exceptions.join('; ')}',
    );
  }

  if (module.label == 'Admin') {
    if (role.role == AppRole.principal) {
      if (capture.unauthorized || capture.principalOnly) {
        _addBug(bugs, 'Principal/Admin: principal cannot open Control Center');
      }
    } else if (role.role == AppRole.administrator) {
      if (capture.principalOnly) {
        _addBug(
          bugs,
          'Administrator/Admin: menu/route leads to Principal-only lock screen (dead end)',
        );
      } else if (!capture.unauthorized) {
        _addBug(
          bugs,
          'Administrator/Admin: administrator can open Principal Control Center',
        );
      }
    } else if (!capture.unauthorized && !capture.principalOnly) {
      _addBug(bugs, '${role.label}/Admin: non-principal can open Admin');
    }
    return;
  }

  final expected = AuthService.canAccess(role.role, module.module);
  final blocked = capture.unauthorized || capture.principalOnly;
  if (expected && blocked) {
    _addBug(
      bugs,
      '${role.label}/${module.label}: expected access but page is blocked (${capture.errors.join('; ')})',
    );
  }
  if (!expected && !blocked) {
    _addBug(
      bugs,
      '${role.label}/${module.label}: denied module is reachable; actions=${_join(capture.actions)}',
    );
  }
}

void _checkForbiddenActions(
  _RoleSpec role,
  _ModuleSpec module,
  _Capture capture,
  List<String> bugs,
) {
  final enabledActions = capture.actions
      .where((a) => !a.toLowerCase().endsWith('(disabled)'))
      .toList();

  if (role.role == AppRole.student || role.role == AppRole.parent) {
    const forbidden = <String>[
      'add ',
      'create',
      'new ',
      'edit',
      'delete',
      'publish',
      'approve',
      'reject',
      'review',
      'grade',
      'evaluate',
      'verify',
      'record payment',
      'generate',
      'import',
      'export',
      'upload',
      'pin',
      'unpin',
      'announce',
      'record manual backup',
      'reset demo data',
      'submit attendance',
      'save correction',
      'transfer',
      'promote',
      'assign subject',
      'remove assignment',
      'archive',
      'restore',
      'download pdf',
      'download csv',
      'enter marks',
      'save marks',
      'add photo',
      'new structure',
      'new bank',
      'add question',
      'import into exam',
    ];
    for (final action in enabledActions) {
      if (capture.chips.contains(action)) continue;
      final lower = action.toLowerCase();
      // Own-account / own-record actions that are legitimate.
      if (lower.contains('mark all read') ||
          lower.contains('mark read') ||
          lower.contains('change password') ||
          lower.contains('cancel application') ||
          lower.contains('submit feedback') ||
          lower.contains('apply for leave')) {
        continue;
      }
      if (_actionMatches(action, forbidden)) {
        _addBug(
          bugs,
          '${role.label}/${module.label}: forbidden management action visible: $action',
        );
      }
    }
    if (capture.tabs.contains('Question Bank')) {
      _addBug(bugs, '${role.label}/Examinations: Question Bank tab visible');
    }
    if (capture.chips.contains('Mark') && module.label == 'Attendance') {
      _addBug(bugs, '${role.label}/Attendance: Mark view visible');
    }
    if (role.role == AppRole.parent && capture.hasAction('Start exam')) {
      _addBug(bugs, 'Parent/Examinations: Start exam visible');
    }
    if (role.role == AppRole.parent && capture.fabs.isNotEmpty) {
      _addBug(
        bugs,
        'Parent/${module.label}: FAB visible ${_join(capture.fabs)}',
      );
    }
    if (role.role == AppRole.student) {
      for (final fab in capture.fabs) {
        if (!fab.toLowerCase().contains('apply for leave')) {
          _addBug(bugs, 'Student/${module.label}: unexpected FAB $fab');
        }
      }
    }
  }

  if (role.role == AppRole.teacher) {
    final forbiddenByModule = <String, List<String>>{
      'Timetable': ['add lecture', 'edit / reschedule', 'cancel'],
      'Students': [
        'add student',
        'edit',
        'transfer',
        'archive',
        'restore',
        'import csv',
        'export csv',
        'promote',
        'id card',
      ],
      'Faculty': ['add faculty', 'edit', 'assign', 'archive', 'restore'],
      'Admissions': ['new application', 'edit', 'review', 'create account'],
      'Fees': ['new structure', 'record payment', 'generate', 'edit', 'remind'],
      'Events': ['new event', 'publish', 'delete', 'add photo'],
      'Feedback': ['new feedback form', 'delete', 'export report'],
      'Notifications': ['announce'],
      'Reports': ['download pdf', 'download csv'],
      'Syllabus': [
        'add unit',
        'add topic',
        'delete unit',
        'delete topic',
        'assign subject',
      ],
      'Notices': ['edit', 'delete', 'pin', 'unpin'],
      'Settings': ['record manual backup', 'reset demo data'],
    };
    final forbidden = forbiddenByModule[module.label] ?? const <String>[];
    for (final action in enabledActions) {
      if (capture.chips.contains(action)) continue;
      if (_actionMatches(action, forbidden)) {
        _addBug(
          bugs,
          'Teacher/${module.label}: forbidden action visible: $action',
        );
      }
    }
    if (module.label == 'Students') {
      for (final label in [
        'Date of birth',
        'DOB',
        'Phone',
        'Address',
        'Guardian',
        'Emergency contact',
      ]) {
        if (capture.texts.any(
          (t) => t.toLowerCase().contains(label.toLowerCase()),
        )) {
          _addBug(
            bugs,
            'Teacher/Students: sensitive student field visible: $label',
          );
        }
      }
    }
  }

  if (role.role == AppRole.hod) {
    final forbiddenByModule = <String, List<String>>{
      'Feedback': ['new feedback form', 'delete'],
      'Logbook': ['new entry', 'edit', 'delete'],
      'Notifications': ['announce'],
      'Settings': ['record manual backup', 'reset demo data'],
    };
    final forbidden = forbiddenByModule[module.label] ?? const <String>[];
    for (final action in enabledActions) {
      if (capture.chips.contains(action)) continue;
      if (_actionMatches(action, forbidden)) {
        _addBug(bugs, 'HOD/${module.label}: forbidden action visible: $action');
      }
    }
  }
}

void _checkExpectedActions(
  _RoleSpec role,
  _ModuleSpec module,
  _Capture capture,
  List<String> bugs,
) {
  if (capture.unauthorized) return;
  void requireAction(String needle, String description) {
    if (!capture.hasAction(needle)) {
      _addBug(
        bugs,
        '${role.label}/${module.label}: expected $description ("$needle") not found; actions=${_join(capture.actions)} fabs=${_join(capture.fabs)}',
      );
    }
  }

  final isManager =
      role.role == AppRole.principal ||
      role.role == AppRole.administrator ||
      role.role == AppRole.hod;
  if (isManager) {
    switch (module.label) {
      case 'Admissions':
        requireAction('New application', 'new application FAB');
        break;
      case 'Students':
        requireAction('Add student', 'add student FAB');
        break;
      case 'Faculty':
        requireAction('Add faculty', 'add faculty FAB');
        break;
      case 'Attendance':
        if (!capture.chips.contains('Mark')) {
          _addBug(bugs, '${role.label}/Attendance: Mark view missing');
        }
        break;
      case 'Timetable':
        requireAction('Add lecture', 'add lecture FAB');
        break;
      case 'Notices':
        requireAction('New notice', 'new notice FAB');
        break;
      case 'Examinations':
        requireAction('New examination', 'new examination FAB');
        if (!capture.tabs.contains('Question Bank')) {
          _addBug(
            bugs,
            '${role.label}/Examinations: Question Bank tab missing',
          );
        }
        break;
      case 'Events':
        requireAction('New event', 'new event FAB');
        break;
      case 'Fees':
        requireAction('New structure', 'new fee structure action');
        break;
      case 'Assignments':
        requireAction('New assignment', 'new assignment FAB');
        break;
      case 'Leave':
        if (!capture.tabs.contains('Review')) {
          _addBug(bugs, '${role.label}/Leave: Review tab missing');
        }
        break;
      case 'Reports':
        requireAction('Download PDF', 'PDF export');
        requireAction('Download CSV', 'CSV export');
        break;
    }
  }

  if (role.role == AppRole.principal || role.role == AppRole.administrator) {
    if (module.label == 'Settings') {
      requireAction('Record manual backup', 'backup action');
      requireAction('Reset demo data', 'demo reset action');
    }
    if (module.label == 'Notifications') {
      requireAction('Announce', 'broadcast action');
    }
    if (module.label == 'Feedback') {
      requireAction('New feedback form', 'new feedback form FAB');
    }
  }

  if (role.role == AppRole.teacher) {
    switch (module.label) {
      case 'Attendance':
        if (!capture.chips.contains('Mark')) {
          _addBug(bugs, 'Teacher/Attendance: Mark view missing');
        }
        break;
      case 'Assignments':
        requireAction('New assignment', 'new assignment FAB');
        break;
      case 'Notes':
        requireAction('Upload note', 'upload note FAB');
        break;
      case 'Notices':
        requireAction('New notice', 'new notice FAB');
        break;
      case 'Examinations':
        requireAction('New examination', 'new examination FAB');
        if (!capture.tabs.contains('Question Bank')) {
          _addBug(bugs, 'Teacher/Examinations: Question Bank tab missing');
        }
        requireAction('New bank', 'new question bank action');
        break;
      case 'Logbook':
        requireAction('New entry', 'new logbook entry FAB');
        break;
      case 'Leave':
        requireAction('Apply for leave', 'apply leave FAB');
        break;
    }
  }

  if (role.role == AppRole.student) {
    switch (module.label) {
      case 'Assignments':
        if (!capture.hasAction('Submit') && !capture.hasAction('Re-submit')) {
          _addBug(
            bugs,
            'Student/Assignments: Submit/Re-submit not found in detail',
          );
        }
        break;
      case 'Leave':
        requireAction('Apply for leave', 'apply leave FAB');
        break;
      case 'Attendance':
        if (capture.chips.contains('Mark')) {
          _addBug(bugs, 'Student/Attendance: Mark view should be absent');
        }
        break;
    }
  }
}

Future<_Capture> _walkModule(
  WidgetTester tester,
  _RoleSpec role,
  _ModuleSpec module,
  List<String> bugs,
) async {
  final goException = await _go(tester, module.route);
  final initial = _capture(tester, exception: goException);
  final capture = _Capture()..merge(initial);

  if (!capture.unauthorized && !capture.principalOnly) {
    capture.merge(await _probePopupMenus(tester));
    capture.merge(await _probeFirstDetail(tester, module));
    final tabCaptures = await _probeTabsAndViews(tester, module, initial);
    for (final entry in tabCaptures.entries) {
      capture.merge(entry.value);
      _print(
        '  ${entry.key}: tabs=${_join(entry.value.tabs)} chips=${_join(entry.value.chips)} '
        'actions=${_join(entry.value.actions)} fabs=${_join(entry.value.fabs)} '
        'dropdowns=${_join(entry.value.dropdowns)} errors=${_join(entry.value.errors)}',
      );
    }
    // Return to the module root before the scroll pass.
    await _go(tester, module.route);
    capture.merge(await _captureWithScroll(tester));
    await _dismissOverlay(tester, module.route);
  }

  final access = capture.unauthorized
      ? 'BLOCKED'
      : capture.principalOnly
      ? 'PRINCIPAL-ONLY LOCK'
      : 'OPEN';
  _print(
    'MODULE ${module.label} (${module.route}) access=$access '
    'tabs=${_join(capture.tabs)} chips=${_join(capture.chips)} '
    'fabs=${_join(capture.fabs)} actions=${_join(capture.actions)} '
    'dropdowns=${_join(capture.dropdowns)} errors=${_join(capture.errors)} '
    'empty=${_join(capture.emptyStates)} exceptions=${_join(capture.exceptions)}',
  );

  _checkModuleAccess(role, module, capture, bugs);
  _checkForbiddenActions(role, module, capture, bugs);
  _checkExpectedActions(role, module, capture, bugs);
  return capture;
}

Future<void> _walkRole(WidgetTester tester, _RoleSpec role) async {
  final bugs = <String>[];
  await _pumpApp(tester);
  await _login(tester, role);

  _print('===== ROLE WALK: ${role.label} (${role.email}) =====');
  final dashboard = await _captureWithScroll(tester);
  _print('DASHBOARD texts=${_join(dashboard.texts, limit: 90)}');
  _print(
    'DASHBOARD actions=${_join(dashboard.actions)} errors=${_join(dashboard.errors)} '
    'exceptions=${_join(dashboard.exceptions)}',
  );
  if (role.role == AppRole.student || role.role == AppRole.parent) {
    for (final label in [
      'Students',
      'Teachers',
      'Departments',
      'Courses',
      'Active admissions',
    ]) {
      if (dashboard.texts.contains(label)) {
        _addBug(
          bugs,
          '${role.label}/Dashboard: college-wide stat visible: $label',
        );
      }
    }
  }

  final drawer = await _drawerItems(tester);
  final bottomNav = _bottomNavItems(tester);
  _print('DRAWER=${_join(drawer)}');
  _print('BOTTOM NAV=${_join(bottomNav)}');

  final drawerLabels = drawer.toSet();
  for (final module in _modules) {
    final drawerLabel = switch (module.label) {
      'Faculty' => 'Faculty',
      'Logbook' => 'Faculty Logbook',
      'Fees' => 'Fees & Payments',
      'Admin' => 'Control Center',
      _ => module.label,
    };
    final shouldShow = module.label == 'Admin'
        ? role.role == AppRole.principal
        : AuthService.canAccess(role.role, module.module);
    final shown = module.label == 'Admin'
        ? drawerLabels.contains('Admin') ||
              drawerLabels.contains('Control Center')
        : drawerLabels.contains(drawerLabel);
    if (shouldShow && !shown) {
      _addBug(bugs, '${role.label}/Drawer: missing menu item $drawerLabel');
    }
    if (!shouldShow && shown) {
      _addBug(
        bugs,
        '${role.label}/Drawer: menu item should not be visible: $drawerLabel',
      );
    }
  }

  for (final module in _modules) {
    await _walkModule(tester, role, module, bugs);
  }

  _print('BUGS ${role.label} (${bugs.length}):');
  for (final bug in bugs) {
    _print('  BUG: $bug');
  }
  await _finish(tester);
  expect(bugs, isEmpty, reason: bugs.join('\n'));
}

Future<List<String>> _openDropdownOptions(
  WidgetTester tester,
  String label, {
  String? select,
}) async {
  final labelFinder = find.text(label);
  if (labelFinder.evaluate().isEmpty) return const [];
  final dropdown = find.ancestor(
    of: labelFinder,
    matching: find.byWidgetPredicate(
      (w) => w is DropdownButtonFormField || w is DropdownButton,
    ),
  );
  if (dropdown.evaluate().isEmpty) return const [];
  await _tapFinder(tester, dropdown);
  final options = <String>[];
  for (final element
      in find.byWidgetPredicate((w) => w is DropdownMenuItem).evaluate()) {
    final value = _descendantText(element);
    if (value.isNotEmpty && !options.contains(value)) options.add(value);
  }
  if (select != null && options.contains(select)) {
    final optionFinder = find.ancestor(
      of: find.text(select),
      matching: find.byWidgetPredicate((w) => w is DropdownMenuItem),
    );
    if (optionFinder.evaluate().isNotEmpty) {
      await tester.tap(optionFinder.last, warnIfMissed: false);
      await _settle(tester);
      return options;
    }
  }
  await tester.tapAt(const Offset(12, 12));
  await _settle(tester, maxSteps: 18);
  return options;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AuthService.instance.init();
    await DatabaseService.instance.init();
  });

  setUp(() async {
    await AuthService.instance.logout();
    await DatabaseService.instance.resetDemoData();
  });

  for (final role in _roles) {
    testWidgets(
      'role walk: ${role.label} sees only its own access',
      (tester) async => _walkRole(tester, role),
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }

  testWidgets('flow: principal notice targeted to Students reaches student only', (
    tester,
  ) async {
    final bugs = <String>[];
    const title = 'Role Walk Student Only Notice';
    await _pumpApp(tester);
    await _login(tester, _roles[0]);
    await _go(tester, '/notices');
    await _tapFinder(tester, find.byTooltip('New notice'));
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    expect(fields.evaluate().length, greaterThanOrEqualTo(2));
    await tester.enterText(fields.at(0), title);
    await tester.enterText(fields.at(1), 'Only students should see this.');
    final studentTile = find.ancestor(
      of: find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Student'),
      ),
      matching: find.byType(CheckboxListTile),
    );
    await _tapFinder(tester, studentTile);
    final everyoneTile = find.ancestor(
      of: find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Everyone'),
      ),
      matching: find.byType(CheckboxListTile),
    );
    if (everyoneTile.evaluate().isNotEmpty) {
      final everyone = tester.widget<CheckboxListTile>(everyoneTile.first);
      if (everyone.value == true) {
        _addBug(
          bugs,
          'Notice flow: Everyone stayed checked after selecting Student',
        );
      }
    }
    await _tapActionText(tester, 'Publish');
    final principalSees = find.text(title).evaluate().isNotEmpty;
    _print('FLOW notice principal sees own targeted notice: $principalSees');
    if (!principalSees) {
      _addBug(bugs, 'Notice flow: principal cannot see published notice');
    }

    await _logout(tester);
    await _login(tester, _roles[4]); // Student
    await _go(tester, '/notices');
    final studentSees = find.text(title).evaluate().isNotEmpty;
    _print('FLOW notice student sees targeted notice: $studentSees');
    if (!studentSees) {
      _addBug(bugs, 'Notice flow: student cannot see student-targeted notice');
    }

    await _logout(tester);
    await _login(tester, _roles[3]); // Teacher
    await _go(tester, '/notices');
    final teacherSees = find.text(title).evaluate().isNotEmpty;
    _print('FLOW notice teacher sees student-only notice: $teacherSees');
    if (teacherSees) {
      _addBug(bugs, 'Notice flow: teacher can see student-only notice');
    }
    await _go(tester, '/search');
    final searchField = find.byType(TextField);
    if (searchField.evaluate().isNotEmpty) {
      await tester.enterText(searchField.first, title);
      await _settle(tester);
      // Match result Text widgets only — find.text would also match the
      // search field's own entered text (EditableText).
      final teacherSearchSees = find
          .byWidgetPredicate((w) => w is Text && w.data == title)
          .evaluate()
          .isNotEmpty;
      _print(
        'FLOW notice teacher search finds student-only notice: $teacherSearchSees',
      );
      if (teacherSearchSees) {
        _addBug(
          bugs,
          'Notice flow: teacher Search leaks student-only notice title',
        );
      }
    }
    await _go(tester, '/');
    final teacherDashboardSees = find.text(title).evaluate().isNotEmpty;
    _print(
      'FLOW notice teacher dashboard shows student-only notice: $teacherDashboardSees',
    );
    if (teacherDashboardSees) {
      _addBug(
        bugs,
        'Notice flow: teacher Dashboard leaks student-only notice title',
      );
    }

    await _logout(tester);
    await _login(tester, _roles[5]); // Parent
    await _go(tester, '/notices');
    final parentSees = find.text(title).evaluate().isNotEmpty;
    _print('FLOW notice parent sees student-only notice: $parentSees');
    if (parentSees) {
      _addBug(bugs, 'Notice flow: parent can see student-only notice');
    }

    _print('FLOW notice bugs (${bugs.length}): ${_join(bugs)}');
    await _finish(tester);
    expect(bugs, isEmpty, reason: bugs.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('flow: teacher attendance dropdowns and question bank creation', (
    tester,
  ) async {
    final bugs = <String>[];
    await _pumpApp(tester);
    await _login(tester, _roles[3]); // Teacher

    await _go(tester, '/attendance');
    await _tapActionText(tester, 'Mark');
    final departmentOptions = await _openDropdownOptions(tester, 'Department');
    final courseOptions = await _openDropdownOptions(
      tester,
      'Course',
      select: 'BSc Information Technology',
    );
    final semesterOptions = await _openDropdownOptions(
      tester,
      'Semester',
      select: 'Semester 3',
    );
    final divisionOptions = await _openDropdownOptions(
      tester,
      'Division',
      select: 'BSCIT Div A',
    );
    final subjectOptions = await _openDropdownOptions(tester, 'Subject');
    final lectureOptions = await _openDropdownOptions(
      tester,
      'Lecture (on the selected date)',
    );
    _print(
      'FLOW teacher attendance options department=${_join(departmentOptions)} '
      'course=${_join(courseOptions)} semester=${_join(semesterOptions)} '
      'division=${_join(divisionOptions)} subject=${_join(subjectOptions)} '
      'lecture=${_join(lectureOptions)}',
    );
    if (departmentOptions.isEmpty) {
      _addBug(bugs, 'Teacher attendance: Department dropdown has no options');
    }
    if (courseOptions.isEmpty) {
      _addBug(bugs, 'Teacher attendance: Course dropdown has no options');
    }
    if (semesterOptions.isEmpty) {
      _addBug(bugs, 'Teacher attendance: Semester dropdown has no options');
    }
    if (divisionOptions.isEmpty) {
      _addBug(bugs, 'Teacher attendance: Division dropdown has no options');
    }
    if (subjectOptions.isEmpty) {
      _addBug(bugs, 'Teacher attendance: Subject dropdown has no options');
    }
    if (lectureOptions.isEmpty) {
      _addBug(
        bugs,
        'Teacher attendance: Lecture dropdown has no options for today '
        '(${DateTime.now().weekday}) after selecting course/semester/division',
      );
    }

    await _go(tester, '/exams');
    await _tapFinder(
      tester,
      find.ancestor(of: find.text('Question Bank'), matching: find.byType(Tab)),
    );
    const bankTitle = 'Role Walk Teacher Bank';
    await _tapActionText(tester, 'New bank');
    final titleField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    if (titleField.evaluate().isEmpty) {
      _addBug(bugs, 'Teacher question bank: New bank dialog did not open');
    } else {
      await tester.enterText(titleField.first, bankTitle);
      await _tapActionText(tester, 'Create');
      final created =
          find.text(bankTitle).evaluate().isNotEmpty ||
          _visibleTexts(tester).any((t) => t.contains(bankTitle));
      _print('FLOW teacher question bank created and visible: $created');
      if (!created) {
        _addBug(
          bugs,
          'Teacher question bank: created bank not visible; texts=${_join(_visibleTexts(tester), limit: 40)}',
        );
      }
    }

    _print('FLOW teacher bugs (${bugs.length}): ${_join(bugs)}');
    await _finish(tester);
    expect(bugs, isEmpty, reason: bugs.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('flow: principal new admission has course options', (
    tester,
  ) async {
    final bugs = <String>[];
    await _pumpApp(tester);
    await _login(tester, _roles[0]); // Principal
    await _go(tester, '/admissions');
    await _tapFinder(tester, find.byTooltip('New application'));
    final dialogOpen = find
        .text('New admission application')
        .evaluate()
        .isNotEmpty;
    _print('FLOW admissions dialog open: $dialogOpen');
    if (!dialogOpen) {
      _addBug(bugs, 'Admissions flow: New admission dialog did not open');
    }
    final courseOptions = await _openDropdownOptions(
      tester,
      'Course *',
      select: 'BSc Information Technology',
    );
    _print('FLOW admissions course options=${_join(courseOptions)}');
    if (courseOptions.isEmpty) {
      _addBug(bugs, 'Admissions flow: Course dropdown has no options');
    }
    if (!courseOptions.contains('BSc Information Technology')) {
      _addBug(
        bugs,
        'Admissions flow: BSc Information Technology missing from Course options',
      );
    }
    await _dismissOverlay(tester, '/admissions');
    _print('FLOW admissions bugs (${bugs.length}): ${_join(bugs)}');
    await _finish(tester);
    expect(bugs, isEmpty, reason: bugs.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('flow: student submits assignment and applies for leave', (
    tester,
  ) async {
    final bugs = <String>[];
    await _pumpApp(tester);
    await _login(tester, _roles[4]); // Student

    await _go(tester, '/assignments');
    final assignmentTitle = find.textContaining('ER Diagram');
    if (assignmentTitle.evaluate().isEmpty) {
      _addBug(
        bugs,
        'Student assignment flow: seeded ER assignment not visible',
      );
    } else {
      final card = find.ancestor(
        of: assignmentTitle,
        matching: find.byType(InkWell),
      );
      await _tapFinder(tester, card);
      if (find.text('Submit').evaluate().isEmpty) {
        _addBug(
          bugs,
          'Student assignment flow: Submit button missing in detail; actions=${_join(_capture(tester).actions)}',
        );
      } else {
        await _tapActionText(tester, 'Submit');
        final answerField = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        if (answerField.evaluate().isEmpty) {
          _addBug(bugs, 'Student assignment flow: submit dialog did not open');
        } else {
          await tester.enterText(
            answerField.first,
            'Role walk submission: ER diagram and 3NF schema completed.',
          );
          await _tapActionText(tester, 'Submit');
          final submitted = _visibleTexts(tester)
              .any((t) => t.contains('Assignment submitted'));
          _print('FLOW student assignment submitted message: $submitted');
          if (!submitted) {
            _addBug(
              bugs,
              'Student assignment flow: no success message; texts=${_join(_visibleTexts(tester), limit: 40)}',
            );
          }
        }
      }
    }

    await _go(tester, '/leave');
    await _tapFinder(tester, find.byTooltip('Apply for leave'));
    final reasonField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    if (reasonField.evaluate().isEmpty) {
      _addBug(bugs, 'Student leave flow: apply dialog did not open');
    } else {
      await tester.enterText(reasonField.first, 'Role walk leave request');
      await _tapActionText(tester, 'Submit');
      final submitted = _visibleTexts(tester)
          .any((t) => t.contains('Leave application submitted'));
      final visible = find
          .textContaining('Role walk leave request')
          .evaluate()
          .isNotEmpty;
      _print(
        'FLOW student leave submitted message: $submitted visibleInList: $visible',
      );
      if (!submitted && !visible) {
        _addBug(
          bugs,
          'Student leave flow: application not confirmed; texts=${_join(_visibleTexts(tester), limit: 40)}',
        );
      }
    }

    _print('FLOW student bugs (${bugs.length}): ${_join(bugs)}');
    await _finish(tester);
    expect(bugs, isEmpty, reason: bugs.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
