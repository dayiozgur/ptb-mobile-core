import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// "Setup not finished" waiting screen (mobile mirror of the web
/// `/onboarding/waiting` page). Shown to a non-administrator member of a tenant
/// whose first setup (`tenants.onboarding_completed`) is not complete; the
/// administrator finishes it on the web. [SetupGate] sends the user back to
/// `/main` as soon as the setup is complete.
class SetupWaitingScreen extends StatefulWidget {
  const SetupWaitingScreen({super.key});

  @override
  State<SetupWaitingScreen> createState() => _SetupWaitingScreenState();
}

class _SetupWaitingScreenState extends State<SetupWaitingScreen> {
  bool _checking = false;

  String _t(String key) => localizationService.translate(key);

  Future<void> _recheck() async {
    final tenantId = tenantService.currentTenantId;
    if (tenantId == null) return;
    setState(() => _checking = true);
    await SetupGate.instance.evaluate(tenantId);
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _signOut() async {
    SetupGate.instance.clear();
    try {
      await authService.signOut();
    } catch (_) {}
    if (mounted) context.go('/login');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.hourglass_top, size: 64),
                const SizedBox(height: 16),
                Text(
                  _t('onboarding.waiting.title'),
                  style: Theme.of(context).textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  _t('onboarding.waiting.message'),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _checking ? null : _recheck,
                  icon: const Icon(Icons.refresh),
                  label: Text(_t('onboarding.waiting.check_again')),
                ),
                TextButton(
                  onPressed: _signOut,
                  child: Text(_t('onboarding.waiting.sign_out')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
