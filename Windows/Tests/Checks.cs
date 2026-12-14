using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Collections.Generic;

namespace QuotaFlow
{
    static class Checks
    {
        static int passed;
        static void Check(bool condition, string name)
        {
            if (!condition) throw new Exception(name);
            Console.WriteLine("PASS " + name);
            passed++;
        }

        static string Event(string body, int days = 0)
        {
            return ("{'timestamp':'" + DateTime.Today.AddDays(days).AddHours(12).ToUniversalTime().ToString("o")
                + "'," + body + "}\n").Replace('\'', '"');
        }

        static void Logs(string root)
        {
            var monitor = new Monitor(root, root, Path.Combine(root, "plan.json"), root);
            Check(monitor.Scan().Items.Count == 0, "missing directories");
            var file = Path.Combine(Directory.CreateDirectory(Path.Combine(root, "sessions")).FullName, "rollout-test.jsonl");
            string start = Event("'type':'session_meta','payload':{'cwd':'Orbit'}") +
                Event("'type':'event_msg','payload':{'type':'task_started'}");
            string count = "'type':'event_msg','payload':{'type':'token_count','info':{'total_token_usage':" +
                "{'input_tokens':100,'output_tokens':30,'cached_input_tokens':80}},'rate_limits':" +
                "{'primary':{'used_percent':20,'window_minutes':300,'resets_at':1000}}}";
            File.WriteAllText(file, start + Event(count, -1) + Event(count) + Event(count.Replace("100,", "120,")));
            var board = monitor.Scan();
            var s = board.Items.Single();
            Check(s.State == "思考中" && s.Project == "Orbit", "Codex status and project");
            Check(s.Days[DateTime.Today].Total == 20 && s.Days[DateTime.Today.AddDays(-1)].Total == 130, "local dates and deltas");
            Check(board.Quota("Codex").Single().Left == "待更新", "expired quota");
            string usage = Event("'type':'token_usage_record','payload':{'response_id':'example','usage':{'input_tokens':12,'output_tokens':3}}");
            File.AppendAllText(file, usage.TrimEnd());
            Check(monitor.Scan().Items.Single().Days.Count == 2, "partial record deferred");
            File.AppendAllText(file, "\n" + Event(count) + "invalid\n" +
                Event("'type':'event_msg','payload':{'type':'exec_approval_request'}"));
            board = monitor.Scan();
            s = board.Items.Single();
            Check(s.State == "待确认" && s.Days.Single().Value.Total == 15 && board.Issues == 1, "request records and malformed line");
            Check(s.Days.Single().Value.Hit == "—", "unknown cache");
            File.AppendAllText(file, usage);
            Check(monitor.Scan().Items.Single().Days.Single().Value.Total == 15, "response ID dedup");
            File.WriteAllText(file, Event("'type':'event_msg','payload':{'type':'task_complete'}"));
            Check(monitor.Scan().Items.Single().Days.Count == 0 && monitor.Scan().Issues == 0, "truncation");
            File.Delete(file);
            var claude = Path.Combine(Directory.CreateDirectory(Path.Combine(root, "projects")).FullName, "test.jsonl");
            var msg = Event("'type':'assistant','message':{'id':'abc','stop_reason':'end_turn','usage':" +
                "{'input_tokens':10,'output_tokens':2,'cache_read_input_tokens':30,'cache_creation_input_tokens':10}}");
            File.WriteAllText(claude, msg + msg);
            File.WriteAllText(Path.Combine(root, "plan.json"), "{\"samples\":[{\"t\":1800000000000,\"u\":{\"fh\":26,\"sd\":12}}]}");
            board = monitor.Scan();
            Check(board.Items.Single().Days.Single().Value.Total == 52 && board.Claude.Count == 2, "Claude dedup and quota");
            Check(board.Items.Single().Days.Single().Value.Measured == 50, "Claude cache denominator");
            Check(new Session { State = "运行中", Updated = DateTime.Now.AddHours(-2) }.Status == "暂无更新", "inactive state");
        }

        [DllImport("winsqlite3.dll")] static extern int sqlite3_open16([MarshalAs(UnmanagedType.LPWStr)] string name, out IntPtr db);
        [DllImport("winsqlite3.dll")] static extern int sqlite3_exec(IntPtr db, byte[] sql, IntPtr callback, IntPtr arg, IntPtr error);
        [DllImport("winsqlite3.dll")] static extern int sqlite3_close(IntPtr db);

        static void Database(string name, string sql)
        {
            IntPtr db;
            if (sqlite3_open16(name, out db) != 0) throw new IOException();
            try
            {
                if (sqlite3_exec(db, Encoding.UTF8.GetBytes(sql + "\0"), IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) != 0)
                    throw new InvalidDataException();
            }
            finally { sqlite3_close(db); }
        }

        static void Other(string root)
        {
            string id = Guid.NewGuid().ToString();
            var dir = Path.Combine(root, ".gemini", "antigravity");
            Directory.CreateDirectory(Path.Combine(dir, "conversations"));
            Database(Path.Combine(dir, "conversation_summaries.db"),
                "create table conversation_summaries(conversation_id,workspace_uris,status,killed,not_fully_idle,last_modified_time,step_count);" +
                "insert into conversation_summaries values('" + id + "','[\"file:///C:/Orbit\"]','TASK_RUNNING',0,1,datetime('now'),1);");
            Database(Path.Combine(dir, "conversations", id + ".db"), "create table steps(idx,step_type,metadata);" +
                "insert into steps values(1,15,X'0A0208014A080803100A180228055803');");
            var board = new Board();
            var extra = new AdditionalSources(root);
            extra.Collect(board);
            Check(board.Issues == 0 && board.Items.Single().Status == "运行中" &&
                board.Items.Single().Days.Single().Value.Total == 17, "Antigravity SQLite and generation metadata");

            string dsh = ("{'type':'session','version':4,'createdAt':1000,'id':'sample'}\n" +
                "{'type':'assistant/message','time':2000,'data':{'usage':{'inputTokens':2,'outputTokens':1," +
                "'cacheReadTokens':10,'cacheWriteTokens':3,'totalTokens':16}}}\n" +
                "{'type':'turn/end','time':3000,'data':{'reason':{'kind':'completed'}}}").Replace('\'', '"');
            Check(AdditionalSources.Dsh(new StringReader(dsh), "test").Days.Single().Value.Total == 16, "DSH cache totals");
            var folder = Directory.CreateDirectory(Path.Combine(root, ".dsh", "sessions"));
            var exe = Environment.GetEnvironmentVariable("QUOTAFLOW_ZSTD");
            if (String.IsNullOrEmpty(exe)) Console.WriteLine("No QUOTAFLOW_ZSTD configured for compression round trip");
            else
            {
                var path = Path.Combine(folder.FullName, "sample.v4.jsonl");
                File.WriteAllText(path, dsh);
                using (var proc = Process.Start(new ProcessStartInfo(exe, "-q \"" + path + "\" -o \"" + path + ".zstd\"")
                    { UseShellExecute = false, CreateNoWindow = true }))
                {
                    proc.WaitForExit();
                    Check(proc.ExitCode == 0, "compress fixture");
                }
                board = new Board();
                extra.Collect(board);
                Check(board.Issues == 0 && board.Items.Any(s => s.Tool == "DSH" && s.State == "已完成"), "DSH zstd round trip");
            }
        }

        static IEnumerable<TextBlock> Labels(DependencyObject obj)
        {
            if (obj is TextBlock) yield return (TextBlock)obj;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(obj); i++)
                foreach (var child in Labels(VisualTreeHelper.GetChild(obj, i))) yield return child;
        }

        static void Tap(Island island, string text)
        {
            var label = Labels(island).First(t => t.Text == text);
            ((Border)label.Parent).RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice, 1, MouseButton.Left)
                { RoutedEvent = UIElement.MouseLeftButtonUpEvent, Source = label });
            island.UpdateLayout();
        }

        static void WindowTest()
        {
            var app = new Application();
            var island = new Island { Opacity = 0 };
            island.UpdateBoard(Program.Demo());
            island.Open(true);
            island.Show();
            island.UpdateLayout();
            Check(Labels(island).Any(t => t.Text.Contains("Orbit")), "session cards");
            var preview = Environment.GetEnvironmentVariable("QUOTAFLOW_TEST_PREVIEW");
            if (!String.IsNullOrEmpty(preview))
            {
                var view = (FrameworkElement)island.Content;
                var bmp = new RenderTargetBitmap((int)view.ActualWidth, (int)view.ActualHeight, 96, 96, PixelFormats.Pbgra32);
                bmp.Render(view);
                var png = new PngBitmapEncoder();
                png.Frames.Add(BitmapFrame.Create(bmp));
                using (var f = File.Create(preview)) png.Save(f);
            }
            Tap(island, "Codex");
            Check(!Labels(island).Any(t => t.Text.Contains("Atlas")), "tool filter");
            Tap(island, "全部");
            Tap(island, "隐私");
            Check(!Labels(island).Any(t => t.Text.Contains("Orbit")), "privacy");
            Tap(island, "额度");
            Check(Labels(island).Any(t => t.Text == "76%"), "quota panel");
            Tap(island, "统计");
            Tap(island, "近 30 天");
            Check(Labels(island).Any(t => t.Text == DateTime.Today.AddDays(-29).ToString("MM/dd")), "30 day chart");
            Tap(island, "收起");
            Check(island.Width == 290, "collapse");
            island.Close();
            app.Shutdown();
        }

        [STAThread]
        public static int Main()
        {
            var root = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), "QuotaFlow-" + Guid.NewGuid()));
            try
            {
                Logs(root.FullName);
                Other(root.FullName);
                WindowTest();
                Console.WriteLine("{0} checks passed", passed);
                return 0;
            }
            catch (Exception error) { Console.Error.WriteLine(error); return 1; }
            finally { root.Delete(true); }
        }
    }
}
