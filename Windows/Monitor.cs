using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

namespace QuotaFlow
{
    class Tail
    {
        public Reader Data;
        public int Invalid;
        long offset;
        DateTime modified, created;
        readonly MemoryStream pending = new MemoryStream();
        bool overflow;

        public void Refresh(FileInfo file, string tool)
        {
            if (Data != null && file.Length == offset && file.LastWriteTimeUtc == modified) return;
            using (var stream = file.Open(FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                if (Data == null || file.Length <= offset || file.CreationTimeUtc != created)
                {
                    Data = new Reader { Tool = tool, Key = file.FullName };
                    offset = Invalid = 0;
                    pending.SetLength(0);
                    overflow = false;
                    created = file.CreationTimeUtc;
                }
                stream.Position = offset;
                byte[] buffer = new byte[65536];
                while (offset < file.Length)
                {
                    int n = stream.Read(buffer, 0, (int)Math.Min(buffer.Length, file.Length - offset));
                    if (n == 0) break;
                    int start = 0;
                    for (int i = 0; i < n; i++)
                    {
                        if (buffer[i] != 10) continue;
                        Append(buffer, start, i - start);
                        Consume();
                        start = i + 1;
                    }
                    Append(buffer, start, n - start);
                    offset += n;
                }
                modified = file.LastWriteTimeUtc;
            }
        }

        void Append(byte[] buffer, int start, int count)
        {
            if (pending.Length + count > 16777216) overflow = true;
            if (!overflow) pending.Write(buffer, start, count);
        }

        void Consume()
        {
            try
            {
                if (overflow) Invalid++;
                else if (pending.Length > 0)
                    Data.Read(Encoding.UTF8.GetString(pending.GetBuffer(), 0, (int)pending.Length).TrimStart('\uFEFF'));
            }
            catch (Exception) { Invalid++; } // Never print the failing record.
            pending.SetLength(0);
            if (pending.Capacity > 65536) pending.Capacity = 0;
            overflow = false;
        }
    }

    class Board
    {
        public List<Session> Items = new List<Session>();
        public List<Limit> Claude = new List<Limit>();
        public int Issues;
        public bool MissingZstd;
        public IEnumerable<Limit> Quota(string tool)
        {
            if (tool == "Claude Code") return Claude;
            return Items.Where(s => s.Tool == tool && s.Limits.Count > 0)
                .OrderByDescending(s => s.Limits[0].Sample).Select(s => s.Limits).FirstOrDefault() ?? new List<Limit>();
        }
    }

    class Monitor
    {
        readonly Dictionary<string, Tail> files = new Dictionary<string, Tail>(StringComparer.OrdinalIgnoreCase);
        readonly AdditionalSources extra;
        readonly string codex, claude, plan;

        public Monitor(string codexHome, string claudeHome, string planPath, string home = null)
        {
            codex = Path.Combine(codexHome, "sessions");
            claude = Path.Combine(claudeHome, "projects");
            plan = planPath;
            if (home != null) extra = new AdditionalSources(home);
        }

        public static Monitor Local()
        {
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return new Monitor(Root("CODEX_HOME", Path.Combine(home, ".codex")),
                Root("CLAUDE_CONFIG_DIR", Path.Combine(home, ".claude")),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                    "Claude", "plan-usage-history.json"), home);
        }

        static string Root(string variable, string fallback)
        {
            string path = Environment.GetEnvironmentVariable(variable);
            return !String.IsNullOrWhiteSpace(path) && path.Length >= 3 && path[1] == ':' &&
                (path[2] == '\\' || path[2] == '/') ? path : fallback;
        }

        public Board Scan()
        {
            var result = new Board();
            var seen = new HashSet<string>(files.Comparer);
            ScanTree(codex, "Codex", "rollout-*.jsonl", seen, result);
            ScanTree(claude, "Claude Code", "*.jsonl", seen, result);
            foreach (var key in files.Keys.Where(k => !seen.Contains(k)).ToArray()) files.Remove(key);
            try
            {
                if (File.Exists(plan)) result.Claude = Limit.Claude(File.ReadAllText(plan));
            }
            catch (Exception) { result.Issues++; }
            if (extra != null) extra.Collect(result);
            return result;
        }

        void ScanTree(string root, string tool, string pattern, HashSet<string> seen, Board result)
        {
            if (!Directory.Exists(root)) return;
            var stack = new Stack<DirectoryInfo>();
            stack.Push(new DirectoryInfo(root));
            while (stack.Count > 0)
            {
                var dir = stack.Pop();
                try
                {
                    foreach (var child in dir.GetDirectories())
                        if ((child.Attributes & FileAttributes.ReparsePoint) == 0) stack.Push(child);
                    foreach (var file in dir.GetFiles(pattern))
                    {
                        if ((file.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                        seen.Add(file.FullName);
                        Tail tail;
                        if (!files.TryGetValue(file.FullName, out tail)) files[file.FullName] = tail = new Tail();
                        try
                        {
                            tail.Refresh(file, tool);
                            if (tail.Data.Updated != DateTime.MinValue) result.Items.Add(tail.Data.Snapshot());
                            result.Issues += tail.Invalid;
                        }
                        catch (Exception) { result.Issues++; }
                    }
                }
                catch (Exception) { result.Issues++; }
            }
        }
    }
}
