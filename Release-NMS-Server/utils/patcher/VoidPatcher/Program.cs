using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Threading;
using System.Windows.Forms;

namespace VoidPatcher
{
	static class Program
	{
		public const string Version = "1.4.0";

		// Where manifest.txt and objects/ live: patch_url.txt, built into the exe. VoidPatcher.ini next to
		// the exe can override it (url=...)
		static string DefaultUrl()
		{
			using (var s = typeof(Program).Assembly.GetManifestResourceStream("patch_url.txt")) {
				return s == null ? "" : new StreamReader(s).ReadToEnd().Trim();
			}
		}

		public static string SettingsPath;
		public static bool SelfUpdate = true;
		static string logPath;
		static readonly object logLock = new object();

		[STAThread]
		static int Main(string[] args)
		{
			ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
			ServicePointManager.DefaultConnectionLimit = 16;

			var gameDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
			SettingsPath = Path.Combine(gameDir, "VoidPatcher.ini");
			var settings = ReadSettings(SettingsPath);
			SelfUpdate = !(settings.TryGetValue("selfupdate", out var su) && su == "0");
			if (!settings.TryGetValue("url", out var url) || url.Length == 0) {
				url = DefaultUrl();
			}

			logPath = Path.Combine(gameDir, "VoidPatcher.log");
			try {
				File.WriteAllText(logPath, "");
			} catch {
				logPath = null;
			}

			if (url.Length == 0) {
				const string msg = "This patcher was built without a patch server address.";
				WriteLog("ERROR: " + msg);
				if (!args.Contains("--nogui")) {
					MessageBox.Show(msg, "VoidPatcher");
				}

				return 1;
			}

			WriteLog($"VoidPatcher {Version} in {gameDir}, patch server {url}");

			// --nogui: patch without a window and exit 0 on success; for testing and scripted installs
			if (args.Contains("--nogui")) {
				var p = new Patcher(gameDir, url);
				p.Log += WriteLog;
				try {
					var result = p.Run(args.Contains("--verify"), CancellationToken.None).GetAwaiter().GetResult();
					WriteLog("Result: " + result);
					return 0;
				} catch (Exception ex) {
					WriteLog("ERROR: " + ex.Message);
					return 1;
				}
			}

			Application.EnableVisualStyles();
			Application.SetCompatibleTextRenderingDefault(false);
			settings.TryGetValue("hailstone", out var hailstoneDir);
			Application.Run(new MainForm(gameDir, url, hailstoneDir ?? ""));
			return 0;
		}

		public static void WriteLog(string msg)
		{
			if (logPath == null) {
				return;
			}

			lock (logLock) {
				try {
					File.AppendAllText(logPath, DateTime.Now.ToString("HH:mm:ss ") + msg + Environment.NewLine);
				} catch {
					// Logging never stops a patch
				}
			}
		}

		// Sets key=value in VoidPatcher.ini, keeping every other line as it was
		public static void SaveSetting(string key, string value)
		{
			var lines = File.Exists(SettingsPath) ? File.ReadAllLines(SettingsPath).ToList() : new List<string>();
			var i = lines.FindIndex(l => {
				var eq = l.IndexOf('=');
				return eq > 0 && string.Equals(l.Substring(0, eq).Trim(), key, StringComparison.OrdinalIgnoreCase);
			});
			if (i >= 0) {
				lines[i] = key + "=" + value;
			} else {
				lines.Add(key + "=" + value);
			}

			File.WriteAllLines(SettingsPath, lines);
		}

		static Dictionary<string, string> ReadSettings(string path)
		{
			var d = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
			if (!File.Exists(path)) {
				return d;
			}

			foreach (var line in File.ReadAllLines(path)) {
				var i = line.IndexOf('=');
				if (i > 0 && !line.TrimStart().StartsWith(";") && !line.TrimStart().StartsWith("#")) {
					d[line.Substring(0, i).Trim()] = line.Substring(i + 1).Trim();
				}
			}

			return d;
		}
	}
}
