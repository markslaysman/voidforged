#!/usr/bin/env python3
"""Tailnet monitor for the Voidforged box (user 2026-11-24). Standard library only; runs on the box, not in a container.

    tailnet_monitor.py run [--dry-run]   one pass (meant for cron, every minute)
    tailnet_monitor.py report            every invite (Tailscale user) with its characters, accounts and devices
    tailnet_monitor.py who <text>        every login whose character, account, Tailscale login or device matches
    tailnet_monitor.py export [file]     the whole character log as CSV (default ~/voidforged/tailnet_monitor/)

Each pass:
  1. Link check: Tailscale running and the box online. A change (down / back up) is logged and posted to Discord when
     DISCORD_MONITOR_WEBHOOK is set in ~/voidforged/src/docker/.env (nothing is posted without it).
  2. tailnet_devices: every tailnet device's IP and the Tailscale user that owns it (the person the invite went to).
     World reads this for World:OneCharPerTailnetUser.
  3. character_logins: world writes one row per character entering the world (World:LogCharacterLogins); each pass
     stamps the rows still missing it with the Tailscale user, device and node that IP belongs to right now, so the
     log keeps who it was even if the IP later moves. That is what to look up when someone is reported: the Tailscale
     login and device to remove in the admin console (Machines / sharing).

--dry-run reads everything and prints counts; it writes nothing (no tables, no state, no Discord).
The tables hold players' Tailscale login names: they stay in the box's database. Never commit or share their contents.
Files: ~/voidforged/tailnet_monitor/{state.json,monitor.log,character_logins_*.csv}.
"""
import csv
import json
import os
import subprocess
import sys
import urllib.request
from datetime import datetime, timezone

HOME = os.path.expanduser('~')
DIR = os.path.join(HOME, 'voidforged', 'tailnet_monitor')
ENV = os.path.join(HOME, 'voidforged', 'src', 'docker', '.env')
STATE = os.path.join(DIR, 'state.json')
LOG = os.path.join(DIR, 'monitor.log')
DB_NAME = 'peq'

SCHEMA = """
CREATE TABLE IF NOT EXISTS tailnet_devices (
  ip           VARCHAR(45)  NOT NULL PRIMARY KEY,
  node_id      VARCHAR(64)  NOT NULL DEFAULT '',
  ts_user_id   VARCHAR(32)  NOT NULL DEFAULT '',
  login_name   VARCHAR(255) NOT NULL DEFAULT '',
  display_name VARCHAR(255) NOT NULL DEFAULT '',
  hostname     VARCHAR(255) NOT NULL DEFAULT '',
  os           VARCHAR(32)  NOT NULL DEFAULT '',
  shared_in    TINYINT      NOT NULL DEFAULT 0,
  online       TINYINT      NOT NULL DEFAULT 0,
  last_seen    VARCHAR(40)  NOT NULL DEFAULT '',
  updated_at   DATETIME     NOT NULL,
  KEY ts_user_id (ts_user_id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS character_logins (
  id             INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  login_at       DATETIME     NOT NULL,
  character_id   INT UNSIGNED NOT NULL,
  character_name VARCHAR(64)  NOT NULL,
  account_id     INT UNSIGNED NOT NULL,
  ip             VARCHAR(45)  NOT NULL,
  ts_user_id     VARCHAR(32)  NOT NULL DEFAULT '',
  login_name     VARCHAR(255) NOT NULL DEFAULT '',
  display_name   VARCHAR(255) NOT NULL DEFAULT '',
  hostname       VARCHAR(255) NOT NULL DEFAULT '',
  node_id        VARCHAR(64)  NOT NULL DEFAULT '',
  stamped        TINYINT      NOT NULL DEFAULT 0,
  KEY character_name (character_name),
  KEY ts_user_id (ts_user_id),
  KEY login_at (login_at)
) ENGINE=InnoDB;
"""

# Rows world wrote since the last pass get the device and user their IP belongs to now. Rows from IPs that aren't
# tailnet devices (LAN, the box itself) are marked stamped with no user after an hour.
STAMP = """
UPDATE character_logins l JOIN tailnet_devices d ON d.ip = l.ip
SET l.ts_user_id = d.ts_user_id, l.login_name = d.login_name, l.display_name = d.display_name,
    l.hostname = d.hostname, l.node_id = d.node_id, l.stamped = 1
WHERE l.stamped = 0;
UPDATE character_logins SET stamped = 1 WHERE stamped = 0 AND login_at < UTC_TIMESTAMP() - INTERVAL 1 HOUR;
"""

COLS = ['login_at_utc', 'character', 'account_id', 'account', 'ip', 'tailscale_login', 'tailscale_name', 'device', 'node_id']
SELECT_LOG = """
SELECT l.login_at, l.character_name, l.account_id, COALESCE(a.name, ''), l.ip, l.login_name, l.display_name,
       l.hostname, l.node_id
FROM character_logins l LEFT JOIN account a ON a.id = l.account_id
"""


def now():
    return datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%S')


def log(msg):
    os.makedirs(DIR, exist_ok=True)
    with open(LOG, 'a') as f:
        f.write(f'{now()} {msg}\n')


def sq(s):
    return "'" + str(s).replace('\\', '\\\\').replace("'", "''") + "'"


def db(sql, read=False):
    """Runs SQL in the db container. read=True returns rows (tab separated, no header)."""
    cid = subprocess.run(['docker', 'ps', '-qf', 'name=db'], capture_output=True, text=True).stdout.split()
    if not cid:
        raise RuntimeError('db container not running')
    cmd = ['docker', 'exec', '-i', cid[0], 'sh', '-c', f'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" {DB_NAME} -N -B']
    out = subprocess.run(cmd, input=sql, capture_output=True, text=True)
    if out.returncode != 0:
        err = out.stderr.strip().splitlines()
        raise RuntimeError(err[-1] if err else 'mariadb failed')
    return [line.split('\t') for line in out.stdout.splitlines()] if read else None


def tailscale_status():
    try:
        out = subprocess.run(['tailscale', 'status', '--json'], capture_output=True, text=True, timeout=20)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if out.returncode != 0:
        return None
    try:
        return json.loads(out.stdout)
    except ValueError:
        return None


def webhook():
    try:
        for line in open(ENV):
            if line.startswith('DISCORD_MONITOR_WEBHOOK='):
                return line.split('=', 1)[1].strip() or None
    except OSError:
        pass
    return None


def post_discord(text):
    url = webhook()
    if not url:
        return
    req = urllib.request.Request(url, data=json.dumps({'content': text}).encode(),
                                 headers={'Content-Type': 'application/json', 'User-Agent': 'tailnet-monitor'})
    try:
        urllib.request.urlopen(req, timeout=15).read()
    except Exception as e:  # a failed post must not stop the pass
        log(f'discord post failed: {type(e).__name__}')


def devices(status):
    """One row per IPv4 tailnet address: (ip, node, user id, login, display, host, os, shared, online, last_seen)."""
    users = status.get('User') or {}
    rows = []
    nodes = [status.get('Self') or {}] + list((status.get('Peer') or {}).values())
    for n in nodes:
        u = users.get(str(n.get('UserID')), {})
        for ip in n.get('TailscaleIPs') or []:
            if ':' in ip:
                continue
            rows.append((ip, n.get('ID', ''), str(n.get('UserID', '')), u.get('LoginName', ''), u.get('DisplayName', ''),
                         n.get('HostName', ''), n.get('OS', ''), 1 if n.get('ShareeNode') else 0,
                         1 if n.get('Online') else 0, n.get('LastSeen', '')))
    return rows


def load_state():
    try:
        return json.load(open(STATE))
    except (OSError, ValueError):
        return {}


def run(dry):
    status = tailscale_status()
    link_ok = bool(status) and status.get('BackendState') == 'Running' and bool((status.get('Self') or {}).get('Online'))
    state = load_state()

    if dry:
        rows = devices(status) if status else []
        print(f'link ok: {link_ok} (backend {status.get("BackendState") if status else "unreachable"})')
        print(f'devices: {len(rows)}, online {sum(r[8] for r in rows)}, users {len({r[2] for r in rows})}, '
              f'shared in {sum(r[7] for r in rows)}')
        n = db("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() "
               "AND table_name IN ('tailnet_devices', 'character_logins');", read=True)
        print(f'monitor tables present: {n[0][0]} of 2')
        print(f'discord webhook set: {bool(webhook())}  (dry run: nothing written)')
        return

    if state.get('link_ok') is not None and state['link_ok'] != link_ok:
        msg = ('Voidforged box is back on the tailnet.' if link_ok else
               'Voidforged box has dropped off the tailnet (Tailscale down or offline): players cannot connect.')
        log(msg)
        post_discord(msg)
    state['link_ok'] = link_ok
    state['checked_at'] = now()

    if status:
        rows = devices(status)
        sql = SCHEMA
        if rows:
            values = ',\n'.join('(' + ', '.join(sq(v) for v in r) + ', UTC_TIMESTAMP())' for r in rows)
            sql += ('REPLACE INTO tailnet_devices (ip, node_id, ts_user_id, login_name, display_name, hostname, os, '
                    'shared_in, online, last_seen, updated_at) VALUES\n' + values + ';\n')
        sql += STAMP
        try:
            db(sql)
        except RuntimeError as e:
            log(f'db write failed: {e}')

    os.makedirs(DIR, exist_ok=True)
    json.dump(state, open(STATE, 'w'))


def report():
    """Per Tailscale user (invite): characters, accounts and devices seen, with flags for the admin to judge."""
    rows = db("""
SELECT IF(l.login_name = '', CONCAT('(not a tailnet device: ', l.ip, ')'), l.login_name),
       GROUP_CONCAT(DISTINCT l.character_name ORDER BY l.character_name),
       GROUP_CONCAT(DISTINCT a.name ORDER BY a.name),
       GROUP_CONCAT(DISTINCT l.hostname ORDER BY l.hostname),
       COUNT(DISTINCT l.account_id), MAX(l.login_at)
FROM character_logins l LEFT JOIN account a ON a.id = l.account_id GROUP BY 1 ORDER BY 1;""", read=True)
    shared = db("""
SELECT a.name, GROUP_CONCAT(DISTINCT l.login_name ORDER BY l.login_name)
FROM character_logins l JOIN account a ON a.id = l.account_id WHERE l.login_name <> ''
GROUP BY l.account_id HAVING COUNT(DISTINCT l.ts_user_id) > 1;""", read=True)
    print('Invite (Tailscale user) | characters | accounts | devices | last login (UTC)')
    for user, chars, accounts, hosts, n_acc, last in rows:
        flag = '  <- more than one account' if int(n_acc) > 1 else ''
        print(f'{user} | {chars} | {accounts} | {hosts} | {last}{flag}')
    if shared:
        print('\nAccounts used from more than one invite:')
        for acc, users in shared:
            print(f'  {acc}: {users}')


def who(text):
    """Every login matching a character, account, Tailscale login, display name or device (case-insensitive)."""
    like = sq('%' + text.replace('%', '').replace('_', r'\_') + '%')
    rows = db(SELECT_LOG + f'WHERE l.character_name LIKE {like} OR a.name LIKE {like} OR l.login_name LIKE {like} '
              f'OR l.display_name LIKE {like} OR l.hostname LIKE {like} ORDER BY l.login_at DESC LIMIT 200;', read=True)
    if not rows:
        print('no logins match')
        return
    print(' | '.join(COLS))
    for r in rows:
        print(' | '.join(r))
    users = sorted({(r[5], r[6], r[7], r[8]) for r in rows if r[5]})
    if users:
        print('\nTo remove access, in the Tailscale admin console remove the share for (or the machine of):')
        for login, name, host, node in users:
            print(f'  {login} ({name}), device {host}, node {node}')


def export(path=None):
    path = path or os.path.join(DIR, f'character_logins_{datetime.now(timezone.utc):%Y%m%d_%H%M}.csv')
    rows = db(SELECT_LOG + 'ORDER BY l.login_at;', read=True)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, 'w', newline='') as f:
        w = csv.writer(f)
        w.writerow(COLS)
        w.writerows(rows)
    os.chmod(path, 0o600)
    print(f'{len(rows)} logins -> {path}')


if __name__ == '__main__':
    args = sys.argv[1:]
    if args[:1] == ['run']:
        run('--dry-run' in args)
    elif args[:1] == ['report']:
        report()
    elif args[:1] == ['who'] and len(args) > 1:
        who(' '.join(args[1:]))
    elif args[:1] == ['export']:
        export(args[1] if len(args) > 1 else None)
    else:
        print(__doc__)
        sys.exit(1)
