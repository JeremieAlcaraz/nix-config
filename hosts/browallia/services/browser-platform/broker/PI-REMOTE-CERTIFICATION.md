# Pi remote browser certification — T11

Date: 2026-09-28
Issue: #812 / T11

## Decision

New Pi processes default to `remote/scraping`. Existing Pi processes keep their in-memory routing selection until an explicit slash command or reload.

Daily Chromium, Chrome Canary and Brave profiles are never direct Agent Browser `user-data-dir` targets. Authenticated interaction with a daily local session is tracked separately in #823 and must use a user-mediated `activeTab` bridge. Local Agent Browser remains isolated in its own automation profile.

No URL-based routing and no silent local fallback are allowed.

## Remote benchmark

Twelve iterations were executed through the Browser Broker:

| Operation | p50 | p95 |
| --- | ---: | ---: |
| Open | 1061 ms | 1367 ms |
| Snapshot | 75 ms | 152 ms |
| Release | 203 ms | 239 ms |
| Full workflow | 1343 ms | 1671 ms |

Additional evidence:

- two concurrent clients succeeded;
- a network failure remained remote and produced no local fallback;
- the client had zero active leases after cleanup;
- Broker health returned version `0.5.0` and schema version `5`;
- the complete local extension suite passed: 596 tests, 593 passed, 3 skipped, 0 failed;
- the global routing configuration contains no `localProfiles` or canonical local profile path.

## Live workflow proof

The T10/T11 live path covered:

```text
open → wait → snapshot → classified click → wait → screenshot → close/release
```

Screenshot evidence:

```text
/tmp/pi-agent-browser-remote-cert.png
size: 81808 bytes
sha256: 812417fda712ee4e7413fc23c423b8fbec6a16f92f6b92c505119394d0c9d6d4
```

The proof contains no credential value and the Broker credential remains outside Git with mode `0600`.

## Local-profile incident and rejected approach

A T11 experiment launched automation against the canonical Chromium `Profile 2`. The launch used automation keychain/password-store behavior and altered cookies, session state and extension state. Recovery used encrypted Restic snapshot `0b732a54` plus the pre-incident Time Machine local snapshot `com.apple.TimeMachine.2026-09-28-111132.local`.

The uncommitted direct-profile implementation was removed. This approach is permanently rejected because it violates single-writer ownership and Chrome 136+ restrictions around remote debugging on default data directories.

## Final state

```text
global default: remote/scraping
installed extension: pi-agent-browser-native@0.3.0
canonical daily profile mappings in Agent Browser config: absent
active Broker leases for certification client: 0
local authenticated follow-up: #823
```
