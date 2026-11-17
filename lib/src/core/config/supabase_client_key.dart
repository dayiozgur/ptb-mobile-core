/// Which kind of Supabase API key an app build carries.
///
/// The legacy `anon` / `service_role` JWT keys were disabled on the project on
/// 2026-11-17; a build that still ships one gets 401 on every call. Mobile
/// builds must carry the **publishable** key (`sb_publishable_…`), which is
/// public by design (it is also in every web bundle) and has the same low
/// privilege as the old `anon` key: RLS decides, a signed-in user becomes
/// `authenticated`.
///
/// The key reaches the app through the bundled `.env` (`SUPABASE_ANON_KEY`;
/// the variable name is kept so the seven apps' config code stays unchanged)
/// and is passed to `Supabase.initialize(publishableKey: …)`.
///
/// How the key travels on the wire (supabase_flutter >= 2.18.3 /
/// supabase 2.16.5): always as `apikey`. Edge Function calls never send a
/// new-format key as `Authorization: Bearer` — only a real session token —
/// so a `verify_jwt = true` function is reached only with a user session.
enum SupabaseClientKeyKind {
  /// `sb_publishable_…` — the only kind a mobile build should ship.
  publishable,

  /// `sb_secret_…` — server-only; must never be bundled into an app.
  secret,

  /// A JWT (`eyJ…`) — the legacy `anon` / `service_role` key, disabled.
  legacyJwt,

  /// Empty / whitespace.
  empty,

  /// Anything else (test doubles, CI placeholders). Allowed: the server is
  /// the judge, a wrong value simply fails with 401.
  other,
}

/// Classifies [key] without ever logging or returning its value.
SupabaseClientKeyKind classifySupabaseClientKey(String key) {
  final k = key.trim();
  if (k.isEmpty) return SupabaseClientKeyKind.empty;
  if (k.startsWith('sb_publishable_')) return SupabaseClientKeyKind.publishable;
  if (k.startsWith('sb_secret_')) return SupabaseClientKeyKind.secret;
  // Every JWT starts with a base64url JSON header: `{"` → `eyJ`.
  if (k.startsWith('eyJ') && k.split('.').length == 3) {
    return SupabaseClientKeyKind.legacyJwt;
  }
  return SupabaseClientKeyKind.other;
}

/// Thrown when an app is configured with a key it must not use. The message
/// names the kind and the fix, never the value.
class UnusableSupabaseKeyException implements Exception {
  const UnusableSupabaseKeyException(this.kind, this.message);

  final SupabaseClientKeyKind kind;
  final String message;

  @override
  String toString() => 'UnusableSupabaseKeyException(${kind.name}): $message';
}

/// Fails fast (before `Supabase.initialize`) on a key that cannot work or
/// must not ship:
///  * legacy JWT — disabled on the project; every request would be refused,
///    even next to a valid `apikey`;
///  * secret key — would hand full database access to anyone with the app;
///  * empty.
void ensureUsableSupabaseClientKey(String key) {
  switch (classifySupabaseClientKey(key)) {
    case SupabaseClientKeyKind.legacyJwt:
      throw const UnusableSupabaseKeyException(
        SupabaseClientKeyKind.legacyJwt,
        'SUPABASE_ANON_KEY holds a legacy JWT key, which is disabled on the '
        'project. Put the publishable key (sb_publishable_…) into the app\'s '
        '.env and rebuild.',
      );
    case SupabaseClientKeyKind.secret:
      throw const UnusableSupabaseKeyException(
        SupabaseClientKeyKind.secret,
        'SUPABASE_ANON_KEY holds a secret key (sb_secret_…). Secret keys are '
        'server-only and must never be bundled into an app. Use the '
        'publishable key (sb_publishable_…).',
      );
    case SupabaseClientKeyKind.empty:
      throw const UnusableSupabaseKeyException(
        SupabaseClientKeyKind.empty,
        'SUPABASE_ANON_KEY is empty. Put the publishable key '
        '(sb_publishable_…) into the app\'s .env.',
      );
    case SupabaseClientKeyKind.publishable:
    case SupabaseClientKeyKind.other:
      return;
  }
}
