# 余量 · QuotaFlow for Windows

这是 Windows x64 首版，用 C# 和 WPF 实现。建议使用 Windows 10 或 11，需 .NET Framework 4.8。构建脚本使用系统自带的 .NET Framework 编译器，不需要安装 Visual Studio、.NET SDK 或 NuGet 包。

## 构建与运行

从仓库根目录运行以下 PowerShell 命令。构建会覆盖本地同名程序，请先从托盘退出正在运行的版本。

```powershell
.\Windows\build.ps1 -Test
.\dist\Windows\QuotaFlow.exe --demo
```

`--demo` 只使用内置的模拟数据。去掉参数启动本机监控。构建产物中只需保留 `QuotaFlow.exe`，DSH 另需可选的解压工具。

- 悬停屏幕上沿的胶囊临时展开，移开自动收起。单击胶囊或用「固定」保持展开。单击「收起」恢复胶囊。
- 顶部按项目和工具筛选。任务优先展示待确认、运行中及思考中的会话。单击卡片可查看累计输入、输出、缓存读取和今日用量。选中的会话决定收起时优先展示哪个工具的额度。
- 「额度」显示最近的账号快照和可用的重置时间，项目筛选不影响账号额度。重置后显示待更新。没有快照时收起状态显示今日 Token。
- 「统计」按本地日期显示今天、近 7 天或近 30 天的记录。缓存命中率按有缓存读数的总输入加权。缺少可计算的输入时显示横线。
- 在托盘右键菜单中打开浮岛、统计、切换隐私或退出。隐私模式隐藏项目名和模型名。偏好仅本次运行有效，重启后需重新开启。

## 本机数据

正常模式在后台首次扫描，之后每次扫描完成约 3 秒后再次检查。没有登录、联网查询、遥测或写入客户端日志的功能。仅展示项目、模型、会话代号、状态和统计，不展示用户提示、推理过程、命令或回复正文。

| 来源 | 位置与处理 |
| --- | --- |
| Codex | `%USERPROFILE%\.codex\sessions\**\rollout-*.jsonl`，支持用本机绝对路径 `CODEX_HOME` 覆盖根目录。按 response_id 去重，优先使用 token_usage_record，没有时按 token_count 累计值增量计算。只取 Codex 的额度窗口。 |
| Claude Code | `%USERPROFILE%\.claude\projects\**\*.jsonl`，支持本机绝对路径 `CLAUDE_CONFIG_DIR`。按每份文件内的消息 ID 去重，缓存读取和写入计入输入。尝试读取 `%APPDATA%\Claude\plan-usage-history.json` 中的 fh、sd 样本。桌面端账号可能与 CLI 不同。 |
| Antigravity | `%USERPROFILE%\.gemini` 下的 `antigravity` 和 `antigravity-cli`。用系统 winsqlite3 只读查询 conversation_summaries.db 和 conversations 目录中的生成步骤元数据。 |
| DeepSeek DSH | `%USERPROFILE%\.dsh\sessions\**\*.v4.jsonl.zstd`。请将可信的 [zstd.exe](https://github.com/facebook/zstd/releases) 放在程序同一目录，或设置 `QUOTAFLOW_ZSTD` 为它的绝对路径。应用只在检测到 DSH 目录和解压程序时调用，解压结果通过管道读取。 |

Codex 和 Claude Code 按换行增量读取。未写完的行等待下一次写入，损坏或超过 16 MiB 的行计入读取异常。Antigravity 和 DSH 在文件变化时重新读取对应会话。普通活动超过 10 分钟、待确认超过 1 小时没有事件时显示「暂无更新」。状态只反映可读事件。未记录的本机或其他设备用量不在统计中。

## 测试和边界

`-Test` 使用临时模拟日志、SQLite 数据库及 WPF 控件，不读取真实会话。设置 `QUOTAFLOW_ZSTD` 后还会压缩并重新读取模拟 DSH 文件。测试结束后会清理临时数据。

首版以单个文件或会话库计量，子代理单独展示，跨文件重复或分段记录可能影响总数。大目录首次索引可能需要等待。尚未实现 macOS 版的任务接续、历史动作、成本与额度预测、桌面小组件、主题和偏好持久化。四个客户端的 Windows 实际日志格式、不同缩放和多屏行为仍需实机验证。
