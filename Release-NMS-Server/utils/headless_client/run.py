#!/usr/bin/env python3
"""Run one headless character: log in, zone in, stay connected.

    python run.py                      # uses config.local.json
    python run.py --config other.json --minutes 15
    python run.py --behaviour wander   # walk around on the zone's navmesh

Copy config.example.json to config.local.json (gitignored) and fill it in.
Every packet is written to logs/<character>_<time>.log.
"""

import argparse
import asyncio
import json
import logging
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from hc.client import HeadlessClient  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", default=os.path.join(HERE, "config.local.json"))
    ap.add_argument("--minutes", type=float, help="how long to stay in zone (0 = forever)")
    ap.add_argument("--character", help="override the character name")
    ap.add_argument("--behaviour", choices=["stand", "goto", "wander"], help="override the behaviour")
    ap.add_argument("--verbose", action="store_true", help="also print every packet to the console")
    args = ap.parse_args()

    with open(args.config, encoding="utf-8") as f:
        cfg = json.load(f)
    if args.minutes is not None:
        cfg["stay_minutes"] = args.minutes
    if args.character:
        cfg["character"] = args.character
    # per-character settings, e.g. "characters": {"Merric": {"steps": [...]}}
    for name, over in (cfg.get("characters") or {}).items():
        if name.lower() == cfg["character"].lower():
            cfg.update(over)
    if args.behaviour:
        cfg["behaviour"] = args.behaviour

    log_dir = cfg.get("log_dir") or os.path.join(HERE, "logs")
    os.makedirs(log_dir, exist_ok=True)
    log_path = os.path.join(log_dir, f"{cfg['character']}_{time.strftime('%Y%m%d_%H%M%S')}.log")

    fmt = logging.Formatter("%(asctime)s %(name)-10s %(message)s")
    root = logging.getLogger()
    root.setLevel(logging.DEBUG)
    fh = logging.FileHandler(log_path, encoding="utf-8")
    fh.setFormatter(fmt)
    fh.setLevel(logging.DEBUG)
    root.addHandler(fh)
    ch = logging.StreamHandler()
    ch.setFormatter(fmt)
    ch.setLevel(logging.INFO)
    if not args.verbose:
        ch.addFilter(lambda r: r.name != "hc.packets")
    root.addHandler(ch)
    logging.getLogger("asyncio").setLevel(logging.WARNING)

    logging.getLogger("hc").info("packet log: %s", log_path)
    try:
        asyncio.run(HeadlessClient(cfg).run())
    except KeyboardInterrupt:
        logging.getLogger("hc").info("interrupted")
    except Exception as e:
        logging.getLogger("hc").exception("stopped: %s", e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
