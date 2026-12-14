using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Web.Script.Serialization;
using Map = System.Collections.Generic.Dictionary<string, object>;

namespace QuotaFlow
{
    static class Json
    {
        public static Map Parse(string line)
        {
            return new JavaScriptSerializer { MaxJsonLength = 16777216 }.Deserialize<Map>(line);
        }

        public static string Text(this Map row, string key)
        {
            object value;
            return row != null && row.TryGetValue(key, out value) ? value as string ?? "" : "";
        }

        public static Map Child(this Map row, string key)
        {
            object value;
            return row != null && row.TryGetValue(key, out value) ? value as Map : null;
        }

        public static double Number(this Map row, string key, double fallback = 0)
        {
            object value;
            double n;
            return row != null && row.TryGetValue(key, out value) &&
                double.TryParse(Convert.ToString(value, CultureInfo.InvariantCulture),
                    NumberStyles.Float, CultureInfo.InvariantCulture, out n) &&
                n >= 0 && n < 4102444800000 ? n : fallback;
        }

        public static DateTime Epoch(double seconds)
        {
            return seconds > 0 && seconds < 4102444800 ?
                new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(seconds).ToLocalTime() : DateTime.MinValue;
        }
    }

    struct Usage
    {
        public long Input, Output, Cached, Measured;
        public long Total { get { return Input + Output; } }
        public string Hit { get { return Measured == 0 ? "—" : ((double)Cached / Measured).ToString("0.#%"); } }

        public Usage(long input, long output, long cached)
        {
            Input = input;
            Output = output;
            Measured = cached >= 0 && cached <= input ? input : 0;
            Cached = Measured > 0 ? cached : 0;
        }

        public static Usage operator +(Usage a, Usage b)
        {
            return new Usage { Input = a.Input + b.Input, Output = a.Output + b.Output,
                Cached = a.Cached + b.Cached, Measured = a.Measured + b.Measured };
        }
    }

    class Limit
    {
        public int Minutes;
        public double Used;
        public DateTime Sample, Reset;
        public bool Expired { get { return Reset != DateTime.MinValue ? Reset <= DateTime.Now :
            Minutes > 0 && (DateTime.Now - Sample).TotalMinutes >= Minutes; } }
        public string Label { get { return Minutes == 10080 ? "7 天" : Minutes == 0 ? "未标注周期" :
            Minutes % 60 == 0 ? Minutes / 60 + " 小时" : Minutes + " 分钟"; } }
        public string Left { get { return Expired ? "待更新" : (100 - Used).ToString("0.#") + "%"; } }

        public static List<Limit> Claude(string json)
        {
            var rows = Json.Parse(json)["samples"] as System.Collections.IEnumerable;
            var row = rows.OfType<Map>().OrderByDescending(r => r.Number("t")).FirstOrDefault();
            var result = new List<Limit>();
            var sample = Json.Epoch(row.Number("t") / 1000);
            foreach (var key in new[] { "fh", "sd" })
            {
                double used = row.Child("u").Number(key, -1);
                if (sample != DateTime.MinValue && used >= 0 && used <= 100)
                    result.Add(new Limit { Sample = sample, Minutes = key == "fh" ? 300 : 10080, Used = used });
            }
            return result;
        }
    }

    class Session
    {
        public string Tool, Key, Project = "", Model = "", State = "空闲";
        public DateTime Updated;
        public List<Limit> Limits = new List<Limit>();
        public Dictionary<DateTime, Usage> Days = new Dictionary<DateTime, Usage>();

        public string Status
        {
            get
            {
                var age = (DateTime.Now - Updated).TotalMinutes;
                if ((State == "待确认" && age > 60) || ((State == "运行中" || State == "思考中") && age > 10))
                    return "暂无更新";
                return State;
            }
        }

        public Session Snapshot()
        {
            var copy = (Session)MemberwiseClone();
            copy.Days = new Dictionary<DateTime, Usage>(Days);
            return copy;
        }

        public Usage Between(DateTime from, DateTime end)
        {
            return Days.Where(d => d.Key >= from && d.Key < end).Aggregate(new Usage(), (a, d) => a + d.Value);
        }
    }

    class Reader : Session
    {
        Usage previous;
        bool records;
        readonly HashSet<string> messages = new HashSet<string>();
        readonly HashSet<string> calls = new HashSet<string>();

        public void Read(string line)
        {
            var row = Json.Parse(line);
            DateTime date;
            if (!DateTime.TryParse(row.Text("timestamp"), CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out date)) return;
            date = date.ToLocalTime();
            if (Tool == "Claude Code") Claude(row, date);
            else Codex(row.Text("type"), row.Child("payload"), date);
            if (date > Updated) Updated = date;
        }

        void Add(DateTime date, Usage value)
        {
            Usage old;
            Days.TryGetValue(date.Date, out old);
            Days[date.Date] = old + value;
        }

        void Claude(Map row, DateTime date)
        {
            if (row.Text("cwd") != "") Project = row.Text("cwd");
            if (row.Text("type") == "user") { State = "思考中"; return; }
            var msg = row.Child("message");
            if (row.Text("type") != "assistant" || msg == null) return;
            if (msg.Text("model") != "") Model = msg.Text("model");
            string reason = msg.Text("stop_reason");
            State = reason == "tool_use" ? "运行中" : (reason == "end_turn" || reason == "stop_sequence") ? "已完成" : "思考中";
            object content;
            if (msg.TryGetValue("content", out content) && content is object[])
                foreach (var block in ((object[])content).OfType<Map>().Where(b => b.Text("type") == "tool_use"))
                    State = block.Text("name") == "AskUserQuestion" ? "待确认" : "运行中";
            object failed;
            if (row.TryGetValue("isApiErrorMessage", out failed) && true.Equals(failed)) State = "失败";
            var u = msg.Child("usage");
            if (u == null || (msg.Text("id") != "" && !messages.Add(msg.Text("id")))) return;
            long hit = (long)u.Number("cache_read_input_tokens", -1);
            Add(date, new Usage((long)(u.Number("input_tokens") + u.Number("cache_creation_input_tokens")) +
                Math.Max(hit, 0), (long)u.Number("output_tokens"), hit));
        }

        void Codex(string type, Map p, DateTime date)
        {
            if (p == null) return;
            if (type == "session_meta" || type == "turn_context")
            {
                if (p.Text("cwd") != "") Project = p.Text("cwd");
                if (p.Text("model") != "") Model = p.Text("model");
            }
            if (type == "token_usage_record" && p.Child("usage") != null)
            {
                string id = p.Text("response_id");
                if (id != "" && !messages.Add(id)) return;
                if (p.Text("model") != "") Model = p.Text("model");
                // Once per-request records exist, discard the legacy cumulative series.
                if (!records) Days.Clear();
                records = true;
                Add(date, Counts(p.Child("usage")));
            }
            if (type == "response_item")
            {
                switch (p.Text("type"))
                {
                    case "custom_tool_call": case "function_call":
                        calls.Add(p.Text("call_id"));
                        State = p.Text("name").EndsWith("request_user_input") ? "待确认" : "运行中";
                        break;
                    case "custom_tool_call_output": case "function_call_output":
                        calls.Remove(p.Text("call_id"));
                        State = calls.Count > 0 ? "运行中" : "思考中";
                        break;
                }
            }
            if (type != "event_msg") return;
            switch (p.Text("type"))
            {
                case "task_started": case "turn_started": calls.Clear(); State = "思考中"; break;
                case "task_complete": case "turn_complete": State = "已完成"; break;
                case "turn_aborted": State = "已停止"; break;
                case "error": State = "失败"; break;
                case "request_user_input": case "exec_approval_request": case "apply_patch_approval_request":
                    State = "待确认"; break;
                case "token_count":
                    var u = p.Child("info").Child("total_token_usage");
                    if (!records && u != null)
                    {
                        var current = Counts(u);
                        Add(date, new Usage(Math.Max(0, current.Input - previous.Input),
                            Math.Max(0, current.Output - previous.Output),
                            u.ContainsKey("cached_input_tokens") ? Math.Max(0, current.Cached - previous.Cached) : -1));
                        previous = current;
                    }
                    var limits = p.Child("rate_limits");
                    var id = limits.Text("limit_id").ToLowerInvariant();
                    if (id != "" && id != "codex") break;
                    var next = new List<Limit>();
                    foreach (var name in new[] { "primary", "secondary" })
                    {
                        var window = limits.Child(name);
                        double used = window.Number("used_percent", -1);
                        if (used < 0 || used > 100) continue;
                        next.Add(new Limit { Sample = date, Used = used, Reset = Json.Epoch(window.Number("resets_at")),
                            Minutes = (int)window.Number("window_minutes") });
                    }
                    if (next.Count > 0) Limits = next;
                    break;
            }
        }

        static Usage Counts(Map u)
        {
            return new Usage((long)u.Number("input_tokens"), (long)u.Number("output_tokens"),
                (long)u.Number("cached_input_tokens", -1));
        }
    }
}
