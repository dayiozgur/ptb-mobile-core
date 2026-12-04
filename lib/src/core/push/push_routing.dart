import 'dart:async';

import 'package:flutter/widgets.dart';

import '../auth/auth_service.dart';
import '../di/service_locator.dart';
import '../navigation/in_app_route.dart';
import '../utils/logger.dart';
import '../../presentation/shell/screen_resolver.dart';
import 'push_notification_service.dart';

/// Builds the in-app route of one record from its id (`null` = not routable).
typedef PushEntityRoute = String? Function(String id);

/// Per-app push routing table: which in-app route a notification opens.
///
/// Mirrors the web `notifications` contract: `action_url` (server-built, the
/// primary link), plus `entity_type` + `entity_id` (free-form record
/// reference) and the notification `type`. Each app declares only this table;
/// the resolution rules live in [PushRouting] (shared by all six apps).
@immutable
class PushRouteTable {
  const PushRouteTable({
    required this.appHosts,
    this.entityRoutes = const {},
    this.listRoutes = const {},
  });

  /// https hosts the app owns (`app.<code>.protoolbag.com`); a full URL with
  /// any other host is ignored.
  final Set<String> appHosts;

  /// Lower-case `entity_type` -> record route (needs `entity_id`).
  final Map<String, PushEntityRoute> entityRoutes;

  /// Lower-case `entity_type` or notification `type` -> list route (used when
  /// there is no usable record id, or the app has no record screen for it).
  final Map<String, String> listRoutes;

  /// Rules every app shares (core screens): announcements and the approval
  /// inbox. Spread into an app table, then add / override per-app entries.
  static final Map<String, PushEntityRoute> commonEntityRoutes = {
    'announcement': (id) => '/announcements/$id',
  };

  /// Notification types / entity types that open the core approval inbox.
  static const Map<String, String> commonListRoutes = {
    'action_required': '/workflow/approvals',
    'approval': '/workflow/approvals',
    'approval_request': '/workflow/approvals',
    'workflow_approval': '/workflow/approvals',
    'announcement': '/announcements',
  };
}

/// Shared push routing rules (one implementation for every app).
///
///  1. `action_url` / `route` / `deep_link` / `screen` when the app can open it.
///  2. `entity_type` + `entity_id` through the app's [PushRouteTable].
///  3. `entity_type` / `type` without an id through the list routes.
///  4. Anything else (unknown type, unopenable link) -> the notification list.
class PushRouting {
  PushRouting._();

  /// The notification list (core screen, shared by all apps).
  static const String notificationList = '/notifications';

  static final RegExp _safeId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  /// Default "can this app open the route" check.
  static bool defaultCanOpen(String route) =>
      InAppRoute.isShellRoute(route) || ScreenResolver.canOpen(route);

  /// Resolve a push payload to an in-app route; never null.
  static String resolve(
    Map<String, dynamic>? data,
    PushRouteTable table, {
    bool Function(String route)? canOpen,
  }) {
    final open = canOpen ?? defaultCanOpen;
    if (data == null) return notificationList;

    final linked = InAppRoute.fromPayload(data, appHosts: table.appHosts);
    if (linked != null && linked != '/' && open(linked)) return linked;

    final type = _str(data['entityType'] ?? data['entity_type'])?.toLowerCase();
    final id = _str(data['entityId'] ?? data['entity_id']);
    if (type != null && id != null && _safeId.hasMatch(id)) {
      final r = table.entityRoutes[type]?.call(id);
      if (r != null && open(r)) return r;
    }

    final keys = <String?>[
      type,
      _str(data['type'] ?? data['notification_type'])?.toLowerCase(),
    ];
    for (final k in keys) {
      if (k == null) continue;
      final r = table.listRoutes[k];
      if (r != null && open(r)) return r;
    }
    return notificationList;
  }

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }
}

/// Opens a route on the app navigator; true when it navigated.
typedef PushRouteOpener = bool Function(String route);

/// Push tap -> navigation. A tap that arrives before sign-in (cold start from
/// a notification, session expired) is held and opened once the user is
/// signed in and the navigator is ready.
class PushTapRouter {
  PushTapRouter({
    required this.table,
    required this.isSignedIn,
    required this.open,
    Stream<bool>? signedInChanges,
    this.canOpen,
    this.settleDelay = const Duration(milliseconds: 600),
    this.retryDelay = const Duration(milliseconds: 300),
    this.maxRetries = 20,
  }) {
    _sub = signedInChanges?.listen((signedIn) {
      if (signedIn) _flushPending();
    });
  }

  final PushRouteTable table;
  final bool Function() isSignedIn;
  final PushRouteOpener open;
  final bool Function(String route)? canOpen;
  final Duration settleDelay;
  final Duration retryDelay;
  final int maxRetries;

  StreamSubscription<bool>? _sub;
  String? _pending;
  int _attempt = 0;
  Timer? _timer;

  /// The route held until sign-in (tests / diagnostics).
  String? get pendingRoute => _pending;

  /// Wire the app: [PushNotificationService.onNotificationTap] -> this router.
  static PushTapRouter wire({
    required PushRouteTable table,
    required GlobalKey<NavigatorState> navigatorKey,
  }) {
    final auth = sl<AuthService>();
    final router = PushTapRouter(
      table: table,
      isSignedIn: () => auth.isAuthenticated,
      open: (r) => InAppRoute.open(r, navigatorKey: navigatorKey),
      signedInChanges: auth.authStateStream.map((s) => s.isAuthenticated),
    );
    sl<PushNotificationService>().onNotificationTap = router.handleTap;
    return router;
  }

  /// Handle a notification tap.
  void handleTap(PushNotificationData n) {
    final route = PushRouting.resolve(n.data, table, canOpen: canOpen);
    if (!isSignedIn()) {
      _pending = route;
      Logger.info('[push] tap held until sign-in');
      return;
    }
    _begin(route, Duration.zero);
  }

  void _flushPending() {
    final route = _pending;
    if (route == null) return;
    _pending = null;
    // The router is still redirecting to the signed-in shell: let it settle.
    _begin(route, settleDelay);
  }

  void _begin(String route, Duration delay) {
    _timer?.cancel();
    _attempt = 0;
    if (delay == Duration.zero) {
      _tryOpen(route);
    } else {
      _timer = Timer(delay, () => _tryOpen(route));
    }
  }

  void _tryOpen(String route) {
    if (!isSignedIn()) {
      _pending = route;
      return;
    }
    if (open(route)) return;
    if (++_attempt > maxRetries) {
      Logger.warning('[push] could not open the tapped route');
      return;
    }
    _timer = Timer(retryDelay, () => _tryOpen(route));
  }

  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
  }
}
