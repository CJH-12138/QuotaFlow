using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;

namespace QuotaFlow
{
    class AdditionalSources
    {
        readonly string home;
        readonly Dictionary<string, Entry> cache = new Dictionary<string, Entry>();
        class Entry
        {
            public DateTime Stamp;
            public Dictionary<DateTime, Usage> Days;
            public Session Item;
        }

        public AdditionalSources(string folder) { home = folder; }

        public void Collect(Board board)
        {
            var seen = new HashSet<string>();
            foreach (string dir in new[] { "antigravity", "antigravity-cli" })
            {
                var root = Path.Combine(home, ".gemini", dir);
                var summary = Path.Combine(root, "conversation_summaries.db");
                if (!File.Exists(summary)) continue;
                try
                {
                    foreach (var s in Gravity.Summaries(summary))
                    {
                        var path = Path.Combine(root, "conversations", s.Key + ".db");
                        s.Key = path;
                        board.Items.Add(s);
                        if (!File.Exists(path)) continue;
                        seen.Add(path);
                        try
                        {
                            var stamp = new[] { File.GetLastWriteTimeUtc(path), File.GetLastWriteTimeUtc(path + "-wal") }.Max();
                            Entry entry;
                            if (!cache.TryGetValue(path, out entry) || entry.Stamp != stamp)
                            {
                                Gravity.Steps(path, s);
                                cache[path] = new Entry { Stamp = stamp, Days = s.Days };
                            }
                            else s.Days = entry.Days;
                        }
                        catch (Exception) { board.Issues++; }
                    }
                }
                catch (Exception) { board.Issues++; }
            }

            var dsh = Path.Combine(home, ".dsh", "sessions");
            if (Directory.Exists(dsh))
            {
                string exe = Environment.GetEnvironmentVariable("QUOTAFLOW_ZSTD");
                if (String.IsNullOrEmpty(exe)) exe = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "zstd.exe");
                if (!Path.IsPathRooted(exe) || !File.Exists(exe)) board.MissingZstd = true;
                else
                {
                    try
                    {
                        foreach (var file in Compressed(new DirectoryInfo(dsh)))
                        {
                            seen.Add(file.FullName);
                            try
                            {
                                Entry entry;
                                if (!cache.TryGetValue(file.FullName, out entry) || entry.Stamp != file.LastWriteTimeUtc)
                                {
                                    entry = new Entry { Stamp = file.LastWriteTimeUtc, Item = Decompress(exe, file.FullName) };
                                    cache[file.FullName] = entry;
                                }
                                board.Items.Add(entry.Item);
                            }
                            catch (Exception) { board.Issues++; }
                        }
                    }
                    catch (Exception) { board.Issues++; }
                }
            }
            foreach (string file in cache.Keys.Where(k => !seen.Contains(k)).ToList()) cache.Remove(file);
        }

        static IEnumerable<FileInfo> Compressed(DirectoryInfo dir)
        {
            foreach (var file in dir.GetFiles("*.v4.jsonl.zstd"))
                if ((file.Attributes & FileAttributes.ReparsePoint) == 0) yield return file;
            foreach (var child in dir.GetDirectories())
                if ((child.Attributes & FileAttributes.ReparsePoint) == 0)
                    foreach (var file in Compressed(child)) yield return file;
        }

        static Session Decompress(string exe, string path)
        {
            var info = new ProcessStartInfo(exe, "-d -q -c --memory=128MB -- \"" + path + "\"")
            {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true,
                StandardOutputEncoding = Encoding.UTF8, RedirectStandardError = true
            };
            using (var proc = Process.Start(info))
            {
                proc.BeginErrorReadLine();
                try
                {
                    var session = Dsh(proc.StandardOutput, path);
                    proc.WaitForExit();
                    if (proc.ExitCode != 0) throw new InvalidDataException();
                    return session;
                }
                finally { if (!proc.HasExited) proc.Kill(); }
            }
        }

        public static Session Dsh(TextReader input, string key)
        {
            var s = new Session { Tool = "DSH", Key = key };
            string line;
            bool header = false;
            while ((line = input.ReadLine()) != null)
            {
                if (line.Length == 0) continue;
                var row = Json.Parse(line);
                var date = Json.Epoch(row.Number("time", row.Number("createdAt")) / 1000);
                if (date == DateTime.MinValue) continue;
                var data = row.Child("data");
                switch (row.Text("type"))
                {
                    case "session":
                        if (row.Number("version") != 4 || row.Text("id") == "") throw new InvalidDataException();
                        header = true;
                        s.Project = row.Text("cwd");
                        break;
                    case "turn/start": case "tool/result": s.State = "思考中"; break;
                    case "tool/call": s.State = "运行中"; break;
                    case "request/context": s.Model = data.Text("model"); break;
                    case "assistant/message":
                        var u = data.Child("usage");
                        if (u == null) break;
                        long read = (long)u.Number("cacheReadTokens", -1);
                        long count = (long)(u.Number("inputTokens") + u.Number("cacheWriteTokens")) + Math.Max(0, read);
                        var value = new Usage(count, (long)u.Number("outputTokens"), read);
                        if (value.Total != u.Number("totalTokens")) throw new InvalidDataException();
                        Usage old;
                        s.Days.TryGetValue(date.Date, out old);
                        s.Days[date.Date] = old + value;
                        s.State = "运行中";
                        break;
                    case "turn/end":
                        var reason = data.Child("reason").Text("kind");
                        s.State = reason == "completed" ? "已完成" : reason == "error" ? "失败" : "已停止";
                        break;
                }
                s.Updated = date;
            }
            if (!header) throw new InvalidDataException();
            return s;
        }
    }
}
