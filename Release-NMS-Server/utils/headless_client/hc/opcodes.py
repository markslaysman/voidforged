"""Opcode tables, read from the same .conf files the server loads."""

import os
import re

_HERE = os.path.dirname(os.path.abspath(__file__))
_REPO = os.path.normpath(os.path.join(_HERE, "..", "..", ".."))
DEFAULT_ZONE_CONF = os.path.join(_REPO, "utils", "patches", "patch_RoF2.conf")
DEFAULT_LOGIN_CONF = os.path.join(_REPO, "loginserver", "login_util", "login_opcodes_sod.conf")


class OpcodeTable:
    def __init__(self, path):
        self.by_name = {}
        self.by_value = {}
        line_re = re.compile(r"^\s*(OP_\w+)\s*=\s*(0x[0-9a-fA-F]+)")
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                m = line_re.match(line)
                if not m:
                    continue
                name, value = m.group(1), int(m.group(2), 16)
                self.by_name[name] = value
                if value and value not in self.by_value:
                    self.by_value[value] = name

    def __getitem__(self, name):
        value = self.by_name[name]
        if value == 0:
            raise KeyError(f"{name} has no RoF2 opcode")
        return value

    def name(self, value):
        return self.by_value.get(value, f"OP_Unknown_0x{value:04x}")
