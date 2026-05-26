# calendula

`calendula` is the target flower name for CT `110`, currently named `reminderd` on `crocus`.

## Why it exists

It runs the persistent personal reminder daemon. pi, Telegram or scripts can create reminders, but the daemon owns scheduling and delivery so reminders survive closed sessions, restarts or crashes.

## Scope

This scaffold documents the current runtime. The actual service declaration and restore/check automation are handled in the dedicated `calendula` task.

## Provisioning

The CT is tracked as a `pve-ct-provider` LXC under `crocus`.
