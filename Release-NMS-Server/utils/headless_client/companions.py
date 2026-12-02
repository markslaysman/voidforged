"""Companion launcher: runs on the server box and keeps headless bots in step with #companion.

A GM types "#companion <Name>" in game; the companion plugin writes the global data bucket
companion_want_<name> = <owner>.  This launcher polls those buckets and:

  - starts  run.py --character <Name> --companion <Owner>  for every wanted bot not running,
  - touches STOP_<Name> (the bot camps out) when the bucket goes away or names a new owner,
  - deletes the bucket when a bot exits because its owner left (run.py exit code 3),
  - restarts a bot that dropped for any other reason, waiting longer after each quick failure.

The database is only reachable inside Docker, so buckets are read with "docker exec" into the db
container; the password stays in that container's environment.

    python3 companions.py --config config.box.json
"""

import argparse
import logging
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
log = logging.getLogger("companions")

POLL_S = 10
STOP_WAIT_S = 180        # after this long a stopping bot gets SIGINT
BACKOFF_FIRST_S = 60
BACKOFF_MAX_S = 900
OWNER_LEFT = 3


def sql(args, query):
    """Run query in the db container; returns rows as lists of strings."""
    cmd = ["docker", "exec", "-i", args.db_container, "sh", "-c",
           f'exec mariadb -N -B -uroot -p"$MARIADB_ROOT_PASSWORD" {args.db_name}']
    r = subprocess.run(cmd, input=query, capture_output=True, text=True, timeout=30)
    if r.returncode != 0:
        raise RuntimeError(f"db query failed ({r.returncode}): {r.stderr.strip()[:200]}")
    return [line.split("\t") for line in r.stdout.splitlines() if line]


def wanted(args):
    """{name lower: (Name, owner)} from the global companion_want_ buckets."""
    rows = sql(args, "SELECT `key`, `value` FROM data_buckets WHERE `key` LIKE 'companion\\_want\\_%' "
                     "AND character_id = 0 AND account_id = 0 AND npc_id = 0 AND bot_id = 0 "
                     "AND (expires = 0 OR expires > UNIX_TIMESTAMP());")
    out = {}
    for key, owner in rows:
        lc = key[len("companion_want_"):].lower()
        if lc and owner and lc.isalpha() and owner.isalpha():
            out[lc] = (lc.capitalize(), owner)
    return out


def forget(args, lc):
    if lc.isalpha():
        sql(args, f"DELETE FROM data_buckets WHERE `key` = 'companion_want_{lc}' AND character_id = 0;")


class Bot:
    def __init__(self, name, owner, proc):
        self.name, self.owner, self.proc = name, owner, proc
        self.started = time.monotonic()
        self.stopping_since = None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", default=os.path.join(HERE, "config.local.json"))
    ap.add_argument("--db-container", default=os.environ.get("VF_DB_CONTAINER", "docker-db-1"))
    ap.add_argument("--db-name", default=os.environ.get("VF_DB_NAME", "peq"))
    ap.add_argument("--python", default=sys.executable)
    args = ap.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")

    bots = {}       # name lower -> Bot
    backoff = {}    # name lower -> (seconds, not before)
    log.info("companion launcher up (config %s)", os.path.basename(args.config))
    while True:
        try:
            want = wanted(args)
        except Exception as e:
            log.warning("%s", e)
            time.sleep(POLL_S * 3)
            continue
        now = time.monotonic()

        # finished processes
        for lc, bot in list(bots.items()):
            code = bot.proc.poll()
            if code is None:
                continue
            del bots[lc]
            ran = now - bot.started
            log.info("%s exited (code %s after %d s)", bot.name, code, ran)
            if code == OWNER_LEFT and lc in want and want[lc][1].lower() == bot.owner.lower():
                forget(args, lc)
                want.pop(lc, None)
                log.info("%s: %s left, sent home", bot.name, bot.owner)
            elif lc in want and bot.stopping_since is None:
                wait = BACKOFF_FIRST_S if ran > 600 else min(BACKOFF_MAX_S, backoff.get(lc, (BACKOFF_FIRST_S / 2, 0))[0] * 2)
                backoff[lc] = (wait, now + wait)
                log.info("%s dropped; trying again in %d s", bot.name, wait)

        # stop bots no longer wanted (or wanted by someone else)
        for lc, bot in bots.items():
            w = want.get(lc)
            if w and w[1].lower() == bot.owner.lower():
                continue
            if bot.stopping_since is None:
                bot.stopping_since = now
                open(os.path.join(HERE, f"STOP_{bot.name}"), "w").close()
                log.info("%s: camping out", bot.name)
            elif now - bot.stopping_since > STOP_WAIT_S:
                log.warning("%s: still running %d s after STOP; interrupting", bot.name, STOP_WAIT_S)
                bot.proc.send_signal(2)
                bot.stopping_since = now

        # start wanted bots
        for lc, (name, owner) in want.items():
            if lc in bots or now < backoff.get(lc, (0, 0))[1]:
                continue
            cmd = [args.python, os.path.join(HERE, "run.py"), "--config", args.config,
                   "--character", name, "--companion", owner]
            proc = subprocess.Popen(cmd, cwd=HERE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            bots[lc] = Bot(name, owner, proc)
            log.info("%s: logging in for %s (pid %d)", name, owner, proc.pid)
        for lc in [k for k in backoff if k not in want]:
            del backoff[lc]   # sent home: the next call starts fresh

        time.sleep(POLL_S)


if __name__ == "__main__":
    sys.exit(main())
