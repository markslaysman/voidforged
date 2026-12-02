"""Grouping (RoF2 OP_GroupInvite / OP_GroupFollow / OP_GroupUpdate[B] / OP_GroupDisband*)
and the Party: several of our characters run in one process and share what each one
knows exactly (HP, mana, buffs, target), so a healer reads a member's HP straight from
that member's client instead of waiting on the server.

  invite:  inviter -> OP_GroupInvite {invitee[64], inviter[64], 5 x u32}       148 bytes
  accept:  invitee -> OP_GroupFollow {inviter[64], invitee[64], 6 x u32}       152 bytes
  joined:  OP_GroupUpdate 148 bytes (RoF2 GroupJoin_Struct, member name at 64), or the
           full list in OP_GroupUpdateB: u32, u32 count, leader\\0, then per member
           u32 index, name\\0, u16, u8, u32 level, 3 x u8, u32, u32
  left:    OP_GroupDisbandYou (we left / group gone), OP_GroupDisbandOther (name2 left)
"""

import asyncio
import logging
import struct
import time

log = logging.getLogger("hc.group")


def _name(b):
    return b.split(b"\x00")[0].decode("latin-1")


def _pad(s, n=64):
    return s.encode("latin-1")[:n - 1].ljust(n, b"\x00")


class Group:
    """The server's idea of our group, for one client."""

    def __init__(self, client):
        self.c = client
        self.members = set()   # names, ourselves included once grouped
        self.leader = ""
        self.accept_from = set()

    def register(self, ch):
        ch.handlers["OP_GroupInvite"] = self._on_invite
        ch.handlers["OP_GroupFollow"] = self._on_follow
        ch.handlers["OP_GroupUpdate"] = self._on_update
        ch.handlers["OP_GroupUpdateB"] = self._on_update_b
        ch.handlers["OP_GroupDisbandYou"] = self._on_disband_you
        ch.handlers["OP_GroupDisbandOther"] = self._on_disband_other

    @property
    def me(self):
        return self.c.cfg["character"]

    def has(self, name):
        return name.lower() in {m.lower() for m in self.members}

    # ------------------------------------------------------------ actions
    def invite(self, name):
        sp = self.c.spawn_by_name(name)
        if sp is not None:  # in case Character:GroupInvitesRequireTarget is on
            self.c.combat.target(sp.spawn_id)
        self.c.zone.send("OP_GroupInvite", _pad(name) + _pad(self.me) + b"\x00" * 20)
        log.info("group: invited %s", name)

    def leave(self):
        self.c.zone.send("OP_GroupDisband", _pad(self.me) + _pad(self.me) + b"\x00" * 20)

    # ------------------------------------------------------------ packets
    def _on_invite(self, p):
        if len(p) < 128:
            return
        inviter = _name(p[64:128])
        if inviter.lower() not in {n.lower() for n in self.accept_from}:
            log.info("group: %s invited us; not one of ours, ignoring", inviter)
            return
        self.c.zone.send("OP_GroupFollow", _pad(inviter) + _pad(self.me) + b"\x00" * 24)
        log.info("group: accepted %s's invite", inviter)

    def _on_follow(self, p):
        """The server telling the inviter that someone accepted."""
        if len(p) >= 128:
            self.members.update({_name(p[0:64]), _name(p[64:128])})
            self.leader = self.leader or _name(p[0:64])
            log.info("group: %s joined (%s)", _name(p[64:128]), ", ".join(sorted(self.members)))

    def _on_update(self, p):
        if len(p) >= 128:
            name = _name(p[64:128])
            if name:
                self.members.update({name, self.me})
                log.info("group: %s joined (%s)", name, ", ".join(sorted(self.members)))

    def _on_update_b(self, p):
        try:
            _, count = struct.unpack_from("<II", p, 0)
            i = 8
            end = p.index(b"\x00", i)
            leader = p[i:end].decode("latin-1")
            i = end + 1
            names = []
            for _ in range(min(count, 6)):
                i += 4
                end = p.index(b"\x00", i)
                names.append(p[i:end].decode("latin-1"))
                i = end + 1 + 2 + 1 + 4 + 3 + 4 + 4
        except (ValueError, struct.error) as e:
            log.debug("group: could not read the member list: %s", e)
            return
        self.leader, self.members = leader, set(names) | {self.me}
        log.info("group: leader %s, members %s", leader, ", ".join(sorted(self.members)))

    def _on_disband_you(self, p):
        self.members.clear()
        self.leader = ""
        log.info("group: we are no longer grouped")

    def _on_disband_other(self, p):
        if len(p) >= 128:
            name = _name(p[64:128])
            self.members.discard(name)
            log.info("group: %s left", name)


class Party:
    """Our characters running together.  The leader pulls; the others follow and assist."""

    def __init__(self, leader_name):
        self.leader_name = leader_name
        self.clients = []      # HeadlessClient, leader first once added
        self.target = None     # the spawn the leader is fighting
        self.expected = set()  # every name meant to join, logged in or not yet
        self.skipped = set()   # names that won't come (online elsewhere, or /who couldn't tell)
        self.forming = False   # run.py is still checking and logging in members
        self.guests = set()    # real players the leader invites and waits for (run.py --invite)
        self.wanted_rest = set()

    def add(self, client):
        self.clients.append(client)
        client.party = self
        names = {c.cfg["character"] for c in self.clients}
        for c in self.clients:
            c.group.accept_from = names - {c.cfg["character"]}

    @property
    def leader(self):
        return next((c for c in self.clients if c.cfg["character"].lower() == self.leader_name.lower()), None)

    def members(self, zone_name=None):
        """Our clients that are in zone (and, if given, in that zone)."""
        return [c for c in self.clients if c.me is not None and c.zone_ready
                and (zone_name is None or c.zone_name == zone_name)]

    def others(self, client):
        return [c for c in self.members(client.zone_name) if c is not client]

    def drop_stale(self, leader):
        """The leader keeps the list it last heard.  When the group breaks while the leader
        is between zones (the server disbands it as the leader zones out of a rift), the
        disband reaches only the members still in that zone, so the leader still lists
        everyone.  If one of our own followers knows it is ungrouped while the leader lists
        it, the leader's list is stale: forget it all, so everyone (guests too) is invited again."""
        g = leader.group
        for o in self.clients:
            if o is leader or o.me is None:
                continue
            name = o.cfg["character"]
            if g.has(name) and not o.group.members:
                log.info("group: %s is not grouped any more; inviting everyone again", name)
                g.members.clear()
                g.leader = ""
                return True
        return False


class RemoteLeader:
    """A real player we follow (companion mode): what the assist step needs of a leader,
    read from our own view of the zone."""

    def __init__(self, client, name):
        self.c = client
        self.cfg = {"character": name}

    @property
    def spawn(self):
        sp = self.c.spawn_by_name(self.cfg["character"])
        return sp if sp is not None and not sp.npc else None

    @property
    def me(self):
        return self.spawn

    @property
    def pos(self):
        sp = self.spawn
        return (sp.x, sp.y, sp.z) if sp else self.c.pos

    @property
    def zone_name(self):
        return self.c.zone_name if self.spawn is not None else None


class CompanionParty(Party):
    """Companion mode: we follow a real player (the GM's #companion command).  The owner
    leads; we fight what the owner (or anything hitting the group) fights."""

    def __init__(self, client, owner):
        super().__init__(owner)
        self.owner = owner
        self.clients = [client]
        client.party = self
        client.group.accept_from = {owner}
        self.guests = {owner}
        self._leader = RemoteLeader(client, owner)
        self.c = client

    @property
    def leader(self):
        return self._leader

    @property
    def target(self):
        """The mob the owner hit last (15 s), else one hitting a group member."""
        c = self.c
        cb = c.combat
        now = time.monotonic()
        lead = self._leader.spawn
        ids = {lead.spawn_id} if lead else set()
        group_ids = set()
        for name in c.group.members:
            sp = c.spawn_by_name(name)
            if sp is not None and not sp.npc:
                group_ids.add(sp.spawn_id)
        best = None
        for src, (tgt, t) in cb.hits_by.items():
            if now - t > 15:
                continue
            if src in ids:
                mob = c.spawns.get(tgt)  # the owner's swing or spell
            elif tgt in group_ids or tgt in ids:
                mob = c.spawns.get(src)  # a mob hitting one of us
            else:
                continue
            if mob is not None and mob.npc and mob.spawn_id not in cb.dead and not mob.pet_owner:
                if best is None or t > best[0]:
                    best = (t, mob)
        return best[1] if best else None

    @target.setter
    def target(self, value):
        pass  # only an in-process leader sets it

    def drop_stale(self, leader):
        return False


WHOALL_NO_RESULTS = 5029  # "There are no players in EverQuest that match those who filters."
ANY = 0xFFFF               # the server's "no filter" value (a full 0xFFFFFFFF filters everyone out)


async def _who(client, name, timeout):
    """/who all <name>: True found, False not found, None no answer."""
    fut = asyncio.get_running_loop().create_future()

    def on_who(p):
        if not fut.done():
            count = struct.unpack_from("<I", p, 60)[0] if len(p) >= 64 else 0
            fut.set_result(count > 0 and (name.lower().encode("latin-1") + b"\x00") in p.lower())

    def on_simple(p):
        if len(p) >= 4 and struct.unpack_from("<I", p, 0)[0] == WHOALL_NO_RESULTS and not fut.done():
            fut.set_result(False)
    h = client.zone.handlers
    old_simple = h.get("OP_SimpleMessage")

    def simple(p):
        on_simple(p)
        if old_simple:
            old_simple(p)
    h["OP_WhoAllResponse"] = on_who
    h["OP_SimpleMessage"] = simple
    # RoF2 Who_All_Struct: whom[64], 64 unknown bytes, then race, class, level low/high,
    # gm lookup, guild, type (3 = /who all)
    req = _pad(name) + bytes(64) + struct.pack("<7I", ANY, ANY, ANY, ANY, ANY, ANY, 3)
    client.zone.send("OP_WhoAllRequest", req)
    try:
        return await asyncio.wait_for(fut, timeout)
    except asyncio.TimeoutError:
        return None
    finally:
        h.pop("OP_WhoAllResponse", None)
        if old_simple:
            h["OP_SimpleMessage"] = old_simple
        else:
            h.pop("OP_SimpleMessage", None)


async def who_online(client, name, timeout=5.0):
    """True if /who all finds name online, False if not, None if we can't tell.  The check
    first looks for ourselves: if it can't see us, a "not found" would prove nothing."""
    me = await _who(client, client.cfg["character"], timeout)
    if me is not True:
        return None
    return await _who(client, name, timeout)
