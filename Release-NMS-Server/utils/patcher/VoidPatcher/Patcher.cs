using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace VoidPatcher
{
	// FilesInUse: patched, except files a running EverQuest has open; the next run finishes them
	enum PatchResult { UpToDate, Patched, FilesInUse, Restarting }

	// A running EverQuest holds this file open, so it can't be replaced yet
	class FileInUseException : IOException
	{
		public FileInUseException(string path) : base(path + " is in use") { }
	}

	class Patcher
	{
		const int Workers = 4;
		const int Retries = 6;
		static readonly TimeSpan StallTimeout = TimeSpan.FromSeconds(60);

		readonly string gameDir;
		readonly string baseUrl;
		// The folder that holds hailstone.exe ("" when the player doesn't use Hailstone)
		readonly string hailstoneDir;
		// The Hailstone texture pack the H files go into; null when there is none to patch
		string packDir;
		readonly HttpClient http;

		public event Action<string> Log;
		public event Action<string> Status;
		// done, total; total 0 means unknown
		public event Action<long, long> Progress;

		public Manifest Manifest { get; private set; }

		// Files left for the next run because EverQuest has them open
		public List<string> InUse { get; } = new List<string>();

		// Set when EverQuest was running as the patch started: only then is a locked file left for later
		bool gameRunning;

		public Patcher(string gameDir, string baseUrl, string hailstoneDir = "")
		{
			this.gameDir = gameDir;
			this.hailstoneDir = hailstoneDir ?? "";
			this.baseUrl = baseUrl.EndsWith("/") ? baseUrl : baseUrl + "/";
			http = new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
			http.DefaultRequestHeaders.UserAgent.ParseAdd("VoidPatcher/" + Program.Version);
		}

		public async Task<PatchResult> Run(bool verifyAll, CancellationToken ct)
		{
			Status?.Invoke("Checking for updates...");
			var text = await GetString("manifest.txt?t=" + DateTime.UtcNow.Ticks, ct);
			Manifest = Manifest.Parse(text);
			foreach (var msg in Manifest.Messages) {
				Log?.Invoke(msg);
			}

			Log?.Invoke($"Patch version {Manifest.Version}");

			if (await SelfUpdate(ct)) {
				return PatchResult.Restarting;
			}

			gameRunning = Process.GetProcessesByName("eqgame").Length > 0 || Process.GetProcessesByName("hailstone").Length > 0;
			if (gameRunning) {
				Log?.Invoke("EverQuest or Hailstone is running. Files it has open will be left for the next patch.");
			}

			packDir = Manifest.HailstoneFiles.Count > 0 ? FindHailstonePack() : null;

			foreach (var rel in Manifest.Deletes) {
				var full = FullPath(rel);
				if (File.Exists(full)) {
					try {
						File.SetAttributes(full, FileAttributes.Normal);
						File.Delete(full);
						Log?.Invoke("Removed " + rel);
					} catch (Exception ex) when (gameRunning && IsInUse(ex)) {
						InUse.Add(rel);
						Log?.Invoke($"In use, will remove next time: {rel}");
					}
				}
			}

			MoveStrays();

			var cache = new HashCache(Path.Combine(gameDir, "VoidPatcher.cache"));
			if (!verifyAll) {
				cache.Load();
			}

			var needed = await Scan(cache, ct);
			if (needed.Count == 0) {
				cache.Save();
				Progress?.Invoke(1, 1);
				if (InUse.Count > 0) {
					Status?.Invoke("Close EverQuest and press Patch to finish.");
					return PatchResult.FilesInUse;
				}

				MergeWowPack();
				Status?.Invoke("Up to date.");
				return PatchResult.UpToDate;
			}

			long total = needed.Sum(e => e.Size);
			Log?.Invoke($"{needed.Count} file(s) to download, {FormatBytes(total)}");
			try {
				await Download(needed, total, cache, ct);
			} finally {
				// Keep what finished so a cancelled or failed run picks up where it stopped
				cache.Save();
			}

			if (InUse.Count > 0) {
				Status?.Invoke($"{InUse.Count} file(s) are in use by EverQuest. Close it and press Patch to finish.");
				return PatchResult.FilesInUse;
			}

			MergeWowPack();
			Status?.Invoke("Patching complete.");
			return PatchResult.Patched;
		}

		// A player's own merged WoW creature pack keeps a copy of our creature tables; bring it in line with ours
		void MergeWowPack()
		{
			if (packDir == null || !File.Exists(Path.Combine(packDir, "archives", "patch-zz-local.MPQ"))) {
				return;
			}

			if (gameRunning) {
				Log?.Invoke("Your own creature pack (patch-zz-local.MPQ) will be checked next time, when Hailstone is closed.");
				return;
			}

			var msg = WowPackMerge.Run(packDir);
			if (msg != null) {
				Log?.Invoke(msg);
			}
		}

		// Zone and model files the Voidforged client doesn't have still win over the ones it does (a newer
		// nektulos.eqg replaces the nektulos.s3d the server's map is built from), so move them out of the way
		// Top-folder files starting with these are never moved aside: our own VF* files, and bring-your-own zones
		// (the player makes these from their own game copy; we never ship them)
		static readonly string[] KeepPrefixes = { "VF", "prisbre" };

		void MoveStrays()
		{
			if (Manifest.Strays.Count == 0) {
				return;
			}

			var patterns = Manifest.Strays
				.Select(g => new Regex("^" + Regex.Escape(g).Replace(@"\*", ".*").Replace(@"\?", ".") + "$", RegexOptions.IgnoreCase))
				.ToList();
			var known = new HashSet<string>(Manifest.Files.Select(e => e.Path), StringComparer.OrdinalIgnoreCase);
			string backup = null;

			foreach (var full in Directory.EnumerateFiles(gameDir)) {
				var name = Path.GetFileName(full);
				// files named VF* (and bring-your-own zones the player supplies, like prisbre*) are always left alone
				if (KeepPrefixes.Any(p => name.StartsWith(p, StringComparison.OrdinalIgnoreCase)) || known.Contains(name) || !patterns.Any(r => r.IsMatch(name))) {
					continue;
				}

				if (backup == null) {
					backup = Path.Combine(gameDir, "VoidPatcher_backup", DateTime.Now.ToString("yyyy-MM-dd_HHmmss"));
					Directory.CreateDirectory(backup);
				}

				try {
					File.SetAttributes(full, FileAttributes.Normal);
					File.Move(full, Path.Combine(backup, name));
					Log?.Invoke($"Moved {name} to {backup.Substring(gameDir.Length + 1)} (not part of the Voidforged client)");
				} catch (Exception ex) when (gameRunning && IsInUse(ex)) {
					InUse.Add(name);
					Log?.Invoke($"In use, will move aside next time: {name}");
				}
			}
		}

		async Task<List<ManifestEntry>> Scan(HashCache cache, CancellationToken ct)
		{
			var needed = new List<ManifestEntry>();
			var all = packDir == null ? Manifest.Files : Manifest.Files.Concat(Manifest.HailstoneFiles).ToList();
			int i = 0;
			foreach (var e in all) {
				ct.ThrowIfCancellationRequested();
				if (++i % 50 == 0) {
					Status?.Invoke($"Checking files... {i} / {all.Count}");
					Progress?.Invoke(i, all.Count);
				}

				var full = FullPath(e);
				// An old copy moved aside while EverQuest had it loaded
				TryDelete(full + ".voidold");

				var info = new FileInfo(full);
				if (!info.Exists) {
					needed.Add(e);
					continue;
				}

				if (e.OnlyIfMissing) {
					continue;
				}

				// The race list keeps the player's own [race 20000+] blocks: only our part has to match
				if (IsRaceList(e)) {
					string ours;
					try {
						ours = Md5Of(StripPlayerRaces(File.ReadAllText(full, Utf8)));
					} catch (Exception ex) when (gameRunning && IsInUse(ex)) {
						InUse.Add(e.Path);
						continue;
					}

					if (ours != e.Md5) {
						needed.Add(e);
					}

					continue;
				}

				if (info.Length != e.Size) {
					needed.Add(e);
					continue;
				}

				var md5 = cache.Get(CacheKey(e), info);
				if (md5 == null) {
					try {
						md5 = await Task.Run(() => HashFile(full), ct);
					} catch (Exception ex) when (gameRunning && IsInUse(ex)) {
						// EverQuest has it open without letting others read it; check it next time
						InUse.Add(e.Path);
						Log?.Invoke($"In use by EverQuest, will check next time: {e.Path}");
						continue;
					}

					cache.Set(CacheKey(e), info, md5);
				}

				if (md5 != e.Md5) {
					needed.Add(e);
				}
			}

			return needed;
		}

		async Task Download(List<ManifestEntry> needed, long total, HashCache cache, CancellationToken ct)
		{
			long done = 0;
			int filesDone = 0;
			var queue = new Queue<ManifestEntry>(needed.OrderByDescending(e => e.Size));
			var failures = new List<string>();
			var started = Stopwatch.StartNew();
			long lastReport = -1000;

			// About ten window updates a second, however many chunks and files land in between
			void Report(bool force)
			{
				var now = started.ElapsedMilliseconds;
				var last = Interlocked.Read(ref lastReport);
				if (!force && (now - last < 100 || Interlocked.CompareExchange(ref lastReport, now, last) != last)) {
					return;
				}

				var d = Interlocked.Read(ref done);
				var rate = d / Math.Max(1.0, started.Elapsed.TotalSeconds);
				Progress?.Invoke(d, total);
				Status?.Invoke($"Downloading... {filesDone} / {needed.Count} files, {FormatBytes(d)} of {FormatBytes(total)} ({FormatBytes((long) rate)}/s)");
			}

			async Task Worker()
			{
				while (true) {
					ManifestEntry e;
					lock (queue) {
						if (queue.Count == 0) {
							return;
						}

						e = queue.Dequeue();
					}

					try {
						await DownloadFile(e, n => {
							Interlocked.Add(ref done, n);
							Report(false);
						}, ct);
						if (!IsRaceList(e)) {
							cache.Set(CacheKey(e), new FileInfo(FullPath(e)), e.Md5);
						}
						Interlocked.Increment(ref filesDone);
						Report(false);
					} catch (OperationCanceledException) when (ct.IsCancellationRequested) {
						throw;
					} catch (FileInUseException) {
						// Downloaded and checked; the verified copy waits beside the file for the next run
						lock (InUse) {
							InUse.Add(e.Path);
						}

						Interlocked.Increment(ref filesDone);
						Log?.Invoke($"In use by EverQuest, will update next time: {e.Path}");
					} catch (Exception ex) {
						lock (failures) {
							failures.Add(e.Path);
						}

						Log?.Invoke($"FAILED {e.Path}: {ex.Message}");
					}
				}
			}

			await Task.WhenAll(Enumerable.Range(0, Workers).Select(_ => Task.Run(Worker, ct)));
			Report(true);

			if (failures.Count > 0) {
				throw new Exception($"{failures.Count} file(s) could not be downloaded. Press Patch to try again.");
			}
		}

		async Task DownloadFile(ManifestEntry e, Action<long> onBytes, CancellationToken ct)
		{
			var full = FullPath(e);
			// Named by content, so a partial download is only ever resumed into the same version of the file
			var tmp = full + "." + e.Md5.Substring(0, 8) + ".voidtmp";
			Directory.CreateDirectory(Path.GetDirectoryName(full));

			// Bytes of this file currently counted on the progress bar
			long reported = 0;
			void Count(long have)
			{
				onBytes(have - reported);
				reported = have;
			}

			for (int attempt = 1; ; attempt++) {
				try {
					// A partial download, from an earlier attempt or an earlier run, picks up where it stopped
					long have = File.Exists(tmp) ? new FileInfo(tmp).Length : 0;
					if (have > e.Size) {
						File.Delete(tmp);
						have = 0;
					}

					Count(have);
					if (e.Size == 0) {
						// Nothing to fetch for an empty file
						File.WriteAllBytes(tmp, new byte[0]);
					}
					else if (have < e.Size) {
						using (var stall = CancellationTokenSource.CreateLinkedTokenSource(ct))
						using (var req = new HttpRequestMessage(HttpMethod.Get, baseUrl + Manifest.ObjectPath(e.Md5))) {
							if (have > 0) {
								req.Headers.Range = new RangeHeaderValue(have, null);
							}

							stall.CancelAfter(StallTimeout);
							using (var resp = await http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, stall.Token)) {
								resp.EnsureSuccessStatusCode();

								// A host that ignores Range sends the whole file again
								if (have > 0 && resp.StatusCode != HttpStatusCode.PartialContent) {
									have = 0;
									Count(0);
								}

								using (var src = await resp.Content.ReadAsStreamAsync())
								using (var dst = new FileStream(tmp, have > 0 ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.None, 1 << 16, true)) {
									var buf = new byte[1 << 16];
									int n;
									while ((n = await src.ReadAsync(buf, 0, buf.Length, stall.Token)) > 0) {
										stall.CancelAfter(StallTimeout);
										await dst.WriteAsync(buf, 0, n, stall.Token);
										have += n;
										Count(have);
									}
								}
							}
						}
					}

					if (have != e.Size) {
						throw new IOException("the download ended early");
					}

					if (HashFile(tmp) != e.Md5) {
						TryDelete(tmp);
						Count(0);
						throw new InvalidDataException("the download was damaged in transit");
					}

					if (IsRaceList(e)) {
						KeepPlayerRaces(full, tmp);
					}

					if (!Install(tmp, full)) {
						throw new FileInUseException(e.Path);
					}

					return;
				} catch (FileInUseException) {
					throw;
				} catch (Exception) when (!ct.IsCancellationRequested && attempt < Retries) {
					await Task.Delay(TimeSpan.FromSeconds(Math.Min(30, 3 * attempt)), ct);
				} catch (Exception) {
					// The partial file stays for the next run to resume
					Count(0);
					throw;
				}
			}
		}

		// Put a verified download in place. False when a running EverQuest has the file open: the download
		// stays as the .voidtmp, which the next run installs without fetching it again.
		bool Install(string tmp, string full)
		{
			var old = full + ".voidold";
			TryDelete(old);

			try {
				if (File.Exists(full)) {
					File.SetAttributes(full, FileAttributes.Normal);
					File.Delete(full);
				}

				File.Move(tmp, full);
				return true;
			} catch (Exception ex) when (gameRunning && IsInUse(ex)) {
				// Loaded exes and DLLs can't be deleted but can be renamed, so move the old one aside
			}

			try {
				File.Move(full, old);
			} catch (Exception ex) when (IsInUse(ex)) {
				return false;
			}

			try {
				File.Move(tmp, full);
			} catch {
				// Never leave the file missing
				File.Move(old, full);
				throw;
			}

			// The game still has it loaded; removed on a later run
			TryDelete(old);
			return true;
		}

		static bool IsInUse(Exception ex)
		{
			if (ex is UnauthorizedAccessException) {
				return true;
			}

			// ERROR_SHARING_VIOLATION, ERROR_LOCK_VIOLATION
			var code = ex.HResult & 0xFFFF;
			return ex is IOException && (code == 32 || code == 33);
		}

		// Swap in a newer patcher: Windows lets a running exe be renamed but not overwritten
		async Task<bool> SelfUpdate(CancellationToken ct)
		{
			var exe = Process.GetCurrentProcess().MainModule.FileName;
			TryDelete(exe + ".old");
			// selfupdate=0 in VoidPatcher.ini keeps this exe (for testing a new patcher against the live server)
			if (Manifest.Patcher == null || !Program.SelfUpdate || HashFile(exe) == Manifest.Patcher.Md5) {
				return false;
			}

			Status?.Invoke("Updating the patcher...");
			Log?.Invoke("A new patcher is available, updating it first.");
			var tmp = exe + ".new";
			using (var resp = await http.GetAsync(baseUrl + Manifest.ObjectPath(Manifest.Patcher.Md5), ct)) {
				resp.EnsureSuccessStatusCode();
				var bytes = await resp.Content.ReadAsByteArrayAsync();
				using (var md5 = MD5.Create()) {
					if (Hex(md5.ComputeHash(bytes)) != Manifest.Patcher.Md5) {
						throw new InvalidDataException("The patcher update was damaged in transit.");
					}
				}

				File.WriteAllBytes(tmp, bytes);
			}

			File.Move(exe, exe + ".old");
			File.Move(tmp, exe);
			var args = string.Join(" ", Environment.GetCommandLineArgs().Skip(1));
			Process.Start(new ProcessStartInfo(exe, args) { WorkingDirectory = gameDir, UseShellExecute = false });
			return true;
		}

		async Task<string> GetString(string rel, CancellationToken ct)
		{
			using (var resp = await http.GetAsync(baseUrl + rel, ct)) {
				resp.EnsureSuccessStatusCode();
				var bytes = await resp.Content.ReadAsByteArrayAsync();
				return Encoding.UTF8.GetString(bytes);
			}
		}

		string FullPath(ManifestEntry e) => e.Hailstone
			? Path.Combine(packDir, e.Path.Replace('/', Path.DirectorySeparatorChar))
			: FullPath(e.Path);

		// ---- Hailstone's race list (m2/eq_race_model_overrides.txt) is shared: races 20000 and up are the player's
		// own (models from their own installs, never shipped), so a patch replaces only our blocks and keeps theirs.
		public const int PlayerRaceStart = 20000;
		static readonly Encoding Utf8 = new UTF8Encoding(false);
		static readonly Regex BlockHeader = new Regex(@"^\s*\[\s*(\w+)\s+(\d+)\s*\]", RegexOptions.Compiled);

		static bool IsRaceList(ManifestEntry e) =>
			e.Hailstone && e.Path.Equals("m2/eq_race_model_overrides.txt", StringComparison.OrdinalIgnoreCase);

		// Splits the file into lines that keep their line ends, then sorts each [race n] block (header up to the
		// next block header) into ours or the player's. Text before the first block counts as ours.
		static void SplitRaces(string text, StringBuilder ours, StringBuilder players)
		{
			bool inPlayer = false;
			int i = 0;
			while (i < text.Length) {
				int nl = text.IndexOf('\n', i);
				int end = nl < 0 ? text.Length : nl + 1;
				var line = text.Substring(i, end - i);
				var m = BlockHeader.Match(line);
				if (m.Success) {
					inPlayer = m.Groups[1].Value.Equals("race", StringComparison.OrdinalIgnoreCase)
						&& long.TryParse(m.Groups[2].Value, out var n) && n >= PlayerRaceStart;
				}

				(inPlayer ? players : ours).Append(line);
				i = end;
			}
		}

		static string StripPlayerRaces(string text)
		{
			var ours = new StringBuilder();
			SplitRaces(text, ours, new StringBuilder());
			return ours.ToString();
		}

		static string Md5Of(string text)
		{
			using (var md5 = MD5.Create()) {
				return Hex(md5.ComputeHash(Utf8.GetBytes(text)));
			}
		}

		// Adds the player's own race blocks from the old file to the end of the verified new one
		void KeepPlayerRaces(string full, string tmp)
		{
			if (!File.Exists(full)) {
				return;
			}

			var players = new StringBuilder();
			SplitRaces(File.ReadAllText(full, Utf8), new StringBuilder(), players);
			if (players.Length == 0) {
				return;
			}

			var ours = File.ReadAllText(tmp, Utf8);
			if (ours.Length > 0 && !ours.EndsWith("\n")) {
				ours += "\r\n";
			}

			var kept = players.ToString();
			if (!kept.EndsWith("\n")) {
				kept += "\r\n";
			}

			File.WriteAllText(tmp, ours + kept, Utf8);
			Log?.Invoke("Kept your own creature races (" + PlayerRaceStart + " and up) in " + "m2/eq_race_model_overrides.txt");
		}

		// Hailstone files are cached apart, so a pack path can never collide with a game-folder path
		static string CacheKey(ManifestEntry e) => e.Hailstone ? "hailstone:" + e.Path : e.Path;

		// The pack Hailstone draws from: display.texture_folder in hailstone.ini (a pack name under textures/, an
		// absolute folder, or "off"); empty or missing means textures/default. Null when there is nothing to patch.
		string FindHailstonePack()
		{
			if (!File.Exists(Path.Combine(hailstoneDir, "hailstone.exe"))) {
				return null;
			}

			string value = "";
			try {
				var ini = Path.Combine(hailstoneDir, "hailstone.ini");
				if (File.Exists(ini)) {
					foreach (var raw in File.ReadAllLines(ini)) {
						var line = raw.Trim();
						var eq = line.IndexOf('=');
						if (eq > 0 && line.Substring(0, eq).Trim().Equals("display.texture_folder", StringComparison.OrdinalIgnoreCase)) {
							value = line.Substring(eq + 1).Trim();
						}
					}
				}
			} catch (Exception ex) {
				Log?.Invoke("Could not read hailstone.ini (" + ex.Message + "), using textures\\default");
			}

			if (value.Equals("off", StringComparison.OrdinalIgnoreCase)) {
				Log?.Invoke("Hailstone texture packs are switched off, so the Voidforged creatures were not installed. " +
					"Choose a texture pack in Hailstone's Options and patch again.");
				return null;
			}

			var textures = Path.Combine(hailstoneDir, "textures");
			var pack = value.Length == 0 ? Path.Combine(textures, "default")
				: Path.IsPathRooted(value) ? value : Path.Combine(textures, value);
			Log?.Invoke("Hailstone texture pack: " + pack);
			return pack;
		}

		string FullPath(string rel) => Path.Combine(gameDir, rel.Replace('/', Path.DirectorySeparatorChar));

		public static string HashFile(string path)
		{
			using (var md5 = MD5.Create())
			using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 20)) {
				return Hex(md5.ComputeHash(fs));
			}
		}

		static string Hex(byte[] b)
		{
			var sb = new StringBuilder(b.Length * 2);
			foreach (var x in b) {
				sb.Append(x.ToString("x2"));
			}

			return sb.ToString();
		}

		static void TryDelete(string path)
		{
			try {
				if (File.Exists(path)) {
					File.Delete(path);
				}
			} catch {
				// Still locked by the old process; the next run cleans it up
			}
		}

		public static string FormatBytes(long n)
		{
			if (n >= 1L << 30) {
				return $"{n / (double) (1L << 30):0.00} GB";
			}

			if (n >= 1L << 20) {
				return $"{n / (double) (1L << 20):0.0} MB";
			}

			return $"{n / 1024.0:0} KB";
		}
	}

	// Remembers each file's md5 by size and write time so later runs only hash what changed
	class HashCache
	{
		readonly string path;
		readonly Dictionary<string, (long size, long ticks, string md5)> map =
			new Dictionary<string, (long, long, string)>(StringComparer.OrdinalIgnoreCase);

		public HashCache(string path)
		{
			this.path = path;
		}

		public void Load()
		{
			try {
				foreach (var line in File.ReadAllLines(path)) {
					var p = line.Split('\t');
					if (p.Length == 4) {
						map[p[0]] = (long.Parse(p[1]), long.Parse(p[2]), p[3]);
					}
				}
			} catch {
				// Missing or damaged cache just means a full check
				map.Clear();
			}
		}

		public string Get(string rel, FileInfo info)
		{
			lock (map) {
				return map.TryGetValue(rel, out var v) && v.size == info.Length && v.ticks == info.LastWriteTimeUtc.Ticks ? v.md5 : null;
			}
		}

		public void Set(string rel, FileInfo info, string md5)
		{
			lock (map) {
				map[rel] = (info.Length, info.LastWriteTimeUtc.Ticks, md5);
			}
		}

		public void Save()
		{
			try {
				var sb = new StringBuilder();
				lock (map) {
					foreach (var kv in map) {
						sb.Append(kv.Key).Append('\t').Append(kv.Value.size).Append('\t').Append(kv.Value.ticks).Append('\t').Append(kv.Value.md5).Append('\n');
					}
				}

				File.WriteAllText(path, sb.ToString());
			} catch {
				// Not worth failing a patch over
			}
		}
	}
}
