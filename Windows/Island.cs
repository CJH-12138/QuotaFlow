using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace QuotaFlow
{
    class Island : Window
    {
        const string Mint = "#67F2D7", Muted = "#ABB6C8", White = "#F5F7FC";
        static readonly string[] Tools = { "全部", "Codex", "Claude Code", "Antigravity", "DSH" };
        static readonly string[] Pages = { "任务", "额度", "统计" };
        readonly Forms.NotifyIcon tray = new Forms.NotifyIcon();
        readonly DispatcherTimer hover = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
        readonly DispatcherTimer leave = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(380) };
        readonly Dictionary<string, int> ids = new Dictionary<string, int>();
        Board board = new Board();
        string tool = "全部", project, selected, page = "任务";
        int range = 7, count = 12;
        bool expanded, pinned, privacy, loaded, menuOpen;
        ScrollViewer scroll;

        public Island()
        {
            Title = "余量 · QuotaFlow";
            WindowStyle = WindowStyle.None;
            ResizeMode = ResizeMode.NoResize;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            SizeToContent = SizeToContent.Height;
            ShowInTaskbar = ShowActivated = false;
            Topmost = true;
            FontFamily = new FontFamily("Segoe UI, Microsoft YaHei UI");
            TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
            hover.Tick += delegate { hover.Stop(); if (IsMouseOver && !expanded) Open(false); };
            MouseEnter += delegate { leave.Stop(); if (!expanded) hover.Start(); };
            MouseLeave += delegate { hover.Stop(); leave.Start(); };
            leave.Tick += delegate
            {
                leave.Stop();
                if (!IsMouseOver && !pinned && !menuOpen) ClosePanel();
            };

            PreviewKeyDown += delegate(object sender, KeyEventArgs e)
            {
                if (e.Key == Key.Escape) ClosePanel();
            };
            Closed += delegate { hover.Stop(); leave.Stop(); tray.Dispose(); };
            Draw();
        }

        public void InstallTray()
        {
            var menu = new Forms.ContextMenuStrip();
            menu.Items.Add("展开浮岛", null, delegate { Open(true); });
            menu.Items.Add("用量统计", null, delegate { page = "统计"; Open(true); });
            menu.Items.Add("切换隐私模式", null, delegate { privacy = !privacy; Draw(); });
            menu.Items.Add("收起", null, delegate { ClosePanel(); });
            menu.Items.Add("退出余量", null, delegate { Close(); });
            tray.ContextMenuStrip = menu;
            tray.Text = "余量 · QuotaFlow";
            tray.Icon = System.Drawing.SystemIcons.Information;
            tray.MouseClick += delegate(object sender, Forms.MouseEventArgs e)
            {
                if (e.Button == Forms.MouseButtons.Left) Open(true);
            };
            tray.Visible = true;
        }

        public void UpdateBoard(Board value)
        {
            board = value;
            if (menuOpen || Mouse.LeftButton == MouseButtonState.Pressed && IsMouseOver) return;
            loaded = true;
            if (project != null && !board.Items.Any(s => s.Project == project)) project = null;
            Draw();
        }

        public void Open(bool pin) { expanded = true; pinned = pin; Draw(); }
        void ClosePanel() { expanded = pinned = false; Draw(); }

        static SolidColorBrush Ink(string color)
        {
            return new SolidColorBrush((Color)ColorConverter.ConvertFromString(color));
        }

        static TextBlock Label(string text, string color = White, double size = 13, bool bold = false)
        {
            return new TextBlock { Text = text, Foreground = Ink(color), FontSize = size,
                TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center,
                FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, Margin = new Thickness(4, 3, 4, 3) };
        }

        static Border Box(UIElement child, string color, int radius, int pad)
        {
            return new Border { Child = child, Background = Ink(color), CornerRadius = new CornerRadius(radius),
                Padding = new Thickness(pad), Margin = new Thickness(2) };
        }

        static void Click(Border box, Action action)
        {
            box.Cursor = Cursors.Hand;
            box.MouseLeftButtonUp += delegate(object sender, MouseButtonEventArgs e)
            {
                e.Handled = true;
                action();
            };
            box.MouseEnter += delegate { box.Opacity = .78; };
            box.MouseLeave += delegate { box.Opacity = 1; };
        }

        static Border Chip(string text, bool active, Action action)
        {
            var label = Label(text, active ? Mint : White, 13, true);
            label.TextAlignment = TextAlignment.Center;
            var box = Box(label, active ? "#244640" : "#2B303C", 16, 4);
            Click(box, action);
            return box;
        }

        static Grid Row(params UIElement[] children)
        {
            var grid = new Grid();
            foreach (var child in children)
            {
                Grid.SetColumn(child, grid.ColumnDefinitions.Count);
                grid.ColumnDefinitions.Add(new ColumnDefinition());
                grid.Children.Add(child);
            }
            return grid;
        }

        static DockPanel Pair(UIElement left, UIElement right)
        {
            var panel = new DockPanel();
            DockPanel.SetDock(right, Dock.Right);
            panel.Children.Add(right);
            panel.Children.Add(left);
            return panel;
        }

        static string Accent(string status)
        {
            switch (status)
            {
                case "待确认": return "#FFBC6E";
                case "思考中": return "#C4ABFF";
                case "运行中": return Mint;
                case "已完成": return "#84E6AA";
                case "失败": return "#FF8496";
                default: return Muted;
            }
        }

        static string Amount(long n)
        {
            if (n >= 1000000) return (n / 1000000.0).ToString("0.##") + "M";
            if (n >= 1000) return (n / 1000.0).ToString("0.#") + "K";
            return n.ToString();
        }

        string Id(string key)
        {
            if (!ids.ContainsKey(key)) ids.Add(key, ids.Count + 1);
            return ids[key].ToString("00");
        }

        string Project(string path)
        {
            if (path == null) return "全部项目";
            if (privacy) return "项目 " + Id(path);
            if (path == "") return "未标注项目";
            return path.TrimEnd('\\', '/').Split('\\', '/').Last();
        }

        void Projects(Border anchor)
        {
            var menu = new ContextMenu { PlacementTarget = anchor };
            foreach (string path in new string[] { null }.Concat(board.Items.Select(s => s.Project).Distinct().OrderBy(p => p)))
            {
                var item = new MenuItem { Header = Project(path), IsChecked = project == path };
                if (!privacy && path != null) item.ToolTip = path;
                item.Click += delegate { project = path; scroll = null; count = 12; Draw(); };
                menu.Items.Add(item);
            }
            menuOpen = true;
            menu.Closed += delegate { menuOpen = false; leave.Start(); };
            menu.IsOpen = true;
        }

        static Usage Sum(IEnumerable<Session> items, DateTime start, DateTime end)
        {
            return items.Aggregate(new Usage(), (a, s) => a + s.Between(start, end));
        }

        void Draw()
        {
            Width = expanded ? 472 : 290;
            var area = SystemParameters.WorkArea;
            Left = area.Left + (area.Width - Width) / 2;
            Top = area.Top;
            var items = board.Items.Where(s => (tool == "全部" || s.Tool == tool) &&
                (project == null || project == s.Project)).OrderByDescending(s => s.Status == "待确认")
                .ThenByDescending(s => s.Status == "运行中" || s.Status == "思考中")
                .ThenByDescending(s => s.Updated).ToList();
            var current = items.FirstOrDefault(s => s.Key == selected) ?? items.FirstOrDefault();
            var body = new StackPanel();
            var shell = Box(body, "#FC171B24", 22, expanded ? 11 : 7);
            shell.CornerRadius = new CornerRadius(0, 0, 22, 22);
            shell.Margin = new Thickness(0);
            shell.BorderThickness = new Thickness(1);
            shell.BorderBrush = Ink("#475263");
            Content = shell;
            if (!expanded)
            {
                var quota = board.Quota(current == null ? tool : current.Tool).FirstOrDefault();
                var total = Sum(items, DateTime.Today, DateTime.Today.AddDays(1));
                string status = current == null ? (loaded ? "暂无会话" : "读取中") : current.Status;
                body.Children.Add(Pair(Label("●  " + (current == null ? "余量" : current.Tool) + "   " + status,
                    Accent(status), 13, true), Label(quota == null ? "今日 " + Amount(total.Total) :
                    quota.Label + "  " + quota.Left, White, 12, true)));
                Click(shell, delegate { Open(true); });
                return;
            }

            var folder = Box(Label(Project(project) + "  ▾", Mint, 15, true), "#171B24", 10, 3);
            Click(folder, delegate { Projects(folder); });
            body.Children.Add(Pair(folder, Row(
                Chip(privacy ? "已隐藏" : "隐私", privacy, delegate { privacy = !privacy; Draw(); }),
                Chip(pinned ? "已固定" : "固定", pinned, delegate { pinned = !pinned; Draw(); }),
                Chip("收起", false, ClosePanel))));
            body.Children.Add(Row(Tools.Select(t => Chip(t == "Claude Code" ? "Claude" : t, t == tool, delegate { tool = t; scroll = null; count = 12; Draw(); })).ToArray()));
            var list = new StackPanel { Margin = new Thickness(0, 6, 0, 4) };
            if (page == "额度") Quotas(list);
            else if (page == "统计") Stats(list, items);
            else Tasks(list, items);
            double offset = scroll == null ? 0 : scroll.VerticalOffset;
            scroll = new ScrollViewer { Content = list, MaxHeight = Math.Min(480, Math.Max(100, area.Height - 190)),
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            body.Children.Add(scroll);
            if (board.MissingZstd && (tool == "全部" || tool == "DSH"))
                body.Children.Add(Label("DSH 需要 zstd.exe，请放在应用同目录。", "#FFBC6E", 12));
            scroll.ScrollToVerticalOffset(offset);
            body.Children.Add(Pair(Label(items.Count + " 个会话  ·  " + items.Count(s => s.Status == "待确认") + " 待确认", Muted, 12),
                Label(board.Issues > 0 ? board.Issues + " 项读取异常" : "本机只读  ·  " + DateTime.Now.ToString("HH:mm:ss"),
                board.Issues > 0 ? "#FFBC6E" : Muted, 12)));
            body.Children.Add(Row(Pages.Select(p => Chip(p, p == page, delegate { page = p; scroll = null; Draw(); })).ToArray()));
        }

        void Tasks(StackPanel list, List<Session> items)
        {
            if (items.Count == 0)
            {
                list.Children.Add(Label(loaded ? "当前范围没有会话" : "正在读取本机会话…", White, 16, true));
                list.Children.Add(Label("请检查项目筛选和本机 Codex、Claude Code 的日志目录。", Muted));
            }
            foreach (var s in items.Take(count))
            {
                bool active = selected == s.Key;
                var usage = s.Between(DateTime.MinValue, DateTime.MaxValue);
                var content = new StackPanel();
                string accent = Accent(s.Status);
                content.Children.Add(Pair(Label("●  " + s.Tool + "    " + s.Status, accent, 13, true),
                    Label(s.Updated.ToString("MM/dd  HH:mm"), Muted, 12)));
                content.Children.Add(Label(Project(s.Project) + "  /  会话 " + Id(s.Key), White, 16, true));
                content.Children.Add(Pair(Label(Amount(usage.Total) + " Token     缓存命中 " + usage.Hit, Mint),
                    Label(privacy ? "" : s.Model.Length > 24 ? s.Model.Substring(0, 24) : s.Model, Muted, 12)));
                if (active)
                {
                    content.Children.Add(Label("累计输入  " + usage.Input.ToString("N0") + "      输出  " + usage.Output.ToString("N0")));
                    content.Children.Add(Label("今日  " + s.Between(DateTime.Today, DateTime.Today.AddDays(1)).Total.ToString("N0") +
                        " Token     累计缓存读取  " + usage.Cached.ToString("N0"), Muted));
                }
                var layout = new DockPanel();
                var orb = Orb(accent, s.Status);
                DockPanel.SetDock(orb, Dock.Left);
                layout.Children.Add(orb);
                layout.Children.Add(content);
                var card = Box(layout, active ? "#203139" : "#222732", 17, 10);
                card.BorderBrush = Ink(active ? accent : "#343C49");
                card.BorderThickness = new Thickness(1);
                Click(card, delegate { selected = active ? null : s.Key; Draw(); });
                list.Children.Add(card);
            }
            if (items.Count > count) list.Children.Add(Chip("显示更多会话", false, delegate { count += 12; Draw(); }));
        }

        static Border Orb(string accent, string status)
        {
            var color = Ink(accent).Color;
            var glass = new RadialGradientBrush { GradientOrigin = new Point(.28, .2), RadiusX = .77, RadiusY = .77 };
            glass.GradientStops.Add(new GradientStop(Colors.White, 0));
            glass.GradientStops.Add(new GradientStop(color, .14));
            glass.GradientStops.Add(new GradientStop(Ink("#18243D").Color, .62));
            glass.GradientStops.Add(new GradientStop(color, 1));
            var icon = new Grid();
            string shape = status == "已完成" ? "M 10,21 L 17,28 L 31,13" :
                status == "待确认" ? "M 16,14 L 16,27 M 24,14 L 24,27" :
                "M 3,22 L 10,22 L 13,17 L 17,28 L 21,10 L 25,24 L 28,19 L 31,22 L 37,22";
            icon.Children.Add(new System.Windows.Shapes.Path { Data = Geometry.Parse(shape),
                Stroke = Brushes.White, StrokeThickness = 2, StrokeLineJoin = PenLineJoin.Round });
            return new Border { Child = icon, Background = glass, Width = 42, Height = 42,
                CornerRadius = new CornerRadius(21), BorderBrush = Ink(accent), BorderThickness = new Thickness(1),
                Margin = new Thickness(2, 0, 10, 0) };
        }

        static Border Bar(double fraction)
        {
            var grid = new Grid { Height = 6, Margin = new Thickness(4, 6, 4, 6), Background = Ink("#394351") };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(fraction, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1 - fraction, GridUnitType.Star) });
            grid.Children.Add(new Border { Background = Ink(Mint), CornerRadius = new CornerRadius(3) });
            return Box(grid, "#222732", 5, 0);
        }

        void Quotas(StackPanel list)
        {
            list.Children.Add(Label("账号剩余额度  ·  不受项目筛选影响", Muted));
            foreach (var t in Tools.Skip(1).Where(t => tool == "全部" || tool == t))
            {
                var panel = new StackPanel();
                panel.Children.Add(Label(t, White, 16, true));
                var limits = board.Quota(t);
                if (!limits.Any()) panel.Children.Add(Label("暂无可用快照", Muted));
                foreach (var q in limits)
                {
                    panel.Children.Add(Pair(Label(q.Label), Label(q.Left, Mint, 16, true)));
                    if (!q.Expired) panel.Children.Add(Bar((100 - q.Used) / 100));
                    panel.Children.Add(Label("采样 " + q.Sample.ToString("MM/dd HH:mm") +
                        (q.Reset == DateTime.MinValue ? "     重置时间未知" : "     重置 " + q.Reset.ToString("MM/dd HH:mm")), Muted, 12));
                }
                list.Children.Add(Box(panel, "#222732", 16, 10));
            }
        }

        void Stats(StackPanel list, List<Session> items)
        {
            list.Children.Add(Row(new[] { 1, 7, 30 }.Select(n => Chip(n == 1 ? "今天" : "近 " + n + " 天",
                range == n, delegate { range = n; Draw(); })).ToArray()));
            var end = DateTime.Today.AddDays(1);
            var start = end.AddDays(-range);
            var u = Sum(items, start, end);
            list.Children.Add(Pair(Label(u.Total.ToString("N0") + " Token", White, 20, true), Label("缓存命中 " + u.Hit, Mint)));
            list.Children.Add(Label("输入 " + u.Input.ToString("N0") + "     输出 " + u.Output.ToString("N0") +
                "     缓存读取 " + u.Cached.ToString("N0"), Muted));
            var daily = Enumerable.Range(1, range).Select(i => Sum(items, end.AddDays(-i), end.AddDays(1-i)).Total).ToList();
            double peak = Math.Max(1, daily.Max());
            for (int i = 0; i < range; i++)
            {
                var value = Label(Amount(daily[i]), White, 12);
                value.Width = 65;
                value.TextAlignment = TextAlignment.Right;
                list.Children.Add(Pair(Pair(Bar(daily[i] / peak), value), Label(end.AddDays(-1-i).ToString("MM/dd"), Muted, 12)));
            }
        }
    }
}
