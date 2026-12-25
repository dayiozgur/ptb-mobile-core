import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// The one page of a portal customer (ROLE_CUSTOMER) in an app of the team:
/// it says that this app is not theirs and where their portal is.
///
/// The routers lead a customer here from every address
/// ([RouteAccess.customerRedirect]); on the web the same person may open
/// `/portal/*` only.
class PortalLandingScreen extends StatelessWidget {
  const PortalLandingScreen({super.key});

  Future<void> _signOut(BuildContext context) async {
    await CoreInitializer.signOut();
    sessionCoarseRole.value = null;
    if (context.mounted) context.go('/login');
  }

  Future<void> _open(BuildContext context, Uri portal) async {
    final messenger = ScaffoldMessenger.of(context);
    if (await ComingSoonScreen.openOnWeb(portal)) return;
    messenger.showSnackBar(SnackBar(
      content: Text(tOr('mobile.portal.not_opened',
          'The browser did not open. Copy the address and paste it into your '
              'browser.')),
    ));
  }

  Future<void> _copy(BuildContext context, Uri portal) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: '$portal'));
    messenger.showSnackBar(SnackBar(
      content: Text(tOr('mobile.portal.copied', 'Address copied')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final portal = InAppRoute.webUrlFor(RouteAccess.portalPath);
    return Scaffold(
      appBar: AppBar(
        title: Text(tOr('portal.title', 'Portal')),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: tOr('auth.logout', 'Sign out'),
            onPressed: () => _signOut(context),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              ExcludeSemantics(
                child: Icon(Icons.person_pin_circle_outlined,
                    size: 72, color: AppColors.primary),
              ),
              const SizedBox(height: 16),
              Text(
                tOr('mobile.portal.heading', 'This app is for the team'),
                textAlign: TextAlign.center,
                style: AppTypography.title2,
              ),
              const SizedBox(height: 8),
              Text(
                tOr('mobile.portal.body',
                    'Your account is a customer account. You open and follow '
                        'your requests in the customer portal.'),
                textAlign: TextAlign.center,
                style: AppTypography.body.copyWith(
                  color: AppColors.secondaryLabel(context),
                ),
              ),
              const SizedBox(height: 20),
              if (portal == null)
                Text(
                  tOr('mobile.portal.ask_company',
                      'Ask the company that serves you for the address of the '
                          'portal.'),
                  textAlign: TextAlign.center,
                  style: AppTypography.body,
                )
              else ...[
                // Without the scheme: what one types into a browser.
                SelectableText(
                  '${portal.host}${portal.path}',
                  textAlign: TextAlign.center,
                  style: AppTypography.headline,
                ),
                const SizedBox(height: 16),
                AppButton(
                  key: const ValueKey('portal_open'),
                  label: tOr('mobile.portal.open', 'Open the portal'),
                  icon: Icons.open_in_new,
                  size: AppButtonSize.large,
                  onPressed: () => _open(context, portal),
                ),
                const SizedBox(height: 8),
                AppButton(
                  key: const ValueKey('portal_copy'),
                  label: tOr('mobile.portal.copy', 'Copy the address'),
                  icon: Icons.copy_outlined,
                  size: AppButtonSize.large,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => _copy(context, portal),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
