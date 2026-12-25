import 'package:flutter/material.dart';

import '../../core/di/service_locator.dart';
import '../../core/menu/mobile_menu_service.dart';
import '../widgets/feedback/app_no_access_view.dart';
import '../widgets/navigation/app_scaffold.dart';
import 'route_access.dart';

/// "You have no access to this page" — what a refused address opens.
class NoAccessScreen extends StatelessWidget {
  const NoAccessScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const AppScaffold(child: Center(child: AppNoAccessView()));
}

/// An address whose answer is not known yet (a push tapped before the menu was
/// read, no network): asks the menu, then shows the page, "no access" or
/// "could not load" with a retry.
class RouteGate extends StatefulWidget {
  final String location;
  final WidgetBuilder builder;

  const RouteGate({super.key, required this.location, required this.builder});

  /// [builder]'s page when [location] is open for this person, else what is
  /// shown instead of it.
  static Widget guard(String? location, Widget Function() builder) {
    if (location == null) return builder();
    return switch (RouteAccess.allows(location)) {
      true => builder(),
      false => const NoAccessScreen(),
      null => RouteGate(location: location, builder: (_) => builder()),
    };
  }

  @override
  State<RouteGate> createState() => _RouteGateState();
}

class _RouteGateState extends State<RouteGate> {
  /// Kept once known: a page that is open is not swapped under the user's
  /// hands when the menu is read again.
  bool? _allowed;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _ask(forceRefresh: false);
  }

  Future<void> _ask({required bool forceRefresh}) async {
    Object? error;
    try {
      await sl<MobileMenuService>().loadActive(forceRefresh: forceRefresh);
    } catch (e) {
      error = e;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = error;
      _allowed = RouteAccess.allows(widget.location);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const AppScaffold(
          child: Center(child: CircularProgressIndicator()));
    }
    return switch (_allowed) {
      true => widget.builder(context),
      false => const NoAccessScreen(),
      null => AppScaffold(
          child: AppLoadFailedView(
            error: _error,
            onRetry: () {
              setState(() => _loading = true);
              _ask(forceRefresh: true);
            },
          ),
        ),
    };
  }
}
