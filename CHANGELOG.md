# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

Proposed version: **`protoolbag_core` 1.4.0** (minor: new public API; the
source-incompatible signatures are listed under *Changed*). The six apps stay
at marketing version `1.0.0`; their build number is raised per store upload
(`./scripts/build-testflight.sh <app> <issuer> <build>` /
`./scripts/build-release-android.sh <app> <build>`). Nothing below has been
released; `pubspec.yaml` versions are unchanged until the owner cuts the
release.

### Added (2026-12-26): FixFlow, a technician's day on the phone
- **My plan** (`/fixflow/my-plan`, from the start page): the open tickets and
  maintenances of the signed-in person, from the source of the web's planning
  board; running, late, today by hour, next; what is left of the SLA
  (`SlaDefinition`, `SlaStatus`: the web's clock, working hours included).
- **One page for a job** (`FixflowJobScreen`, a ticket or a maintenance): the
  steps the server allows (`fn_status_allowed_next`), place in the map app, one
  tap calls, parts and labour, photos made smaller, history in words, notes,
  and who changed the job meanwhile.
- **Checklist** of a maintenance, shown by the generic form.
- **Maintenance plans** (`/fixflow/maintenance/plans`) and **knowledge base**
  (`/fixflow/kb`), to read.
- **Without a connection** (`HeldWrites`, `FixflowJobWrites`): status, labour,
  parts, photos, checklist and notes wait on the phone and are sent once, in
  their order, one chain per record. What the server refuses for good is told
  once, with what was typed, also after the app was closed (`refused_writes`).
- For every app: `LastKnown.ask` and `AnswerView` (an answer with its age),
  `PhoneLink`, `MapLink`, `HeldFiles`.

### Changed (2026-12-26)
- Labour carries the day of the work and the time it was entered, not those of
  sending; a comment the time it was written.
- FixFlow shows dates in the zone of the workspace, no longer of the phone.
- Prices and totals of parts and labour are shown to those who may manage the
  sheet (`fixflow.workorder.manage`), no longer to every reader.
- A lost connection no longer uses up the three attempts of a waiting write.
- **Forms of every app:** the picture, file, signature and scan fields could not
  be laid out in the theme of the apps (`AppButton(isFullWidth: false)` beside
  another widget was endless in width). Labels of fields follow the text size of
  the phone, the text of a checkbox or an option is shown in full, buttons are
  at least 48 px high, stars and "clear" have a name.
- Units of parts are written as on the web (`catalog.unit.*`), no longer as codes.
- **Source-incompatible:** the lists of `FixflowTicketService` (history, work
  logs, files) throw when they cannot be read, instead of giving an empty list.
- A portal customer who signs in to one of the six apps gets one page from
  every address: this app is for the team, the portal is at `<web app>/portal`
  (open, copy). The role is now read on the choice of workspace and
  organisation too (`SessionRole.ask`); before, a customer without either
  stayed there and was offered to create a workspace.
- `AppButton` grows with large text and no longer cuts or overflows its label.

### Changed (2026-12-25)
- **The menu follows the person's permission codes, by the web's rule.** Role
  and codes are read as on the web (`rbac_user_roles` -> `rbac_role_permissions`,
  roles of the tenant's own included; `PermissionService.getRights`), and
  `MenuRights` filters the menu tree: role tiers (a manager is a user too),
  codes, and the administration areas where the code alone decides. Codes not
  loaded = rows with a code stay hidden. Both repos are held to one table of
  cases, `test/fixtures/menu-visibility-cases.json`.
- An address gets the menu's answer wherever it comes from (link, push, search,
  tile, router): `RouteAccess.allows`, `MenuAccess`. A refused one opens
  "no access" (`NoAccessScreen`); one that cannot be decided yet waits or offers
  a retry (`RouteGate`).
- `PermissionService.hasPermission` / `hasAnyPermission` / `hasAllPermissions`
  answer from the real codes; the guess from the role level is gone. A name
  that is no code of `rbac_permissions` is refused for everybody.
- `MobileMenuService.loadActive` = the menu of the signed-in person; it is read
  again with tenant, organisation, platform and pull-to-refresh. `loadMenu`
  takes the `codes` of the person (left out = rows with a code are hidden).
  **Source-incompatible:** `MenuItem.isVisibleForRole` is gone (`MenuRights`).
- Without network: the last known rows, role and codes of this person in this
  tenant and organisation, never those of another one.
- Menu of any depth: the drawer opens groups inside groups (the indent stops
  after the third level) and unfolds the groups of the page opened last; the
  modules page lists sub-groups under a smaller heading, and the children of an
  entry that has an address too. New `MenuWalk` / `MenuPage`: the one walk
  behind the drawer, the modules page and My Space.
- The administration group (`admin`) is hidden at every level and in My Space,
  also when the role filter removes the group row but not its rows (they came
  up at the top level for ordinary users).
- Menu names are not cut at large text: tiles grow, and get fewer columns.

### Fixed (2026-12-25): the phone and the server of the next packages
`docs/WEB-CONTRACT-2026-12-26.md` has the whole table.
- A missing rate is "no data", never 0 (`AlarmKpiSummary.avgResolutionHours`,
  `ControllerUptime.availabilityPct`, `AlarmMttrStats.overallMttr`, attainment of
  the CRM forecast, costs of PEM). **Source-incompatible:** these are nullable,
  and so is `LeaveBalance.remaining` (a type that asks for no balance).
- Site totals of PEM: only the meters that make the total, per currency.
- Names of statuses and steps in the language of the person (`LocalName`).
- Leave: a refusal says how many days are left (`LeaveRefusal`), a request is
  kept without a connection, `open_point` is shown, a decision that changed no
  row is a failure, the next request can be decided at once.
- An empty list of records about a person says that there may be records the
  person does not see (`EntityTypeConfig.personal`).
- Errors and work packages are work, too (`kPpmWorkTypes`).
- Pages the one administration tree takes over stay in the menu.
- Queue: writes of the generic handler are sent at all; a closed month, a
  refused leave and a 404 `ERR_NOT_FOUND` are final and told once.

### Changed (2026-12-23)
- `platform_app_configs` reads (branding, default and supported languages,
  minimum version) take only the active `stable` row (`kAppReleaseChannel`).
- Menu: a row that is switched off, or has a switched-off ancestor, is hidden
  with its subtree (as on the web), including entity items under that group;
  reads are limited to `app_code = ''`.
- Product name and primary colour of the splash, lock screen, app title and
  theme come from the configuration row; the app's own token is the fallback
  (`ThemeService.applyBranding(..., fallbackPrimary:)`).
- Tenant branding override takes this platform's active `stable` row (first by
  `id`); several rows no longer fail the branding load.
- The update screen says to open the app store when no store URL is published
  (new key `app.update_required.open_store`).

### Epic, story, task and bug can be created on the phone again (2026-12-16)

The create form has a project field: tap to choose among the projects the person may see (search, paging, error with retry); opened with `parentEntityId` (route `?parent=`) the project is already chosen. The project's own rights (`issue.create`, `PpmPermissionService`) are asked before the save; an unreadable answer (offline) never shows "no permission". The project is written as `parent_entity_id` by `RecordPromotion` (same column as the web) and survives a repeated or offline-queued save. New: `showProjectPicker`, `EntityFormScreen.parentEntityId`, `EntityDataService.submitEntity(parentEntityId:)`.

### A record that waits for an approval stays waiting (2026-12-16)

- When `form-submit` answers `pending_approval`, the new record gets `pending_approval`, else `submitted`, else the type's
  first status (`approvalWaitingStatus`, the same rule as the web). Before, the first status was always written and the
  later decision could not reach the record. New: `RecordPromotion.waitsForApproval`.
- Creating an epic, story, task or bug in the generic form is refused with the existing text
  `entity.create.project_required`: the web asks for the project first, the app has no project picker yet, and a work item
  without a project is in no project's lists. Editing is unchanged.

### A record created on the phone is a record (2026-12-16)

- `EntityDataService.submitEntity`: creating a record of a standalone type now has the second step of the web. The row
  `form-submit` stores is turned into a record (`is_standalone`, first status, title, organisation, number) with the
  person's own rights. Before, leads, deals, tasks, projects … created on the phone were in no list. Edits and types
  with a table of their own (ticket, maintenance, work request) are unchanged.
- When only the second step fails, `EntityNotFinished` is thrown: the create form and the project wizard say "saved",
  why it is not done, and repeat only that step (`finishEntity`). The offline queue repeats both steps safely.
- `submitEntity(clientRequestId:)` + `ClientRequestAttempt`: pressing "save" again never creates a second record.
- The generic list no longer offers "create" for tickets and maintenance where the app has the FixFlow screens: that form
  stored an answer without a ticket.
- New public API: `RecordPromotion`, `EntityNotFinished`, `RecordPromoter`, `ClientRequestAttempt`. No new texts.

### FixFlow work-order lines on the phone (2026-12-15)

- Ticket detail has a "Parts & labour" section: lines of the ticket's work-order sheet (`fixflow_work_order_lines`),
  add (catalogue search with the price-list price via `fn_catalog_resolve_price`, or free text; labour by minutes),
  change quantity / minutes, delete, totals from `fixflow_work_order_totals`; cost + margin only when
  `fixflow_work_order_cost_totals` returns a row (`fixflow.cost.view`).
- Same rules as the web: read-only unless the sheet is `open`; add = `fixflow.workorder.manage` (`fn_has_permission`)
  or the ticket assignee; change / delete = manage or the line's author. The database row rules still decide.
- Writes are direct (not queued), like work logs and photos: offline they stop with the offline message. The section is
  hidden while the work-order tables are not applied, and not shown on the saved (offline) copy of a ticket.
- New public API: `FixflowWorkOrderService` (`FixflowServices.workOrders`), `FixflowWorkOrder*` models,
  `FixflowWorkOrderRules`, `FixflowWorkOrderLinesSection`. New keywords: `fixflow.mobile.wo_*`.

### Control-group fixes (2026-12-06)

- Licence: `PlatformLicense.dataDeletionAt` removed (no server emits it). The deletion date now comes from
  `fn_my_tenant_retention` (`TenantRetentionService`, read once per tenant per session while read-only / locked;
  missing function or error hides the line; `held` shows nothing; `requested` shows a "deletion requested" line).
- Device registry: an iOS push token that arrives after the first register (`ApnsRegistrar.tokenChanges`) makes
  `DeviceRegistryService` register once more outside the 30-minute throttle, for that token only.
- Offline queue: another account's held writes are dropped after 30 days; Settings shows "N changes from another
  account are waiting" with a confirmed "Discard"; they are never sent.

### Trusted device registry + offline queue ownership (2026-12-05)

- Added `DeviceRegistryService` — mobile client of the platform `account-devices` Edge Function
  (`docs/security/DEVICE-REGISTRY.md` §6, contract v1). Registers after sign-in / cold start (after the
  push registration, so the push row can be linked) and on resume (at most every 30 min). Random
  install key (CSPRNG, Keychain / Keystore `ptb.device.key`, kept across sign-outs; the server stores
  only a per-user SHA-256). Sends only platform, app code + version, OS name + version, model FAMILY
  ("iPhone 15", "Google Pixel 8"); no IMEI / serial / vendor or advertising id. A 404 or
  `{available: false}` is silent (server side not deployed yet). `{revoked: true}`, or a 401 whose
  session can no longer be refreshed, signs out cleanly through `CoreInitializer.signOut()`; the shell
  shows a notice and goes to sign-in.
- Native `deviceSummary` on the core plugin channel (iOS: model identifier + system version; Android:
  manufacturer + model + release). `PushRegistrar.token` / `ApnsRegistrar.token` expose the saved token.
- Added `MyDevicesScreen` (Settings → Security → My devices): list, "This device", rename, sign another
  device out. Keys `mobile.devices.*` (English fallbacks until the keyword proposal is applied).
- Offline write queue is OWNED: every queued write records the user and tenant that created it
  (`owner_user_id` / `owner_tenant_id`). Only the signed-in user's writes are listed, counted and sent;
  another user's writes are held — never sent, never deleted — until that user signs in again; a write
  queued in another tenant waits for that tenant. Writes from an older build (no owner) are decided
  once, at the first sign-in after the upgrade: adopted only by the last user who signed in on the
  device (remembered user, or the restored session's user), otherwise held. New public API:
  `QueueOwner`, `QueueOwnerMemory`, `OfflineSyncService(currentOwner:, ownerMemory:)`,
  `bindCurrentOwner()`, `heldCount`. Without `currentOwner` the queue behaves as before.

### Android push (FCM)

- Added `PushRegistrar` (iOS -> `ApnsRegistrar`, Android -> new `FcmRegistrar`). Firebase is
  initialised only on Android and only when `google-services.json` exists; otherwise Android push is
  skipped. google-services Gradle plugin is applied conditionally in each example app. See
  `docs/push/ANDROID-FCM.md`.
- `LocalNotificationService.show` lost its `channelName` parameter (channel names now come from i18n,
  `push.channel.*`); `NotificationChannel` gained `nameKey`/`descriptionKey`. No hard-coded Turkish names.

### Added
- **Lock / field-permission refusals are calm states (2026-12-04, MB-02).** The
  server now refuses writes to a record in a locked status and writes of a
  field that is hidden / read-only for the person: Postgres `42501` with
  message prefix `record_locked:` / `field_write_forbidden:` (direct
  `form_submissions` writes) and `form-submit` `409 ERR_RECORD_LOCKED` /
  `403 ERR_FIELD_FORBIDDEN`. New `AccessRefusal` and
  `AccessErrors.refusalOf` / `forbiddenFields` / `lockedActionText` /
  `fieldForbiddenActionText`; `isDenied` and `WriteOutcome.denied` cover them,
  `actionMessage` gives a distinct translated one-liner per kind (`error.record_locked`,
  `error.field_forbidden`). The offline replay drops such a write (no retry)
  with a one-time notice (`offline.rejected.record_locked` / `.field_forbidden`).
- **Eight date operators in form rules (2026-12-04, MB-04):** `date_before`,
  `date_after`, `date_on`, `date_between`, `date_within_last_days`,
  `date_within_next_days`, `date_older_than_days`, `date_is_today`
  (`evaluateDateCondition`, `condition_dates.dart`). Compared by calendar day in
  the tenant time zone (`AppClock.zoneName`, fallback `Europe/Istanbul`); same
  case table as the web (`test/fixtures/condition_dates.cases.json`). Unknown
  operators behave as before.
- **Field-level permissions and record lock by status (2026-12-04, MB-03).**
  New `FieldAccessService` (registered in the locator) reads
  `fn_my_field_rules`, `fn_status_is_locked` and `fn_can_unlock_records`
  (server proposals `20261204220001`–`220004`). Feature-detected: `PGRST202` /
  `42883` means "no rule / not locked". Answers are cached for 60 s per tenant
  and user and kept as last-known values (encrypted cache) for offline use;
  without a last-known answer nothing is restricted (the server still
  enforces). Lookups time out after 6 s and never throw, so the form is never
  blocked. `DynamicFormWidget(fieldAccess:)`: a hidden field is not rendered,
  a read-only one is disabled with a visible and spoken "Read-only" note, and
  neither is validated nor sent (same as the web `stripNonEditable`). The
  generic record page shows a lock badge with its note (`RecordLockNotice`),
  offers Edit on a locked record only to a person who may unlock it, and keeps
  the status change. The edit form opens read-only on such a record. A
  lock / field refusal from the server still maps through
  `AccessErrors.refusalOf` and re-reads the rules. Texts: `record.lock.badge`,
  `record.lock.hint`, `record.lock.unlock_hint`, `record.field_access.readonly`
  (the web's keywords; built-in tr / en / de fallbacks).

### Security
- **Publishable Supabase key only (2026-11-18).** The legacy `anon` JWT key
  was disabled on the project on 2026-11-17; every build that ships it gets
  401. Apps now carry the publishable key (`sb_publishable_…`) in the bundled
  `.env` (variable name `SUPABASE_ANON_KEY` kept). New public API
  `classifySupabaseClientKey` / `ensureUsableSupabaseClientKey`
  (`UnusableSupabaseKeyException`): `setupServiceLocator` refuses a legacy JWT,
  a secret key (`sb_secret_…`) or an empty key before any network call, and
  `scripts/check-env-key.sh` (run by `build-testflight.sh` and
  `build-release-android.sh`) refuses to build with anything but a
  publishable key. `supabase_flutter >= 2.18.3` is required in every app:
  from that version Edge Function calls send the key only as `apikey`, never
  as `Authorization: Bearer` (pinned by a wire-format test against the real
  client). `ErrorReportingService` no longer calls `log-client-error` without
  a user session (the function needs one; the call could only be refused) —
  the capped buffer is kept and sent after sign-in. `.env.example` for every
  app; owner checklist `docs/RELEASE-PUBLISHABLE-KEY.md`.
- **Second factor for administrators, as on the web (2026-11-14).** `MfaGate`
  reads `fn_my_mfa_requirement()` (new `AuthService.getMyMfaRequirement`,
  `MfaRequirement`) instead of only the tenant's `mfa_policy`: platform
  operators and active rbac `admin` / `super_admin` holders always need a
  second factor; a tenant policy can widen it to every member. Outcomes:
  enrolment / authenticator code / mailed code / none. When the requirement
  cannot be read, an administrator (server says privileged, or local coarse
  role `ROLE_ADMIN`) gets the new `MfaStepUp.unavailable` retry / sign-out
  state; everyone else fails open (web parity). An unknown AAL is challenged
  for administrators. The gate is also evaluated on cold start with a
  restored session (closing the app on the second-factor screen no longer
  skips it). Live data 2026-11-14: no tenant has an `mfa_policy`; 6 active
  privileged accounts — 5 will be asked for their code at the next mobile
  sign-in, 1 must enrol.
- **Self-service password change verifies the current password (CRA F-108).**
  `AuthService.changePasswordVerified` checks the current password with a
  throwaway, stateless GoTrue password-grant call (nothing persisted, no auth
  events, the throwaway session is revoked with `logout?scope=local`), then
  calls `updateUser(password, current_password)` on the main client. Wrong
  password, rate limit and network failures are distinct outcomes. Used by the
  Security screen, the Settings screen (all six apps) and the demo app;
  `changePassword` (unverified) is deprecated, `updatePassword` remains for
  invite / recovery links only.
- **Accounts with an authenticator (TOTP).** GoTrue refuses a password change
  from an AAL1 session when MFA is enabled (`insufficient_aal`). The sheet now
  asks for the 6-digit code and repeats the change after confirming it on the
  main session (`mfaCode`); a wrong code is shown on the code field and nothing
  is changed. "Secure password change" (`reauthentication_needed`) shows the
  same "sign out and sign in again" text as the web app instead of a generic
  failure.
- **Microsoft disconnect goes through the `integration-disconnect` Edge
  Function** (Graph subscriptions, Vault secret, audit row) instead of a direct
  row delete (F-138).
- **Special-category staff columns are no longer selected from `staffs`**
  (`address`; KVKK md.6, S-06) — the queries failed with 42501 after the column
  grant was revoked. A scan test guards every `staffs` select.

### Added
- **"One choice per row" matrix in the dynamic form (2026-12-03).** A
  `matrix_input` field with `options.rows` + `options.cols` (strings or
  `{label,value}`) and no `metadata.columns` shows one radio group per row
  (web parity, platform commit 850e03751). Value `{ "<row>": "<choice>" }`,
  unanswered rows omitted; the stored value is read back as an object or as
  JSON text. Required means every row has a valid choice (same message);
  read-only shows the chosen label per row or "—". Labels follow
  `metadata.i18n.rows` / `metadata.i18n.columns` (literal fallback). New public
  API `matrixChoiceShape`, `parseMatrixChoiceValue`, `isMatrixChoiceComplete`,
  `FieldOptions.rows` / `cols` / `withMatrix`. The grid matrix is unchanged.
- **A queued write is applied once (2026-12-03).** Every write in the
  offline queue is sent under one request id on every attempt
  (`PendingOperation.clientRequestId` — the queue's key when it is a uuid),
  so an attempt whose answer was lost is not stored a second time:
  a **comment** is inserted with that id as the row's `id` (a second send
  hits the primary key and counts as done — no server change); a **work log**
  gets it as `p_client_request_id` of `fn_ppm_log_work`
  (`SupabaseReplayDispatcher.defaultRequestIdParams`; while the server does
  not know the parameter, `PGRST202`, the call is sent once more without it);
  a **FixFlow status change** sends it as `clientRequestId` to
  `status-transition` (new optional `FixflowStatusService.executeTransition(
  clientRequestId:)`), next to the `expectedStatus` it already sent. Server
  side: platform proposal `20261113190985` (work log; the status-transition
  side, proposal `190986`, is deferred to after launch — the deployed function
  ignores `clientRequestId`). This build works with or without it. Direct
  online writes are unchanged.
- **The client names the row for the other queued inserts (2026-12-03).** New
  `ClientRowId` (`client_row_id.dart`): the queue's request id is the row's
  primary key; a second send hitting it (`23505`) counts as done. Applies to
  `leave_requests`, `attendance_records` (punch; the unique staff / day /
  entry time counts as the same punch), `calendar_events`, `todo_items`,
  `work_requests` (`SupabaseReplayDispatcher.defaultClientIdTables`) and the
  CRM example's `contacts`. Verified per table in the database: uuid primary
  key with a default, `authenticated` may insert `id`, no BEFORE INSERT trigger
  rewrites it. Cannot apply: CRM activity (`fn_crm_log_activity` makes the id
  itself, no parameter) and form submission (`form-submit` takes no new id).
- **A conflict is refused once, not retried (2026-12-03).** A `23505` on any
  constraint other than the row's own id, or `client_request_id_conflict`
  from a function, removes the write from the queue and shows the one-time
  "rejected" notice (key `offline.rejected.duplicate`, platform keyword
  proposal `20261113190987`; English built-in text until it is applied)
  instead of three attempts and "could not be sent after several attempts".
- **System forms follow the app language, as on the web (2026-12-03).** A
  form definition can name a `keywords` key per text in `metadata.i18n`
  (template `name` / `description`, section `title` / `description`, field
  `label` / `placeholder` / `help_text` / `regex_message`, `options`
  value → key, grid `columns` / `column_options`) — the contract the web reads
  and platform migrations 190971 / 190975 wrote on the FixFlow system forms.
  New `form_i18n.dart` (`applyTemplateI18n`, `applyFieldI18n`,
  `templateI18nKeys`, `rowI18nKey`, `rowI18nMap`, `formLabelLookupFrom`);
  `DynamicFormWidget` shows the translated definition and re-translates when
  the language changes or the keywords arrive. A row without a key, or a key
  without a translation, shows its literal (tenant-authored forms are
  untouched); stored values, field codes and rules never change.
  `FormSection.metadata` is now parsed (it was dropped). New copy helpers:
  `FormTemplate.copyWith`, `FormSection.copyWith`, `FormField.copyWith`,
  `FieldOptions.withItems`, `FieldOption.withLabel`,
  `FieldValidation.withRegexMessage`.
- Settings → **Delete my account** (all six apps): two-sentence explanation,
  then the app's public page `https://app.<code>.protoolbag.com/legal/account-deletion`
  in the browser. Independent of the server endpoint (2026-11-14).
- `RelativeTime` (`past` / `future` / `of` / `duration`) from `time.*`
  keywords; `AppLocale.intlLocale` (tr_TR / en_GB / de_DE / it_IT).
- `MfaRequirement`, `MfaGateBackend`, `MfaGate.retry`, `MfaStepUp.unavailable`.
- PHR, PMS and PPM register their OAuth return schemes (`ptbphr`, `ptbpms`,
  `ptbppm`) with an OAuth-only link listener — Microsoft can be connected
  from these apps (server already accepts the schemes).
- Tests: a ratchet against new hard-coded Turkish literals in
  `lib/src/presentation` (`test/lint/`), and a contract test that every
  `appUrlScheme` is registered on Android and iOS and allowed by the server.
- `GraphProblem` / `GraphProblemKind`: classified Microsoft Graph failures (not
  connected, reconnect, missing consent, administrator approval required,
  forbidden, throttled with retry-after, not found, conflict, blocked,
  unavailable, failed) and `MsProblemView`, the honest state shown instead of an
  empty list on mail, files, calendar, people, Teams and Planner.
- `OAuthReturnNotice` / `MicrosoftOAuthReturn`: the connect flow's
  `oauth_error` / `admin_consent` deep-link results, one translated message per
  value.
- `AccessErrors`, `AppNoAccessView`, `AppLoadFailedView`: "no access" (42501 /
  403) is a calm state, a failed load is never the empty state. `AsyncView`
  uses them.
- `InAppRoute.webOrigin` / `webUrlFor` and the web-only wording of
  `ComingSoonScreen` with **Open on the web**; `ScreenResolver.canOpen`,
  `isWebOnly`, `webOnlyScreen`.
- `WorkflowService.pendingApprovalsOrThrow`, `WorkInboxService.loadOrThrow`,
  `MicrosoftIntegrationService.lookupConnection`.

### Changed
- **ML Kit plugins and minimum iOS 15.5 (2026-12-03).**
  `google_mlkit_text_recognition` 0.13.1 → 0.17.1, `google_mlkit_barcode_scanning`
  0.12.1 → 0.16.1 (shared `google_mlkit_commons` 0.13.0; GoogleMLKit pods 6.0.0 →
  9.0.0). These are the last releases that still support CocoaPods; 1.0.x is
  Swift Package Manager only on iOS and is not used. No Dart API change. All
  seven apps now require iOS 15.5 (Podfile and Xcode project; was 15.0, the
  skeleton `example` 13.0). ML Kit ships no arm64 simulator slice: the Podfiles
  call `tool/ios/ptb_mlkit_simulator.rb`, which is off by default and, with
  `PTB_MLKIT_SIM_ARM64=1` at `pod install`, lets a simulator build link on Apple
  Silicon (used by the Xcode Cloud Test action; `docs/release/XCODE-CLOUD.md`).
  PMS `RunnerTests` gained a launch smoke test.
- **Behaviour change — list reads rethrow instead of returning an empty list
  (2026-11-14):** `NotificationService.getNotifications`,
  `CommentsService.list`, `CrmActionsService.listSequences`,
  `AlarmService.getHistory` / `getResetAlarms` / `getTopAlarms`,
  `IoTLogService.getLogs` / `getLogTimeSeries` / `getLogsByTimeRange`,
  `SiteService.getSites`, `UnitService.getUnits`,
  `OrganizationService.getOrganizations`, `MapService.getSiteMarkers`,
  `AnnouncementService.list`, `SprintService.listSprints`,
  `WorklogService.listWorklogs`, `SearchService.globalSearch`,
  `EntityFileLinkService.list`, `FileStorageService.listEntityFiles`; CRM
  `ContactsService.list` / `activityFeed`. Every caller in the six apps and the
  demo app handles the error.
- Dates and numbers follow the UI language: `LocalizationService` sets
  `Intl.defaultLocale`; `Formatters` / `DateTime` extension / dynamic widget /
  PHR ESS formatting no longer default to `tr_TR` (`locale` parameters are
  nullable). Date symbols for all four languages load at start.
- `MfaGate.evaluate`'s `tenantId` is optional and unused.
- `translate()` replaces web-style `{{name}}` placeholders (and `{name}`).
- **Source-incompatible:** `MicrosoftIntegrationService.graphCall` returns a
  non-null `GraphResult` (a failure carries `problem`; it used to return
  `null`). `PlannerLinkService.listPlans` returns `PlannerPlansResult`.
- `HrEssService.myGoals` / `myReviews` rethrow read errors (their screens show
  "could not load" instead of "no goals / no reviews").
- `/report/my` is the personal report builder, not a report code; `/m365/mail`
  opens the core mailbox by link but is not a mobile menu entry; the PEM setup
  wizard is hidden on mobile.
- Approvals inbox, placeholder screen and the error view's retry label use
  keywords instead of hardcoded Turkish text.

### Fixed
- **Errors rendered as empty lists (2026-11-14):** a failed read now shows a
  retry state, a refused read (42501 / 403) the calm no-access state, and an
  RLS-filtered empty result stays the normal empty state, on: notifications
  inbox; CRM contacts list, contact activity feed, enrol-in-sequence sheet;
  shared comments thread; PMS site and provider pages (per section:
  providers, controllers, alarm history, logs, top alarms; KPI shows '—'),
  controller recent logs, variable / analytics / provider charts, alarm
  history, global alarms, alarm dashboard, log viewer, sites list and
  selector, site map, monitoring dashboard site count; organisation selector;
  PPM sprint management and work-log history; global search; announcements;
  the files card; the platform switcher. Kept fail-soft on purpose: badge
  counts (notification unread count / summary, site alarm counts), lookups
  (site types / groups, unit types), comment author names, search
  suggestions, demo-only `SearchService.search`. 73 swallow-to-empty
  `catch` blocks remain by the same pattern search (98 before).
- Approvals inbox and work inbox showed "nothing pending" / "no assigned work"
  when the load failed.
- PMS Site and provider screens showed a green "0 active alarms" when the alarm
  read failed.
- PEM alarm priorities and unit types with `active IS NULL` were hidden.
- An https app link to a page without a mobile screen was a silent no-op.

### Store preparation (configuration and documents — nothing built, signed or submitted)
- `docs/store/STORE-READINESS-2026-11.md`: per-app readiness table, blockers,
  privacy answers for both stores, owner checklists, release order;
  `docs/store/listings/` (tr / en listing drafts) and `docs/store/well-known/`
  (`assetlinks.json` / `apple-app-site-association` templates).
- iOS: permission purpose strings in English and Turkish (`InfoPlist.strings`)
  with the missing keys added (location: CRM, PPM, PEM; camera and photos:
  PEM); PEM privacy manifest added; precise location declared in the CRM, PPM,
  FixFlow and PEM manifests; PMS display name "Protoolbag PMS".
- Android: launcher labels are the product names; foreground location
  permission declared (no location request could succeed before);
  `MainActivity` is a `FlutterFragmentActivity` (required for biometric
  sign-in); launcher icons use each app's brand icon instead of the template
  default.
- Settings: privacy policy and terms of service links (public web pages), the
  installed version instead of a hardcoded one.
- Release scripts accept FixFlow (and PEM on Android).
- **Launch smoke test in PHR, PPM and PEM (2026-12-03).** `RunnerTests` of the
  three apps now carries `testAppLaunchesWithFlutterView` (as PMS, FixFlow and
  CRM), already wired into the shared `Runner` scheme's Test action, so the
  Xcode Cloud Test action can be Required to Pass in all six store apps. The
  three apps pin CocoaPods in `pubspec.yaml`
  (`enable-swift-package-manager: false`); PHR's `Podfile.lock` is the full
  CocoaPods resolution (was the short file; now identical to the other apps',
  GoogleMLKit 9.0.0, iOS 15.5, no pod version change). The store contract test
  covers the Test action wiring of PMS, PHR, PPM and PEM. Simulator
  build-for-testing + test-without-building passed for PHR and PPM; PEM was not
  built (local disk limit) — `docs/release/XCODE-CLOUD.md`, "PHR, PPM ve PEM".
- **PMS: CocoaPods pinned, full `Podfile.lock` (2026-12-03).** `example_pms`
  got the same `pubspec.yaml` pin as the other five apps and its
  `Podfile.lock` was regenerated with a plain `pod install` (CocoaPods 1.17.0,
  37 pods): byte for byte the file of FixFlow, CRM, PHR, PPM and PEM. No pod
  version, `Podfile`, project or scheme change. The store contract test now
  holds the pin for PMS too and compares the six lock files. Not built or
  tested on the simulator here.
- **Launch readiness of FixFlow and CRM (2026-12-03).** iOS privacy manifests
  declare the required-reason APIs that are in the app binary through the
  statically linked ML Kit and `package_info_plus` (file timestamp, system
  boot time, disk space; only `UserDefaults` was declared) and repeat the data
  types Google declares for ML Kit, whose own manifests do not reach the app
  bundle. Both apps pin CocoaPods in `pubspec.yaml`
  (`enable-swift-package-manager: false`); CRM's `Podfile.lock` is the full
  CocoaPods resolution. `RunnerTests` launch smoke test in both. Android
  adaptive launcher icon (from the existing brand icon). CRM URL type name
  `com.protoolbag.crm.oauth`. Link verification templates for the two hosts
  moved to `docs/release/app-links/` (`<TEAM_ID>`,
  `<SHA256_CERT_FINGERPRINT>`). `test/release/launch_apps_store_contract_test.dart`
  keeps the native configuration of the two apps from regressing. Built
  locally: simulator test, unsigned Release device build and debug APK of
  both; nothing signed or uploaded. Checklist:
  `docs/store/STORE-READINESS-2026-11.md` §15.
- **Same privacy manifest content in PMS, PHR, PPM and PEM (2026-12-03).**
  The four apps link the same statically linked ML Kit, so their
  `PrivacyInfo.xcprivacy` now also declares file timestamp (`C617.1`,
  `3B52.1`), system boot time (`35F9.1`) and disk space (`E174.1`) and repeats
  ML Kit's six data types (not linked, no tracking); each app's own entries
  are unchanged. The contract test covers the privacy manifest of all six
  apps (reason codes, ML Kit data types, `Runner` target membership). Not
  built here: to verify with the processing e-mail of the next upload (PMS
  Build 8). `docs/store/STORE-READINESS-2026-11.md` §15.6.

### Keywords
18 new keys (tr / en / de / it) are proposed in
`docs/proposed-sql/20261113_mobile_store_prep_keywords.sql` and 118 more in
`docs/proposed-sql/20261114_mobile_followups_keywords.sql` (124 keys used; 6
already exist live) — not applied; the apps fall back to the built-in tr / en
/ de texts until then (Italian → English).

### Wave 4 (2026-11-16, lane `mobile-wave4`) — server rules of 2026-11-13 and the next web release
- **Changed (source-incompatible):** `HrEssService.manualPunch()` returns
  `ManualPunchResult` (was a `String`) and never throws for a refusal;
  `AdminAttendanceService.reopenPeriod(year, month, {required reason})`
  returns `PdksWriteOutcome`. `NotificationPreferences` (local-only) and
  `ProfileService.updateNotificationPreferences` are removed.
- **Fixed:** clock-out no longer sends the GENERATED `worked_minutes` column
  (the update failed); 0 rows changed is "nothing changed", not success; an
  open `mobile_geo` punch is closed with `fn_pdks_geo_punch('out')`; month
  locked for payroll (`55000`) has its own message; reopening a month uses
  `fn_pdks_unlock_month` with a reason (direct delete only while the function
  is missing). Offline queue: `55000` / `42501` refusals are dropped and shown
  once (`OfflineSyncService.operationRejectedStream`, `takeUnseenRejections`).
- **Added:** Settings → Notifications (category × channel, server-stored);
  admin leave list shows "entered on behalf by"; Planner sync reports items
  the PPM scheme refused; project wizard / lead conversion say "no permission"
  on 403.
- **Keywords:** 52 keys in `docs/proposed-sql/20261116_mobile_wave4_keywords.sql`;
  Turkish-literal ratchet 152 → 108.

### Planned for Phase 3
- Controller/Provider/Variable models (IoT layer)
- Workflow management system
- Calendar and events module
- Inventory management module

## [1.3.0] - 2026-08-20

### Changed - Backend modernization (align to hardened web backend)
Bringing the mobile core to the current web maturity — the platform-as-OS
model, modern RBAC/access, and one-round-trip Supabase connections. See
`docs/MOBILE_MODERNIZATION_ROADMAP.md`.

- **M0 — RBAC + cold-start + profile model:**
  - `UserProfile` realigned to the live `profiles` schema (`full_name`, `active`,
    `last_login`, `site_id`, `tenant_id`); stopped mapping/writing ~19 dropped
    columns (display_name, status, gender, organization_id, …).
  - One-round-trip cold-start via `fn_my_profile_bundle()`
    (`ProfileService.getProfileBundle`), with timeout + retry + fallback.
  - Coarse-role RBAC via `fn_my_coarse_role`/`fn_coarse_role_of`
    (ROLE_ADMIN/MANAGER/USER/CUSTOMER); removed dead `roles`/`role_permissions`/
    `tenant_users.role` lookups.
  - Avatar signed-URL aligned to web (`platform-protected` bucket + `isStoragePath`).
- **M2 — Backend RPC adoption (perf + drift-loud):**
  - `AlarmService` now uses `fn_pms_kpi_summary`/`_alarm_trend`/
    `_alarm_priority_breakdown`/`_alarm_site_controller` + ack/reset/inhibit RPCs
    instead of client-side aggregation (tenant-scope-guarded).
  - `IotLogService` uses `fn_controller_logged_variables` instead of scanning the
    1.97M-row `logs` fact table for variable enumeration.
  - Fixed the `NotificationService` realtime channel leak (removeChannel).
  - Silent error-swallows surfaced (drift becomes loud, not a blank dashboard).
- **M1 — DB-driven menu + platform switch + coarse-role route guard:**
  `MobileMenuService` loads `platform_menu_items` (role-filtered, nested tree) →
  dynamic bottom-nav + drawer; `fn_my_platform_catalog` platform switcher;
  `bi-*`→Material icon map; web-path→mobile-screen resolver (unbuilt→ComingSoon);
  go_router coarse-role guard (CUSTOMER→portal).
- **M3 — invite-only + onboarding:** killed open self-service signup (→
  `access_requests` waitlist); `InvitationService` now uses `tenant_users` +
  the `invite-user` Edge Function (removed the nonexistent `tenant_invitations`);
  accept-invite deep-link via `verifyOtp(OtpType.invite)` → strong-password set.
- **M4 — i18n from DB keywords:** `LocalizationService` DB-backed from `keywords`
  (paginated, 1h cache), resolution DB→static→key (no silent drift, no crash);
  49 shared-widget literals + 38 M1/M3 keys routed through `translate()`.

Integration-verified: `dart analyze` reports 0 errors / 0 warnings in both
`lib/` and `example_pms/lib/`. Owner follow-ups: native deep-link registration,
DB-seeding the new i18n keys, on-device smoke.

## [1.2.0] - 2026-01-26

### Added - Phase 2 Features
- **Push Notification Service** (`push_notification_service.dart`)
  - FCM and APNs token management
  - Notification permissions handling
  - Topic subscription support
  - Notification channels (iOS 10+, Android O+)
  - Background/foreground message handling

- **Realtime Service** (`realtime_service.dart`)
  - Supabase Realtime integration
  - Database change subscriptions (INSERT, UPDATE, DELETE)
  - Presence tracking for user status
  - Broadcast messaging for real-time communication
  - Typed generic change handlers

- **File Storage Service** (`file_storage_service.dart`)
  - Supabase Storage integration
  - File upload with progress tracking
  - File download and URL generation
  - Image compression and thumbnails
  - MIME type detection
  - Multiple bucket support

- **Pagination Helpers** (`pagination.dart`)
  - PaginatedList<T> with status management
  - PaginationController for automatic loading
  - Cursor-based pagination support
  - Supabase range helpers
  - Infinite scroll support

- **Error Boundary Widget** (`error_boundary.dart`)
  - Global error catching
  - Fallback UI rendering
  - Error reporting hooks
  - runAppWithErrorHandler for app-wide protection

### Changed
- Improved service locator with new service registrations
- Enhanced protoolbag_core.dart exports

## [1.1.0] - 2026-01-26

### Added - Phase 1 Features
- **Localization Service** (`localization_service.dart`)
  - Multi-language support (TR, EN, DE)
  - Locale persistence with SecureStorage
  - Number, currency, date formatters
  - Interpolation support in translations
  - Hot-reload locale switching

- **Comprehensive Unit Tests**
  - `test/services/localization_service_test.dart`
  - `test/services/theme_service_test.dart`
  - `test/services/connectivity_service_test.dart`
  - `test/services/offline_sync_service_test.dart`
  - `test/models/notification_model_test.dart`
  - `test/models/search_model_test.dart`
  - `test/models/reporting_model_test.dart`

- **Integration Tests**
  - `test/integration/service_integration_test.dart`
  - `test/integration/widget_integration_test.dart`

- **Database Migrations**
  - `001_rls_policies.sql` - Row Level Security policies
  - `002_schema_improvements.sql` - Schema improvements and indexes

- **Database Documentation**
  - `DATABASE_SYNC_PLAN.md` - Comprehensive sync plan

### Fixed
- SecureStorage write method signature (named parameters)
- AppColors method calls for brightness-aware colors
- NotificationEntityType switch exhaustiveness
- Nullable title handling in notifications

## [1.0.0] - 2024-01-26

### Added
- Complete authentication flow with email/password
- Social login (Google, Apple)
- Biometric authentication (Face ID, Touch ID)
- Multi-tenant architecture
- 30+ production-ready UI components
- Theme system with light/dark mode
- API client with interceptors
- Secure storage for sensitive data
- Cache management with TTL
- Form validators and formatters
- Navigation and routing utilities
- Error handling framework
- Logging system
- Example application

### Components Added
- AppButton with 4 variants
- AppTextField with validation
- AppCard with gestures
- AppListTile iOS-style
- AppBottomSheet modal
- AppScaffold with navigation
- AppLoadingIndicator
- AppErrorView
- AppEmptyState
- AppBadge
- AppAvatar
- AppProgressBar
- AppChip
- MetricCard

### Services Added
- AuthService
- ApiClient
- TenantService
- StorageService
- CacheManager
- BiometricAuth
- Logger

### Documentation
- Complete README
- Architecture guide
- Design system documentation
- API reference
- Component library catalog
- Development guide
- Best practices
- Migration guides
- Code examples
- Contributing guidelines

## [0.9.0] - 2024-01-15 [BETA]

### Added
- Dark mode support
- Offline-first data sync
- Real-time updates with Supabase
- Pagination helpers
- Image caching
- Pull-to-refresh

### Changed
- Improved error messages
- Better loading states
- Enhanced form validation

### Fixed
- Memory leaks in stream subscriptions
- BuildContext usage after async
- Token refresh issues

## [0.8.0] - 2024-01-01 [ALPHA]

### Added
- Initial alpha release
- Basic authentication
- Simple UI components
- API integration
- Local storage

---

## Version History

- **1.0.0** (2024-01-26) - First stable release
- **0.9.0** (2024-01-15) - Beta release
- **0.8.0** (2024-01-01) - Alpha release

## Upgrade Guide

For upgrade instructions between versions, see [MIGRATION_GUIDE.md](docs/MIGRATION_GUIDE.md).
```

# 📄 LICENSE
```
MIT License

Copyright (c) 2024 Protoolbag

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.