"""Read-only copy of one Discord bug report channel, kept on the box so it can be read with plain file tools.

It never posts, reacts or changes anything in Discord. On start it fills in every post it hasn't saved yet (the
channel, its threads, or a forum channel's posts), then saves new posts and edits as they arrive.

Output (OUT_DIR, default /out):
    reports.jsonl     one JSON object per line: kind (post/edit/delete), message id, time (UTC), author,
                      where (channel or thread/forum post title), text, attachment file names, jump link
    attachments/      screenshots and files, named <message id>_<file name> (each up to MAX_ATTACHMENT bytes)
    latest.txt        the last 50 posts as plain text, newest last

Settings come from the environment: DISCORD_TOKEN, DISCORD_BUG_CHANNEL_ID, OUT_DIR.
The bot needs View Channel + Read Message History on that channel and the Message Content intent.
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
REPORTS = os.path.join(OUT_DIR, "reports.jsonl")
ATTACH_DIR = os.path.join(OUT_DIR, "attachments")
LATEST = os.path.join(OUT_DIR, "latest.txt")
MAX_ATTACHMENT = 15 * 1024 * 1024
SAFE_NAME = re.compile(r"[^A-Za-z0-9._-]")


class BugReader(discord.Client):
    def __init__(self, channel_id: int):
        intents = discord.Intents.none()
        intents.guilds = True
        intents.guild_messages = True
        intents.message_content = True
        super().__init__(intents=intents)
        self.channel_id = channel_id
        self.saved = set()
        self.latest = deque(maxlen=50)
        self.lock = asyncio.Lock()
        self.backfilled = False
        self.load_saved()

    def load_saved(self):
        if not os.path.exists(REPORTS):
            return
        with open(REPORTS, encoding="utf-8") as f:
            for line in f:
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue
                if rec.get("kind") == "post":
                    self.saved.add(rec["id"])
                    self.latest.append(rec)

    def watched(self, channel) -> bool:
        if channel is None:
            return False
        return channel.id == self.channel_id or getattr(channel, "parent_id", None) == self.channel_id

    async def save_attachments(self, message) -> list:
        names = []
        for a in message.attachments:
            name = f"{message.id}_{SAFE_NAME.sub('_', a.filename)}"
            path = os.path.join(ATTACH_DIR, name)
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

    async def record(self, message, kind: str):
        rec = {
            "kind": kind,
            "id": message.id,
            "time": message.created_at.astimezone(timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC"),
            "author": message.author.display_name if message.author else "?",
            "where": getattr(message.channel, "name", "?"),
            "text": message.content,
            "attachments": await self.save_attachments(message),
            "link": message.jump_url,
        }
        if kind == "edit" and message.edited_at:
            rec["edited"] = message.edited_at.astimezone(timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
        async with self.lock:
            with open(REPORTS, "a", encoding="utf-8") as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            if kind == "post":
                self.saved.add(message.id)
                self.latest.append(rec)
                self.write_latest()

    def write_latest(self):
        lines = []
        for r in self.latest:
            files = f"  [files: {', '.join(r['attachments'])}]" if r["attachments"] else ""
            lines.append(f"{r['time']}  #{r['where']}  {r['author']}: {r['text']}{files}")
        tmp = LATEST + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        os.replace(tmp, LATEST)

    async def backfill_one(self, channel) -> int:
        count = 0
        async for message in channel.history(limit=None, oldest_first=True):
            if message.id not in self.saved and not message.author.bot:
                await self.record(message, "post")
                count += 1
        return count

    async def backfill(self):
        channel = self.get_channel(self.channel_id) or await self.fetch_channel(self.channel_id)
        sources = []
        if isinstance(channel, discord.TextChannel):
            sources.append(channel)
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
                total += await self.backfill_one(src)
            except discord.Forbidden:
                log.warning("no access to %s", getattr(src, "name", src.id))
        log.info("backfill done: %d new posts from %d places in #%s", total, len(sources), channel.name)

    async def on_ready(self):
        log.info("logged in as %s", self.user)
        if self.backfilled:
            return
        self.backfilled = True
        try:
            await self.backfill()
        except discord.HTTPException as e:
            log.error("backfill failed: %s", e)

    async def on_message(self, message):
        if self.watched(message.channel) and not message.author.bot and message.id not in self.saved:
            await self.record(message, "post")

    async def on_message_edit(self, before, after):
        if self.watched(after.channel) and not after.author.bot and before.content != after.content:
            await self.record(after, "edit")

    async def on_raw_message_delete(self, payload):
        channel = self.get_channel(payload.channel_id)
        if payload.message_id in self.saved and self.watched(channel):
            async with self.lock:
                with open(REPORTS, "a", encoding="utf-8") as f:
                    f.write(json.dumps({"kind": "delete", "id": payload.message_id}) + "\n")


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    token = os.environ.get("DISCORD_TOKEN", "")
    channel = os.environ.get("DISCORD_BUG_CHANNEL_ID", "")
    if not token or not channel.isdigit():
        log.warning("DISCORD_TOKEN or DISCORD_BUG_CHANNEL_ID not set, idling")
        while True:
            time.sleep(3600)
    os.makedirs(ATTACH_DIR, exist_ok=True)
    BugReader(int(channel)).run(token, log_handler=None)


if __name__ == "__main__":
    main()
