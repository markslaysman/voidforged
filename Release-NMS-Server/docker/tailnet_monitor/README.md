# Tailnet monitor

Built 2026-11-24, **not turned on**. `tailnet_monitor.py` runs on the box itself, not in a container.

It does three things:

1. **Link alert.** It posts to Discord when the box drops off the tailnet and again when it's back. This needs `DISCORD_MONITOR_WEBHOOK=` in `~/voidforged/src/docker/.env`. Without it, changes only go to `~/voidforged/tailnet_monitor/monitor.log`.
2. **Character to invite log.** `tailnet_devices` maps each tailnet IP to the Tailscale user who owns the device, which is the person the invite went to. When rule `World:LogCharacterLogins` is on (default false), world writes one `character_logins` row each time a character enters the world: time, character, account and IP. Each monitor pass stamps new rows with the Tailscale login, name, device and node that the IP belongs to at that moment, so the record still holds if the IP changes later. To pull the log:
   - `tailnet_monitor.py who <text>` searches by character, account, Tailscale login or device. It lists every matching login and ends with the Tailscale login and device to remove in the admin console (Machines / sharing).
   - `tailnet_monitor.py report` lists every invite with its characters, accounts and devices. It flags invites that use more than one account, and accounts used from more than one invite.
   - `tailnet_monitor.py export [file]` writes the whole log as CSV to `~/voidforged/tailnet_monitor/` (owner-only file).
3. **One character per Tailscale user.** Rule `World:OneCharPerTailnetUser` (default false, in `world/clientlist.cpp`). It counts all of that user's devices together. When the rule is on:
   - A new login drops the same user's character on another account, the same way the IP limit drops the older session.
   - Accounts with status >= `World:AddMaxClientsStatus` (1, the headless bots) are exempt.
   - An IP the table doesn't know is never dropped.

Turning it on, each step a separate go:

1. **Install:** copy the script to `~/voidforged/tailnet_monitor/tailnet_monitor.py`.
2. **Dry run:** `python3 tailnet_monitor.py run --dry-run`. It writes nothing.
3. **Start the monitor:** add the cron line `* * * * * python3 $HOME/voidforged/tailnet_monitor/tailnet_monitor.py run`. The first pass creates both tables.
4. **Link alerts (optional):** add the Discord webhook.
5. **Character log:** set `World:LogCharacterLogins` to true, then `#reload rules`. This needs the world build that has the rule.
6. **One-character limit:** set `World:OneCharPerTailnetUser` to true, then `#reload rules`. This needs the world build that has the rule.

The tables hold players' Tailscale login names. They stay in the box's database: never commit or share their contents.
