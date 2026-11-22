# Sunday steps

The weekly reboot (Sunday 06:00 Central) is where staged changes go live. The pieces:

- `weekly_restart.sh` backs up and reboots the box.
- `after_reboot.sh` (cron @reboot) starts the DB and runs `sunday/run.sh` before the server and login containers start. That way the zones boot with the new SQL, Lua and quest files, and nobody can connect mid-change.

Install on the box as `~/voidforged/sunday/{run.sh,lib.sh}`.

## Staging a change

1. Copy `step_template.sh` to `~/voidforged/sunday/queue/NN_name.sh`, and put its files in `queue/NN_name.d/`.
2. Fill in its four functions:
   - `ready`: checks only, changes nothing.
   - `apply`: makes the change.
   - `verify`: proves the change landed.
   - `undo`: optional.
3. Run `~/voidforged/sunday/run.sh --dry-run`. It checks syntax and readiness, runs the SQL in a rolled-back transaction, and checks that every patch object exists.

Anything that needs a new server build goes in the queue with an `image_has <symbol>` check in `ready`. Don't keep a separate "deploy once the image is live" list.

A client patch is a step too: `publish_patch $D`, with the `manifest.txt` and `objects/` in `$D`.

## After the run

- `STATUS` is one line: `<date> OK - ok: ...` or `<date> FAILED - ...`. It's also copied into `weekly_restart.log`.
- Each step lands in one of three folders:
  - `done/<date>/`: it worked.
  - `failed/<date>/`: it failed and was undone.
  - `skipped/<date>/`: an earlier step failed. It wasn't run.
- Nothing is retried on its own the next week. A failed or skipped step goes back in `queue/` by hand after review.
- `logs/<date>.log` is the full log.

The server still starts after a failure, since the failed step was undone and the old state is consistent.
