/// Release channel of the `platform_app_configs` row a shipped app reads.
///
/// A platform can hold one row per channel (`dev` / `staging` / `stable`).
/// Store builds have no build channel of their own, so every read is pinned to
/// `stable` (and `active = true`).
const String kAppReleaseChannel = 'stable';
