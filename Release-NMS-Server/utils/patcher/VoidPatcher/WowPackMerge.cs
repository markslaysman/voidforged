using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

namespace VoidPatcher
{
	// ---- A player's own merged WoW creature pack (made on their PC by zonekit/az_dungeon_pack.py, never shipped)
	// The pack folder can hold archives\patch-zz-local.MPQ: the creature tables Hailstone reads (it reads ONE copy of
	// each, and that file wins over our patch-voidforged.MPQ). Its rows are the player's WoW rows (display ids below
	// 70000, model ids below 20000) plus a copy of ours (display 70000+, model 20000+). When a patch changes our tables,
	// that copy goes stale and our races draw the wrong creatures, so after patching we rebuild it:
	//   the player's WoW rows, taken from the merged file itself (nothing is read from or sent anywhere else)
	//   + our rows, from the patch-voidforged.MPQ just installed.
	// Every other file in it is kept byte for byte. The old file is kept as patch-zz-local.MPQ.bak; on any problem
	// the old one stays and the log says so. Players without the file: nothing happens.
	static class WowPackMerge
	{
		public const uint DisplayOffset = 70000, ModelOffset = 20000;
		const string Cdi = "DBFilesClient\\CreatureDisplayInfo.dbc", Cmd = "DBFilesClient\\CreatureModelData.dbc";
		// String fields (WotLK 3.3.5 layouts): CreatureDisplayInfo skins 6-8 + portrait 9, CreatureModelData model 2
		static readonly int[] CdiStrings = { 6, 7, 8, 9 }, CmdStrings = { 2 };

		// Returns a log line, or null when there was nothing to do
		public static string Run(string packDir)
		{
			var local = Path.Combine(packDir, "archives", "patch-zz-local.MPQ");
			var oursPath = Path.Combine(packDir, "archives", "patch-voidforged.MPQ");
			if (!File.Exists(local) || !File.Exists(oursPath)) {
				return null;
			}

			try {
				var ours = Mpq.Read(oursPath);
				var theirs = Mpq.Read(local);
				if (!ours.ContainsKey(Cdi) || !ours.ContainsKey(Cmd) || !theirs.ContainsKey(Cdi) || !theirs.ContainsKey(Cmd)) {
					return "Your own creature pack (patch-zz-local.MPQ) was left as it is: its creature tables were not found.";
				}

				var cdi = Merge(Dbc.Parse(theirs[Cdi]), Dbc.Parse(ours[Cdi]), CdiStrings,
					new Dictionary<int, uint> { [0] = DisplayOffset, [1] = ModelOffset });
				var cmd = Merge(Dbc.Parse(theirs[Cmd]), Dbc.Parse(ours[Cmd]), CmdStrings,
					new Dictionary<int, uint> { [0] = ModelOffset });
				if (cdi.SequenceEqual(theirs[Cdi]) && cmd.SequenceEqual(theirs[Cmd])) {
					return null;
				}

				var files = new Dictionary<string, byte[]>(theirs) { [Cdi] = cdi, [Cmd] = cmd };
				files.Remove("(listfile)");
				var tmp = local + ".new";
				Mpq.Write(tmp, files);
				// read it back before it replaces anything
				var check = Mpq.Read(tmp);
				if (!check[Cdi].SequenceEqual(cdi) || !check[Cmd].SequenceEqual(cmd) || check.Count != theirs.Count) {
					File.Delete(tmp);
					throw new InvalidDataException("the rebuilt file did not read back the same");
				}

				File.Copy(local, local + ".bak", true);
				File.Copy(tmp, local, true);
				File.Delete(tmp);
				return "Updated your own creature pack (patch-zz-local.MPQ) with the new Voidforged creatures. " +
					"The old one is kept as patch-zz-local.MPQ.bak.";
			} catch (Exception ex) {
				try { File.Delete(local + ".new"); } catch { }
				return "Could not update your own creature pack (patch-zz-local.MPQ): " + ex.Message +
					". It was left as it was; some Voidforged creatures may look wrong until you run az_dungeon_pack again.";
			}
		}

		// The player's rows (ids below the offsets) + ours (moved up if an older pack still has low ids)
		static byte[] Merge(Dbc theirs, Dbc ours, int[] stringFields, Dictionary<int, uint> idFields)
		{
			if (theirs.Fields != ours.Fields || theirs.RecordSize != ours.RecordSize) {
				throw new InvalidDataException("table layouts differ");
			}

			uint idLimit = idFields[0];
			var rows = new List<(Dbc from, byte[] rec)>();
			rows.AddRange(theirs.Records.Where(r => BitConverter.ToUInt32(r, 0) < idLimit).Select(r => (theirs, r)));
			foreach (var r0 in ours.Records) {
				var r = (byte[])r0.Clone();
				foreach (var kv in idFields) {
					uint v = BitConverter.ToUInt32(r, kv.Key * 4);
					if (v > 0 && v < kv.Value) {
						BitConverter.GetBytes(v + kv.Value).CopyTo(r, kv.Key * 4);
					}
				}

				rows.Add((ours, r));
			}

			// one new string block, so old copies of our strings don't pile up patch after patch
			var strings = new MemoryStream();
			strings.WriteByte(0);
			var at = new Dictionary<string, uint> { [""] = 0 };
			var outRecs = new List<byte[]>();
			foreach (var (from, rec) in rows) {
				var r = (byte[])rec.Clone();
				foreach (int f in stringFields) {
					var s = from.String(BitConverter.ToUInt32(r, f * 4));
					if (!at.TryGetValue(s, out uint off)) {
						off = (uint)strings.Length;
						at[s] = off;
						var b = Encoding.GetEncoding(28591).GetBytes(s);
						strings.Write(b, 0, b.Length);
						strings.WriteByte(0);
					}

					BitConverter.GetBytes(off).CopyTo(r, f * 4);
				}

				outRecs.Add(r);
			}

			return Dbc.Build(theirs.Fields, theirs.RecordSize, outRecs, strings.ToArray());
		}
	}

	class Dbc
	{
		public uint Fields, RecordSize;
		public List<byte[]> Records = new List<byte[]>();
		public byte[] Strings;

		public static Dbc Parse(byte[] b)
		{
			if (b.Length < 20 || b[0] != 'W' || b[1] != 'D' || b[2] != 'B' || b[3] != 'C') {
				throw new InvalidDataException("not a DBC table");
			}

			var d = new Dbc();
			uint n = BitConverter.ToUInt32(b, 4);
			d.Fields = BitConverter.ToUInt32(b, 8);
			d.RecordSize = BitConverter.ToUInt32(b, 12);
			uint ss = BitConverter.ToUInt32(b, 16);
			if (20 + (long)n * d.RecordSize + ss != b.Length) {
				throw new InvalidDataException("DBC size mismatch");
			}

			for (int i = 0; i < n; i++) {
				var r = new byte[d.RecordSize];
				Buffer.BlockCopy(b, 20 + i * (int)d.RecordSize, r, 0, r.Length);
				d.Records.Add(r);
			}

			d.Strings = new byte[ss];
			Buffer.BlockCopy(b, 20 + (int)(n * d.RecordSize), d.Strings, 0, (int)ss);
			return d;
		}

		public string String(uint off)
		{
			if (off == 0 || off >= Strings.Length) {
				return "";
			}

			int end = Array.IndexOf(Strings, (byte)0, (int)off);
			if (end < 0) end = Strings.Length;
			return Encoding.GetEncoding(28591).GetString(Strings, (int)off, end - (int)off);
		}

		public static byte[] Build(uint fields, uint recordSize, List<byte[]> recs, byte[] strings)
		{
			var ms = new MemoryStream();
			ms.Write(Encoding.ASCII.GetBytes("WDBC"), 0, 4);
			foreach (uint v in new[] { (uint)recs.Count, fields, recordSize, (uint)strings.Length }) {
				ms.Write(BitConverter.GetBytes(v), 0, 4);
			}

			foreach (var r in recs) ms.Write(r, 0, r.Length);
			ms.Write(strings, 0, strings.Length);
			return ms.ToArray();
		}
	}

	// MPQ v1 as zonekit's mpq_write makes it (and Hailstone reads it): plain hash/block tables, every file one unit,
	// stored or zlib. Anything else is refused, so a file we don't understand is never rewritten.
	static class Mpq
	{
		static readonly uint[] Crypt = BuildCrypt();

		static uint[] BuildCrypt()
		{
			var t = new uint[0x500];
			uint seed = 0x00100001;
			for (int i = 0; i < 0x100; i++) {
				for (int j = 0, k = i; j < 5; j++, k += 0x100) {
					seed = (seed * 125 + 3) % 0x2AAAAB; uint a = (seed & 0xFFFF) << 16;
					seed = (seed * 125 + 3) % 0x2AAAAB; uint b = seed & 0xFFFF;
					t[k] = a | b;
				}
			}

			return t;
		}

		static uint Hash(string name, uint kind)
		{
			uint s1 = 0x7FED7FED, s2 = 0xEEEEEEEE;
			foreach (char c0 in name.ToUpperInvariant().Replace('/', '\\')) {
				uint c = c0;
				s1 = Crypt[kind * 0x100 + c] ^ (s1 + s2);
				s2 = c + s1 + s2 + (s2 << 5) + 3;
			}

			return s1;
		}

		static uint[] Decrypt(byte[] data, int at, int words, uint key)
		{
			var o = new uint[words];
			uint seed = 0xEEEEEEEE;
			for (int i = 0; i < words; i++) {
				seed += Crypt[0x400 + (key & 0xFF)];
				uint v = BitConverter.ToUInt32(data, at + i * 4) ^ (key + seed);
				key = ((~key << 0x15) + 0x11111111) | (key >> 0x0B);
				seed = v + seed + (seed << 5) + 3;
				o[i] = v;
			}

			return o;
		}

		static byte[] Encrypt(uint[] words, uint key)
		{
			var o = new byte[words.Length * 4];
			uint seed = 0xEEEEEEEE;
			for (int i = 0; i < words.Length; i++) {
				seed += Crypt[0x400 + (key & 0xFF)];
				uint v = words[i];
				BitConverter.GetBytes(v ^ (key + seed)).CopyTo(o, i * 4);
				key = ((~key << 0x15) + 0x11111111) | (key >> 0x0B);
				seed = v + seed + (seed << 5) + 3;
			}

			return o;
		}

		public static Dictionary<string, byte[]> Read(string path)
		{
			var b = File.ReadAllBytes(path);
			if (b.Length < 32 || BitConverter.ToUInt32(b, 0) != 0x1A51504D) {
				throw new InvalidDataException(Path.GetFileName(path) + " is not an MPQ archive");
			}

			uint htPos = BitConverter.ToUInt32(b, 16), btPos = BitConverter.ToUInt32(b, 20);
			int htSize = (int)BitConverter.ToUInt32(b, 24), btSize = (int)BitConverter.ToUInt32(b, 28);
			if (BitConverter.ToUInt16(b, 12) != 0 || htPos + htSize * 16L > b.Length || btPos + btSize * 16L > b.Length) {
				throw new InvalidDataException(Path.GetFileName(path) + " has an MPQ layout this patcher does not read");
			}

			var ht = Decrypt(b, (int)htPos, htSize * 4, Hash("(hash table)", 3));
			var bt = Decrypt(b, (int)btPos, btSize * 4, Hash("(block table)", 3));

			byte[] Get(string name)
			{
				uint h0 = Hash(name, 0), h1 = Hash(name, 1), h2 = Hash(name, 2);
				for (int n = 0, i = (int)(h0 % (uint)htSize); n < htSize; n++, i = (i + 1) % htSize) {
					uint blk = ht[i * 4 + 3];
					if (blk == 0xFFFFFFFF) return null;
					if (ht[i * 4] != h1 || ht[i * 4 + 1] != h2 || blk >= btSize) continue;
					uint pos = bt[blk * 4], csize = bt[blk * 4 + 1], fsize = bt[blk * 4 + 2], flags = bt[blk * 4 + 3];
					if ((flags & 0x80000000) == 0) return null;
					if ((flags & ~0x81000200u) != 0 || (flags & 0x01000000) == 0) {
						throw new InvalidDataException(name + ": MPQ storage this patcher does not read");
					}

					var raw = new byte[csize];
					Buffer.BlockCopy(b, (int)pos, raw, 0, (int)csize);
					if ((flags & 0x200) == 0 || csize == fsize) return raw;
					if (raw[0] != 0x02) throw new InvalidDataException(name + ": not zlib compressed");
					using (var z = new DeflateStream(new MemoryStream(raw, 3, raw.Length - 3), CompressionMode.Decompress))
					using (var o = new MemoryStream()) {
						z.CopyTo(o);
						if (o.Length != fsize) throw new InvalidDataException(name + ": wrong size after unpacking");
						return o.ToArray();
					}
				}

				return null;
			}

			var list = Get("(listfile)") ?? throw new InvalidDataException(Path.GetFileName(path) + " has no file list");
			var files = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
			foreach (var name in Encoding.ASCII.GetString(list).Split(new[] { '\r', '\n', ';' }, StringSplitOptions.RemoveEmptyEntries)) {
				var data = Get(name.Trim()) ?? throw new InvalidDataException(name + " is listed but missing");
				files[name.Trim()] = data;
			}

			files["(listfile)"] = list;
			return files;
		}

		// Port of zonekit ryzom_m2.mpq_write: zlib (level 9) when smaller, else stored
		public static void Write(string path, Dictionary<string, byte[]> input)
		{
			var files = new Dictionary<string, byte[]>(input);
			var sorted = files.Keys.OrderBy(k => k, StringComparer.Ordinal).ToList();
			files["(listfile)"] = Encoding.ASCII.GetBytes(string.Join("\r\n", sorted) + "\r\n");
			var names = files.Keys.ToList();
			int size = 16;
			while (size < names.Count * 2) size *= 2;
			var body = new MemoryStream();
			var blocks = new List<uint[]>();
			foreach (var n in names) {
				uint at = 32 + (uint)body.Length;
				var raw = files[n];
				var packed = Zlib(raw);
				if (packed.Length < raw.Length) {
					body.Write(packed, 0, packed.Length);
					blocks.Add(new[] { at, (uint)packed.Length, (uint)raw.Length, 0x81000200u });
				} else {
					body.Write(raw, 0, raw.Length);
					blocks.Add(new[] { at, (uint)raw.Length, (uint)raw.Length, 0x81000000u });
				}
			}

			var ht = Enumerable.Repeat(0xFFFFFFFFu, size * 4).ToArray();
			for (int bi = 0; bi < names.Count; bi++) {
				int i = (int)(Hash(names[bi], 0) % (uint)size);
				while (ht[i * 4 + 3] != 0xFFFFFFFF) i = (i + 1) % size;
				ht[i * 4] = Hash(names[bi], 1);
				ht[i * 4 + 1] = Hash(names[bi], 2);
				ht[i * 4 + 2] = 0;               // locale 0, platform 0
				ht[i * 4 + 3] = (uint)bi;
			}

			var bt = blocks.SelectMany(x => x).ToArray();
			uint htPos = 32 + (uint)body.Length, btPos = htPos + (uint)size * 16, total = btPos + (uint)bt.Length * 4;
			using (var fo = new FileStream(path, FileMode.Create, FileAccess.Write)) {
				var head = new MemoryStream();
				head.Write(BitConverter.GetBytes(0x1A51504Du), 0, 4);
				head.Write(BitConverter.GetBytes(32u), 0, 4);
				head.Write(BitConverter.GetBytes(total), 0, 4);
				head.Write(BitConverter.GetBytes((ushort)0), 0, 2);
				head.Write(BitConverter.GetBytes((ushort)3), 0, 2);
				foreach (uint v in new[] { htPos, btPos, (uint)size, (uint)blocks.Count }) head.Write(BitConverter.GetBytes(v), 0, 4);
				head.WriteTo(fo);
				body.WriteTo(fo);
				var e1 = Encrypt(ht, Hash("(hash table)", 3));
				var e2 = Encrypt(bt, Hash("(block table)", 3));
				fo.Write(e1, 0, e1.Length);
				fo.Write(e2, 0, e2.Length);
			}
		}

		// 0x02 (zlib) + zlib stream (header, deflate, Adler-32)
		static byte[] Zlib(byte[] raw)
		{
			var o = new MemoryStream();
			o.WriteByte(0x02); o.WriteByte(0x78); o.WriteByte(0xDA);
			using (var z = new DeflateStream(o, CompressionLevel.Optimal, true)) z.Write(raw, 0, raw.Length);
			uint a = 1, b = 0;
			foreach (byte x in raw) { a = (a + x) % 65521; b = (b + a) % 65521; }
			uint ad = (b << 16) | a;
			o.WriteByte((byte)(ad >> 24)); o.WriteByte((byte)(ad >> 16)); o.WriteByte((byte)(ad >> 8)); o.WriteByte((byte)ad);
			return o.ToArray();
		}
	}
}
