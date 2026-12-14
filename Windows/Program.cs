using System;
using System.Windows;
using System.Windows.Threading;
using System.Threading.Tasks;

namespace QuotaFlow
{
    static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            bool demo = Array.IndexOf(args, "--demo") >= 0;
            bool first;
            using (var mutex = new System.Threading.Mutex(true, @"Local\QuotaFlow.Windows" + (demo ? ".Demo" : ""), out first))
            {
                if (!first) return;
                var app = new Application();
                var island = new Island();
                island.InstallTray();
                if (demo)
                {
                    island.UpdateBoard(Demo());
                    island.Open(true);
                }
                else
                {
                    var source = Monitor.Local();
                    var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
                    Action refresh = async delegate
                    {
                        timer.Stop();
                        try { island.UpdateBoard(await Task.Run(() => source.Scan())); }
                        catch (Exception) { island.UpdateBoard(new Board { Issues = 1 }); }
                        finally { timer.Start(); }
                    };
                    timer.Tick += delegate { refresh(); };
                    island.Loaded += delegate { refresh(); };
                }
                app.Run(island);
            }
        }

        public static Board Demo()
        {
            var board = new Board();
            var states = new[] { "运行中", "思考中", "待确认", "已完成" };
            int i = 0;
            foreach (var tool in new[] { "Codex", "Claude Code", "Antigravity", "DSH" })
            {
                var s = new Session { Tool = tool, State = states[i], Key = tool,
                    Project = i < 2 ? "示例 · Orbit" : "示例 · Atlas", Updated = DateTime.Now.AddMinutes(-i) };
                for (int day = 0; day < 14; day++)
                    s.Days.Add(DateTime.Today.AddDays(-day), new Usage(18000 + (day * 7919 % 23000) + 3200 * i, 2400, 14500 - i * 2100));
                if (i == 0) s.Limits.Add(new Limit { Minutes = 300, Used = 24, Sample = DateTime.Now,
                    Reset = DateTime.Now.AddHours(2) });
                board.Items.Add(s);
                i++;
            }
            return board;
        }
    }
}
