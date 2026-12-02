#!/usr/bin/env python3
"""Run one headless character: log in, zone in, stay connected.

    python run.py                      # uses config.local.json
    python run.py --config other.json --minutes 15
    python run.py --behaviour wander   # walk around on the zone's navmesh
    python run.py --party              # the config's "party": leader plus followers, one process

Copy config.example.json to config.local.json (gitignored) and fill it in.
Every packet is written to logs/<character>_<time>.log.
"""

import argparse
import asyncio
import contextvars
import copy
import json
import logging
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from hc.client import HeadlessClient, STOP  # noqa: E402
from hc.group import Party, who_online  # noqa: E402

CHAR = contextvars.ContextVar("char", default="-")


class CharFilter(logging.Filter):
    """Tags every log line with the character whose task wrote it."""
    def filter(self, record):
        record.char = CHAR.get()
        return True


def char_cfg(cfg, name):
    """The config for one character: the shared settings plus its "characters" entry."""
    out = copy.deepcopy(cfg)
    out["character"] = name
    for n, over in (cfg.get("characters") or {}).items():
        if n.lower() == name.lower():
            out.update(over)
    return out


def start(client):
    ctx = contextvars.copy_context()
    ctx.run(CHAR.set, client.cfg["character"])
    return asyncio.create_task(client.run(), context=ctx)


async def run_party(cfg):
    """Log in the leader, check nobody is already playing a follower (/who all), then
    log the followers in.  A follower who is online, or who /who can't confirm, is skipped."""
    log = logging.getLogger("hc")
    pc = cfg["party"]
    party = Party(pc["leader"])
    party.expected = {n for n in pc.get("members", []) if n.lower() != pc["leader"].lower()}
    party.forming = True
    party.guests = set(pc.get("guests", []))
    lcfg = char_cfg(cfg, pc["leader"])
    if pc.get("override"):
        lcfg["steps"] = pc["leader_steps"]
    else:
        lcfg["steps"] = lcfg.get("party_steps") or pc.get("leader_steps") or lcfg.get("steps", [])
    leader = HeadlessClient(lcfg)
    party.add(leader)
    tasks = [start(leader)]
    for _ in range(180):
        if leader.zone_ready and leader.me is not None or tasks[0].done():
            break
        await asyncio.sleep(0.5)
    if not leader.zone_ready:
        log.warning("party: the leader never got into a zone; no followers")
    else:
        await asyncio.sleep(3)
        for name in pc.get("members", []):
            if name.lower() == pc["leader"].lower():
                continue
            online = await who_online(leader, name)
            # online may be a link-dead session of ours from a stopped run: those drop
            # after a few minutes, so look again for a while before giving up on them
            waited = 0
            while online is True and waited < float(pc.get("wait_online_s", 360)):
                if waited == 0:
                    log.info("party: %s is online; checking again every 30 s (link-dead?)", name)
                await asyncio.sleep(30)
                waited += 30
                online = await who_online(leader, name)
            if online is not False:
                log.warning("party: %s %s; not logging in", name,
                            "is already online" if online else "could not be checked with /who")
                party.skipped.add(name)
                continue
            fcfg = char_cfg(cfg, name)
            if pc.get("override"):
                fcfg["steps"] = pc["follower_steps"]
            else:
                fcfg["steps"] = fcfg.get("party_steps") or pc.get("follower_steps") or [{"assist": {}}]
            fc = HeadlessClient(fcfg)
            party.add(fc)
            tasks.append(start(fc))
            await asyncio.sleep(5)
    party.forming = False
    results = await asyncio.gather(*tasks, return_exceptions=True)
    for c, r in zip(party.clients, results):
        if isinstance(r, Exception):
            log.error("party: %s stopped: %r", c.cfg["character"], r)


STOP_FILE = os.path.join(HERE, "STOP")
STOP_ONE = None  # STOP_<character>: ends just this character's run (the companion launcher)


async def watch_stop_file():
    """Create utils/headless_client/STOP to end a run early: every client camps out
    (a killed process leaves its characters link-dead on the server for minutes)."""
    while True:
        if STOP_ONE and os.path.exists(STOP_ONE):
            logging.getLogger("hc").info("%s found: camping out", os.path.basename(STOP_ONE))
            STOP.set()
            try:
                os.remove(STOP_ONE)
            except OSError:
                pass
            return
        if os.path.exists(STOP_FILE):
            logging.getLogger("hc").info("STOP file found: camping everyone out")
            STOP.set()
            try:
                os.remove(STOP_FILE)
            except OSError:
                pass
            return
        await asyncio.sleep(2)


async def with_stop_watch(coro):
    watcher = asyncio.ensure_future(watch_stop_file())
    try:
        return await coro
    finally:
        watcher.cancel()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", default=os.path.join(HERE, "config.local.json"))
    ap.add_argument("--minutes", type=float, help="how long to stay in zone (0 = forever)")
    ap.add_argument("--character", help="override the character name")
    ap.add_argument("--behaviour", choices=["stand", "goto", "wander"], help="override the behaviour")
    ap.add_argument("--verbose", action="store_true", help="also print every packet to the console")
    ap.add_argument("--steps", help='steps as JSON, e.g. [{"sell": {}}] (overrides the config)')
    ap.add_argument("--party", nargs="?", const="", default=None, metavar="LEADER,MEMBER,...",
                    help="run a party: the config's \"party\", or these names (the first one leads)")
    ap.add_argument("--rift", type=int, metavar="COUNT",
                    help="with --party: the leader runs COUNT rifts, the others follow it in")
    ap.add_argument("--invite", metavar="NAME,...",
                    help="with --party: real players the leader invites and waits for before a rift")
    ap.add_argument("--companion", metavar="OWNER",
                    help="follow and assist this real player; the owner makes gear, AA and loot calls")
    ap.add_argument("--tier", default="auto", help='with --rift: a tier, "max" (the deepest the leader may open) or "auto" (the bot picks)')
    args = ap.parse_args()

    with open(args.config, encoding="utf-8") as f:
        cfg = json.load(f)
    if args.party:
        names = [n.strip() for n in args.party.split(",") if n.strip()]
        cfg["party"] = {**cfg.get("party", {}), "leader": names[0], "members": names}
    if args.party is not None and not cfg.get("party"):
        ap.error("--party needs names or a \"party\" entry in the config")
    if args.invite:
        if args.party is None:
            ap.error("--invite needs --party")
        cfg["party"]["guests"] = [n.strip() for n in args.invite.split(",") if n.strip()]
    if args.rift:
        if args.party is None:
            ap.error("--rift needs --party")
        cfg["party"].update(override=True,
                            leader_steps=[{"rift": {"count": args.rift, "tier": args.tier}}],
                            follower_steps=[{"assist": {"hub": "thevoida", "waypoint": 80}}])
    if args.minutes is not None:
        cfg["stay_minutes"] = args.minutes
    if args.character:
        cfg["character"] = args.character
    # per-character settings, e.g. "characters": {"Merric": {"steps": [...]}}
    for name, over in (cfg.get("characters") or {}).items():
        if args.party is None and name.lower() == cfg["character"].lower():
            cfg.update(over)
    if args.behaviour:
        cfg["behaviour"] = args.behaviour
    if args.steps:
        cfg["steps"] = json.loads(args.steps)
    if args.companion:
        cfg["companion"] = args.companion
        cfg["steps"] = [{"assist": {}}]
        cfg.setdefault("stay_minutes", 0)
        if args.minutes is None:
            cfg["stay_minutes"] = 0

    log_dir = cfg.get("log_dir") or os.path.join(HERE, "logs")
    os.makedirs(log_dir, exist_ok=True)
    who = "party" if args.party is not None else cfg["character"]
    log_path = os.path.join(log_dir, f"{who}_{time.strftime('%Y%m%d_%H%M%S')}.log")

    fmt = logging.Formatter("%(asctime)s %(char)-8s %(name)-10s %(message)s" if args.party is not None
                            else "%(asctime)s %(name)-10s %(message)s")
    root = logging.getLogger()
    root.setLevel(logging.DEBUG)
    fh = logging.FileHandler(log_path, encoding="utf-8")
    fh.setFormatter(fmt)
    fh.setLevel(logging.DEBUG)
    fh.addFilter(CharFilter())
    root.addHandler(fh)
    ch = logging.StreamHandler()
    ch.setFormatter(fmt)
    ch.setLevel(logging.INFO)
    ch.addFilter(CharFilter())
    if not args.verbose:
        ch.addFilter(lambda r: r.name != "hc.packets")
    root.addHandler(ch)
    logging.getLogger("asyncio").setLevel(logging.WARNING)

    logging.getLogger("hc").info("packet log: %s", log_path)
    global STOP_ONE
    if args.party is None:
        STOP_ONE = os.path.join(HERE, f"STOP_{cfg['character']}")
        if os.path.exists(STOP_ONE):
            os.remove(STOP_ONE)
    try:
        if os.path.exists(STOP_FILE):
            os.remove(STOP_FILE)  # a leftover from an earlier stop
        asyncio.run(with_stop_watch(run_party(cfg) if args.party is not None else HeadlessClient(cfg).run()))
    except KeyboardInterrupt:
        logging.getLogger("hc").info("interrupted")
    except Exception as e:
        logging.getLogger("hc").exception("stopped: %s", e)
        return 1
    return 3 if cfg.get("owner_gone") else 0  # 3: a companion whose owner left


if __name__ == "__main__":
    sys.exit(main())
