---
owner: Platform ekibi
last_reviewed: 2026-12-25
---

# The phone against the server of the next two packages

What the six apps read or write, what the server changes, and whether the
phone works with the server of today (OLD) and with the server after the two
packages (NEW). Compared by reading: platform repo `ec56c7964` (its migrations
under `supabase/migrations` are OLD, `_proposed` is NEW), the project lane
`528057341`, the trial merge `5cf9c8b59`. The phone names 97 database
functions; seven get a new body (leave balance, ticket from an alarm, hours, my
work, project overview, sprint capacity, order of the backlog), none new
parameters; the leave balance returns one more column. Nothing was run against a
live server: the tests use the answers of both servers. The web moves on every
few hours; a row that was read later names the commit.

"Works" = the page opens, says nothing wrong and stores what it says it stored.

## 1. Rates, shares, costs

| Phone | Server changes | OLD | NEW | Done in the phone |
|---|---|---|---|---|
| PMS: KPI page, device list (`fn_pms_controller_uptime`) | live since 20261224840003: `availability_pct` NULL when the device sent nothing, new `observed_pct` | printed 0.0 % in red | the same | "No data" in a neutral colour; share of the period with data; named "alarm-free time" as on the web |
| PMS: mean time to resolve (`fn_pms_kpi_summary`) | `avg_resolution_hours` NULL without a resolved alarm | printed 0 | the same | "No data" / "—"; the cached value, too |
| CRM: forecast (`fn_crm_forecast_submit_rollup`) | `attainment_pct` NULL without a quota | "%0 reached" | the same | "—" for the share and for the quota |
| PEM: consumption, cost, site page | cost NULL, `cost_currency`, `meters_without_cost`; 20261224930107: which meters make the total of a site; a day of the device bridge starts 21:00 UTC the day before | sub-meters added to the main meter, missing cost 0, two currencies added up, one day off | the same | one total per site and utility, no sum over currencies, the number of meters without a cost is said, the right day |
| PEM: cockpit and peak (web read at `737a13a8c`) | 20261225390001: `fn_energy_site_total_basis`, which meters stand in the totals; 20261225390002: `fn_energy_consumption_rollup` returns `max_peak_kw` | gas and water added to kWh, the highest average called "Peak demand" | the same | total, cost, chart and shares are electricity; other utilities with their own unit and without a share; the highest single meter, called demand only for one main meter. OLD server: the average it sends, never called demand; the counted meters of a site by the same rule from `energy_meters` |
| PMS: health of a provider (`health_score`) | nothing: it cannot be NULL | works | works | unchanged |

## 2. Statuses and record types

| Phone | Server changes | OLD | NEW | Done in the phone |
|---|---|---|---|---|
| names of statuses and steps | 20261225160001: `name_i18n` on `status_definitions`, `status_transitions` | product text, else the stored name | names of the tenant were not read | own language, else English, else the stored name (`LocalName`); all columns are read, so a server without the column does not refuse |
| a status that was removed (20261225270002) | `active = false`; 23514 `ERR_STATUS_REMOVED` | works | works: only active ones are offered, the refusal is shown | — |
| final statuses of the tenant | decided on the server (`is_final`) | works | works | — |
| who reads a record (20261225280001-280007, `read_scope = 'person_chain'`): advance, asset, contract, disciplinary, expense, exit, talent, timesheet, training | the records of colleagues are left out **without an error**; who reads may not always change (403 `ERR_FORBIDDEN`) | works | an empty list said "none yet" | the empty list says that there may be records the person does not see; a refused change says "no permission" |
| `form-submit` | an edit refused to a portal customer: 404 `ERR_NOT_FOUND`; 503 `ERR_MIGRATION_MISSING` while the function is ahead of the database | — | a queued edit was tried three times, then lay there | 404 with that code is final and told once; 503 and a 404 of the gateway are tried again |

## 3. Rights, menu, administration

Pages in the menu that open a page of the app, from the real menu rows and the
phone's own menu code. OLD = rows before the one tree and rights of today; NEW =
rows of `ec56c7964` and rights after 20261225210001. The trial merge gives the
same numbers but for one: 20261225170002 takes the row of the system log away
(PMS administrator 18).

| App | Administrator | Manager | Dispatcher | Technician (system role user) | Portal customer |
|---|---|---|---|---|---|
| CRM | 17 → 17 | 12 → **14** | 14 → **12** | 14 → **12** | 1 → 1 |
| FixFlow | 6 → 6 | 6 → 6 | 6 → 6 | 6 → 6 | 2 → 2 |
| PEM | 10 → 10 | 1 → **10** | 10 → 10 | 10 → 10 | 1 → 1 |
| PHR | 59 → 59 | 33 → 33 | 26 → 26 | 26 → 26 | 26 → 26 |
| PMS | 19 → 19 | 18 → 18 | 18 → 18 | 16 → 16 | 1 → 1 |
| PPM | 9 → 9 | 9 → 9 | 9 → 9 | 9 → 9 | 8 → 8 |

- CRM: forecast and duplicates move from the dispatcher and the technician to
  the manager (`crm.manage`). PEM: the manager gets the energy pages
  (`energy.view`). The role "reporter" loses `crm.manage`, too; it is not in the
  file of roles, so it is not counted here.
- Rows without a list of roles are shown to a portal customer (PHR 26, PPM 8).
  Not new; the shared table of cases says the same for the web's menu.
- **The one administration tree (20261225130001-130003, 170002).** The phone
  hides the group `admin`. The tree hangs pages of other groups into it: staff,
  users, departments, organisation chart, positions, organisations (PHR), the
  system log (PMS). Without the repair an HR administrator lost seven rows, a
  manager five, the PMS administrator one. Such a row keeps its own key and is
  still drawn, below the names of the web; console pages stay away as before.
  The numbers of the table are with the repair.
- The migration still has to come **after** the build with menu groups inside
  groups is on the phones: an older build drops the third level.
- `test/fixtures/menu-visibility-cases.json` is equal on both sides (sha256
  `8fac94af…`), also in the trial merge and in the project lane.

## 4. FixFlow

| Phone | Server changes | OLD | NEW | Done in the phone |
|---|---|---|---|---|
| list and detail of requests and tickets | new columns `item_id` (20261225290001) | works | works, the equipment is not shown | — (part 3) |
| request → ticket, technicians, places | on the server (290004, 290009, 310001) | the phone does not do it | the same | — (part 3) |
| menu row `/fixflow/equipment` (290007) | behind the internal flag `fixflow_equipment` | — | no page on the phone: not drawn | — |
| ticket from an alarm (`fn_pms_alarm_create_ticket`) | also stores the device | works | works | — |

## 5. People (PHR)

| Phone | Server changes | OLD | NEW | Done in the phone |
|---|---|---|---|---|
| leave balance (`fn_leave_balance_summary`) | 20261225300001: `needs_balance`; 300004: `remaining` NULL for a type that asks for none | works | sick leave read "0 / 10 days", the dashboard and the chart counted it as used up | "asks for no balance" and the used days; not in any sum, not in the chart |
| ask for leave | too few days: DETAIL `ERR_LEAVE_BALANCE`, HINT with the numbers | the raw exception was shown | the same | the refusal names the days, for the person and for the approver; the sentence of the old server is recognised; without a connection the request is kept |
| request kept without a connection | the same refusal | tried three times | the same | final, with the reason |
| own requests | `open_point` (before the right begins, no start date) | — | not shown | shown on the request |
| decide | — | a decision that changed no row was called done; the next request stayed busy | the same | a failure is said; the next request can be decided |
| ledger notes as codes (`leave.note.…`) | 300005 | the phone has no ledger page | the same | — |

## 6. Projects (PPM)

| Phone | Server changes | OLD | NEW | Done in the phone |
|---|---|---|---|---|
| what is work | 20261225380001: one list, six types | hours and points missing on errors and work packages, their push opened the notifications | the same | `kPpmWorkTypes`, twin of `fn_ppm_work_types()` |
| project overview, sprint capacity, my work | epics no longer in the total; work packages in it | works | works, the numbers are those of the web | — |
| late work | decided on the server (`bucket`) | works | works | — |
| hours (`fn_ppm_log_work`) | same signature; the month lock P0TS1 | a closed month was tried again and again | the same | final, with the reason |

## 7. Found on the way (not from the packages)

- Nothing replayed the writes queued by the generic handler (alarm actions,
  hours, order of the backlog): the handler was not registered at start-up.
- A contact added without a connection was sent only after the next one.
- A page opened from a button changed when the page below was drawn again.

## 8. Needs a card

Server or web:

1. `fn_ppm_log_work` books on the day of the server: hours queued on Friday and
   sent on Monday stand on Monday. It needs the day as a parameter.
2. `fn_hr_pending_leave_approvals` does not return `open_point`: on the phone the
   approver does not see "before the right begins".
3. Hours on work packages have no cost and are on no invoice yet (380003).
4. Keywords `entity.personal.empty_title` and `entity.personal.empty_message`:
   tr / en / de are built into the app, Italian is missing ("Nessun record che
   può vedere" / "Questi record riguardano una persona e sono mostrati solo alle
   persone interessate. Possono esserci record che non vede.").

Phone:

5. The language chosen in the settings is not written to
   `profiles.preferred_language`: names made by the server (`fn_local_name`)
   stay in the old language.
6. FixFlow needs a page for equipment before the flag leaves "internal".
7. CRM writes "₺" in front of every amount; the server answers in the reporting
   currency of the workspace.
8. The leave form counts calendar days, the server deducts working days.
9. The edit button of a personal record is offered also when the person may only
   read it (`fn_record_write_check`, key `change`); the server refuses.
10. After 20261225170002 the system log of PMS has no entry on the phone.
