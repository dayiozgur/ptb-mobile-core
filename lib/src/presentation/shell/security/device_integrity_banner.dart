import 'package:flutter/material.dart';

import '../../../core/di/service_locator.dart';
import '../../../core/localization/localization_service.dart';
import '../../../core/security/device_integrity.dart';

String _t(String key, String fallback) {
  if (!sl.isRegistered<LocalizationService>()) return fallback;
  final v = sl<LocalizationService>().translate(key);
  return v == key ? fallback : v;
}

/// Shows one dismissible warning above [child] when [DeviceIntegrity] found the device rooted
/// or jailbroken. Informational only: it never hides or disables [child].
/// Without a registered [DeviceIntegrity] (tests, early boot) it renders just [child].
class DeviceIntegrityBanner extends StatelessWidget {
  final Widget child;
  final DeviceIntegrity? integrity;

  const DeviceIntegrityBanner({super.key, required this.child, this.integrity});

  @override
  Widget build(BuildContext context) {
    final svc = integrity ??
        (sl.isRegistered<DeviceIntegrity>() ? sl<DeviceIntegrity>() : null);
    if (svc == null) return child;
    return ValueListenableBuilder<bool>(
      valueListenable: svc.showWarning,
      builder: (context, visible, _) {
        final scheme = Theme.of(context).colorScheme;
        // The Column and the Expanded slot stay in the tree whether or not the banner shows,
        // so [child] (the app's Navigator) never loses its state when the banner appears.
        return Column(
          children: [
            if (!visible)
              const SizedBox.shrink()
            else
              Material(
              color: scheme.errorContainer,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded,
                          color: scheme.onErrorContainer),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _t(
                            'security.integrity.warning',
                            'This device appears to be rooted or jailbroken. The app keeps working, but your personal data is less protected.',
                          ),
                          style: TextStyle(
                            color: scheme.onErrorContainer,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: svc.dismiss,
                        child: Text(_t('security.integrity.dismiss', 'Dismiss')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(child: child),
          ],
        );
      },
    );
  }
}
