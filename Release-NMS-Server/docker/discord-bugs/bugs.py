"""Read-only copies of Discord channels (bug reports, suggestions), kept on the box so they can be read with plain
file tools.

It never posts, reacts or changes anything in Discord. On start it fills in every post it hasn't saved yet (each
channel, its threads, or a forum channel's posts), then saves new posts and edits as they arrive.

Output, per channel, in OUT_DIR/<folder> (the bug channel's folder is OUT_DIR itself, where it has always been):
    reports.jsonl     one JSON object per line: kind (post/edit/delete), message id, time (UTC), author,
                      where (channel or thread/forum post title), text, attachment file names, jump link
    attachments/      screenshots and files, named <message id>_<file name> (each up to MAX_ATTACHMENT bytes)
    latest.txt        the last 50 posts as plain text, newest last

Settings come from the environment:
    DISCORD_TOKEN
    DISCORD_BUG_CHANNEL_ID      bug reports, saved in OUT_DIR
    DISCORD_CHANNELS            more channels as folder:id[,folder:id...], e.g. suggestions:1234
    OUT_DIR
The bot needs View Channel + Read Message History on each channel and the Message Content intent.
"""
import asyncio
import json
import logging
import os
import re
import time
from collections import deque
from datetime import timezone

import discord

log = logging.getLogger("bugs")

OUT_DIR = os.environ.get("OUT_DIR", "/out")
MAX_ATTACHMENT = 15 * 1024 * 1024
SAFE_NAME = re.compile(r"[^A-Za-z0-9._-]")


def utc(dt) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")


class ChannelStore:
    """The saved copy of one channel"""

    def __init__(self, label: str, folder: str):
        self.label = label
        self.reports = os.path.join(folder, "reports.jsonl")
        self.attach_dir = os.path.join(folder, "attachments")
        self.latest_path = os.path.join(folder, "latest.txt")
        self.saved = set()
        self.latest = deque(maxlen=50)
        os.makedirs(self.attach_dir, exist_ok=True)
        if os.path.exists(self.reports):
            with open(self.reports, encoding="utf-8") as f:
                for line in f:
                    try:
                        rec = json.loads(line)
                    except ValueError:
                        continue
                    if rec.get("kind") == "post":
                        self.saved.add(rec["id"])
                        self.latest.append(rec)

    def append(self, rec: dict):
        with open(self.reports, "a", encoding="utf-8") as f:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        if rec["kind"] == "post":
            self.saved.add(rec["id"])
            self.latest.append(rec)
            self.write_latest()

    def write_latest(self):
        lines = []
        for r in self.latest:
            files = f"  [files: {', '.join(r['attachments'])}]" if r["attachments"] else ""
            lines.append(f"{r['time']}  #{r['where']}  {r['author']}: {r['text']}{files}")
        tmp = self.latest_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        os.replace(tmp, self.latest_path)


class ChannelReader(discord.Client):
    def __init__(self, stores: dict):
        intents = discord.Intents.none()
        intents.guilds = True
        intents.guild_messages = True
        intents.message_content = True
        super().__init__(intents=intents)
        self.stores = stores  # channel id -> ChannelStore
        self.lock = asyncio.Lock()
        self.backfilled = False

    def store_for(self, channel):
        if channel is None:
            return None
        return self.stores.get(channel.id) or self.stores.get(getattr(channel, "parent_id", None))

    async def save_attachments(self, store, message) -> list:
        names = []
        for a in message.attachments:
            name = f"{message.id}_{SAFE_NAME.sub('_', a.filename)}"
            path = os.path.join(store.attach_dir, name)
            if a.size > MAX_ATTACHMENT:
                names.append(f"(too big, not saved) {a.filename}")
                continue
            if not os.path.exists(path):
                try:
                    await a.save(path)
                except (discord.HTTPException, OSError) as e:
                    log.warning("attachment %s: %s", a.filename, e)
                    names.append(f"(download failed) {a.filename}")
                    continue
            names.append(name)
        return names

    async def record(self, store, message, kind: str):
        rec = {
            "kind": kind,
            "id": message.id,
            "time": utc(message.created_at),
            "author": message.author.display_name if message.author else "?",
            "where": getattr(message.channel, "name", "?"),
            "text": message.content,
            "attachments": await self.save_attachments(store, message),
            "link": message.jump_url,
        }
        if kind == "edit" and message.edited_at:
            rec["edited"] = utc(message.edited_at)
        async with self.lock:
            store.append(rec)

    async def backfill(self, channel_id: int, store):
        channel = self.get_channel(channel_id) or await self.fetch_channel(channel_id)
        sources = [channel] if isinstance(channel, discord.TextChannel) else []
        threads = list(getattr(channel, "threads", []))
        try:
            async for t in channel.archived_threads(limit=None):
                threads.append(t)
        except (discord.Forbidden, AttributeError):
            pass
        sources.extend(threads)
        total = 0
        for src in sources:
            try:
                async for message in src.history(limit=None, oldest_first=True):
                    if message.id not in store.saved and not message.author.bot:
                        await self.record(store, message, "post")
                        total += 1
            except discord.Forbidden:
                log.warning("no access to %s", getattr(src, "name", src.id))
        log.info("%s: backfill done, %d new posts from %d places in #%s", store.label, total, len(sources), channel.name)

    async def on_ready(self):
        log.info("logged in as %s", self.user)
        if self.backfilled:
            return
        self.backfilled = True
        for channel_id, store in self.stores.items():
            try:
                await self.backfill(channel_id, store)
            except discord.HTTPException as e:
                log.error("%s: backfill failed: %s", store.label, e)

    async def on_message(self, message):
        store = self.store_for(message.channel)
        if store and not message.author.bot and message.id not in store.saved:
            await self.record(store, message, "post")

    async def on_message_edit(self, before, after):
        store = self.store_for(after.channel)
        if store and not after.author.bot and before.content != after.content:
            await self.record(store, after, "edit")

    async def on_raw_message_delete(self, payload):
        store = self.store_for(self.get_channel(payload.channel_id))
        if store and payload.message_id in store.saved:
            async with self.lock:
                store.append({"kind": "delete", "id": payload.message_id})


def channels_from_env() -> dict:
    stores = {}
    bug = os.environ.get("DISCORD_BUG_CHANNEL_ID", "").strip()
    if bug.isdigit():
        stores[int(bug)] = ChannelStore("bugs", OUT_DIR)
    for entry in os.environ.get("DISCORD_CHANNELS", "").split(","):
        folder, _, cid = entry.strip().partition(":")
        folder = SAFE_NAME.sub("_", folder)
        if folder and cid.strip().isdigit():
            stores[int(cid)] = ChannelStore(folder, os.path.join(OUT_DIR, folder))
    return stores


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    token = os.environ.get("DISCORD_TOKEN", "")
    stores = channels_from_env() if token else {}
    if not stores:
        log.warning("DISCORD_TOKEN or a channel id not set, idling")
        while True:
            time.sleep(3600)
    ChannelReader(stores).run(token, log_handler=None)


if __name__ == "__main__":
    main()
