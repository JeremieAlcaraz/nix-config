# #98 — fixed-target activation package (preflight refused; NOT ACTIVATED)

Jérémie requested activation and authorized scoped MimiRelation commit/push.
Published main: `4160b124d68a50d7c8f783d70676b84aa83e832f`; relay correction
`cc1d2d5` precedes it. No #99/chat/Clover activation or #98 closure.

## Reviewed draft pins / distinct consent

- New job `actions-rollout-98.py`: SHA256
  `dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113`.
- New 60-file source graph `agents/harness/pi/extensions/pi-mimirelation-rollout/actions-98-source.json`:
  `c7ad13b9ede307c182109753d560b446606d4fe33d5b8bb887020c8bb6a50631`.
- New native tool `mimirelation_actions_rollout`; interactive approval required
  for activate and finish, showing both pins and exact scope. No runtime auto-repin.
- Original #97 archive, manifest, receipt and status-only tool remain unchanged.
  Corrected #97 draft is not invoked or treated as approved.
- The owner bootstrapped the capability; Pi's subsequent automatic same-session
  reload and continuation passed. No further reload is needed for #98.
  Loader registration and refusal gates passed locally; actual preflight also
  ran and refused before mutation (see below).
- No bash invocation of the bridge/native loader or opaque SSH workaround.

## Target and boundaries

Existing Jasmine CT157; `/srv/mimirelation/repo`, durable
`/var/lib/mimirelation/pb_data`, same `mimirelation.service` secure process profile,
`https://host.tailnet.example`. Metadata-only Tailscale SSH verified
app and backup timer active while preparing. This is not a full #98 preflight.
No second production DB, credential read/export/rotation/provisioning, test hooks,
synthetic business mutations, model call or external reminder test sends.
Normal existing relay work may resume on restart; fingerprint comparison is
before startup, not a claim that ordinary runtime effects cannot subsequently occur.

## Phases

1. `preflight`: source graph and hook/migration inventories, secure profile,
   PB0.38.1, Node>=22.23.1, existing account/admin/history, owner from verified
   untagged local Tailscale identity against existing private configuration,
   timer active/backup inactive and absent new destinations. No mutation.
2. Fresh UI approval of `activate`: suspend timer, recheck backup race, stop app,
   prove no handles/listeners, capture reviewed code, stopped snapshot and
   isolated offline restore before installing dependencies with locked
   `npm ci --ignore-scripts --no-audit --no-fund` as service user. Preserve #97
   migrations and already-applied provisioning source; stage separate #98 sources.
3. Migrate with empty hooks, verify actual migration history, locked collections,
   physical columns/unique key indexes and unchanged business/account fingerprints.
   Restore data ownership; add only `/etc/mimirelation/actions-98.env` and
   `60-reviewed-actions.conf`, enabling both flags and separate hooks/migrations.
   Verify graph again, reload systemd and start the same secure profile.
4. Internal read-only postflight: owner bootstrap, empty proposal-list through
   actual SDK/PB hooks, missing identity denial, Vite module graph and frontend
   action flag. No production person/note/reminder/proposal is created as a probe.
   Receipt `actions_started_pending_browser`; timer remains paused.
5. Managed real-owner HTTPS browser postflight: app/data/photo readable, actions
   mode active, no form errors. Only metadata/booleans returned to the model;
   no automated production form submission. Then fresh `finish` approval verifies
   graph/stage/profile/config and resumes/verifies backup timer.

Private stopped archive:
`/var/lib/mimirelation-actions-rollout/98-reviewed-actions/before-actions.tar.gz`;
its actual SHA is returned only after validation. Source/runtime remain mirrored
by the existing development mechanism; pins prove cutover, not perpetual immutability.
A complete receipt is historical evidence, not a perpetual live availability proof.

## Failure / recovery

After writer-stop issuance, stop and *verify* containment. Only actual proof may
report `failed_held_closed`; otherwise `containment_unverified`. Do not replay,
reopen legacy rules, downgrade populated history, restart old profile or restore
snapshot automatically. Transport failure is uncertainty: inspect #98 status.
Before writer stop, backup race leaves the running app alone and restores timer;
if timer restoration cannot be proved, report `timer_restore_unverified`.
Recovery/snapshot restore needs separate reviewed scope, especially after ordinary
runtime effects. New destination/history presence refuses activate replay.

## Validation and limitations

Same assistant's critical review, **not an independent peer**. Seven local Python
fictional/mocked tests exercise gate order, zero-exit-without-schema, restore
failure, migration fingerprint drift, closure uncertainty, rules/index requirements
and child-output suppression. Seven new Node tests cover source pins, output
allowlist, fixed mocked transport, phase refusal, official loader registration,
missing UI/declined consent; ten original #97 tests still pass (24 total).
Existing #98 implementation evidence: 30 actual PB/action tests +37 regressions,
three builds and fictional browser acceptance. None proves this draft has deployed.
Actual target activation/HTTPS postflight/finish are **NOT RUN**.

## Actual preflight refusal / Node prerequisite

The owner requested continuation. The fixed native `preflight` returned
`status=refused`, `error=node_version_too_old` on Jasmine CT157, with the original
job pin unchanged. No writer stop, timer suspension, install, migration or
restart occurred. This early refusal is not a completed account/history/backup
preflight and does not prove current production #98 availability.

The owner then authorized preparation of a Node update, not a runtime cutover.
See `node-upgrade-98.md` and `node-upgrade-98.plan.json`: declared Node pin
22.14.0 -> official 22.23.3, same LTS major; no other binary version changed.
The actual old runtime version has not been exposed by the refusal.
Separate native Node-only execution remains to be implemented/reviewed and freshly
approved; do not run the general installer or repurpose #98/#97 consent.
