# IP 切换器 · Windows 版（v2.5）

原生 C# / WinForms 程序，.NET Framework 4.x，`csc` 单文件编译，无需安装。与 macOS 版功能对齐：物理网卡列表、场景配置（DHCP / 静态）、独立 PAC 代理模块、屏幕常亮、网络工具箱（11 个页签）。

> 与 macOS 版的差异：Windows 版**不含** SSH 配置管理器、终端登录、密码保存、`config.d` 导入等功能；每次应用网络配置都会弹一次 UAC 授权。

## 功能

- **物理网卡列表**：只列物理网卡，每项显示 `获取方式 · 当前 IP · 连接状态`，当前出口按默认路由排第一；VPN / 虚拟网卡不列出。
- **场景配置**：自动获取 IP（DHCP）或手动设置静态 IP，字段含 IP、掩码、网关、DNS、搜索域；新建 / 复制 / 编辑 / 改名 / 删除，持久化保存。
- **PAC 独立模块**：主页启用勾选 + PAC 下拉 + 「应用 PAC」+「管理 PAC…」；场景编辑里下拉选择并勾选「应用时启用」，未勾选则不改动系统 PAC。
- **屏幕常亮**：`SetThreadExecutionState` 一键阻止显示器空闲休眠，退出自动释放。
- **应用后自动刷新状态（v2.5）**：应用配置后每 0.8 秒自动刷新，拿到 IP 后再等 3 拍（约 2.4 秒，让 DNS 跟上），最长 20 秒；DHCP 租约未到时 IP 显示「—（正在获取 DHCP 租约…）」，超时给出提示。
- **网络工具箱（11 页签）**：TCP 探测、UDP 探测、子网换算、路由汇总、TCP / UDP 会话、ICMP、端口扫描、主机扫描、WHOIS、DNS、Traceroute。
  - 主机扫描：并发 Ping 显示存活主机 IP / 时延 / MAC / 厂商（OUI 表 `data/oui.csv` 以嵌入资源打包），MAC 自动补齐缩写前导 0，支持导出 CSV。
  - 输入框支持粘贴批量数据，自动去掉换行 / 制表符 / 首尾空白；回车即开始探测。
  - Traceroute 逐跳流式输出，到达目标后停止后续探测；归属地简写为「广东深圳电信 AS17816」格式（不含国家、经纬度、双值时延）。

## 编译

```powershell
cd windows\native
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /target:winexe /win32icon:app.ico `
  /r:System.Management.dll /r:System.Web.Extensions.dll `
  /resource:..\..\data\oui.csv,oui.csv `
  /out:IP切换器.exe MainForm.cs Core.cs Program.cs Tools.cs NetCalc.cs Socks.cs
```

引用程序集：`System.Management.dll`、`System.Web.Extensions.dll`（随 .NET Framework GAC 提供）。

## 命令行入口（自检 / 脚本调用）

| 命令 | 作用 |
|---|---|
| `IP切换器.exe /apply <payload>` | 以提权方式执行一条网络配置（程序内部 UAC 提权子入口），结果写日志 |
| `IP切换器.exe /net <outfile> [alias]` | 导出适配器 / DNS / 搜索域 / 状态框文本到文件 |
| `IP切换器.exe /trace <outfile> [host] [maxHops] [wait]` | 直接跑 Traceroute 并把报告写入文件（默认 `www.baidu.com`、20 跳、1 秒） |
| `IP切换器.exe /diag <outfile>` | 跑一遍配置、适配器、会话、WHOIS、DNS、Traceroute 前 6 跳等自检，写入文件 |
| `IP切换器.exe /tools [trace <host> [run]]` | 直接打开工具箱；`trace` 定位到 Traceroute 页并预填目标，`run` 自动开始 |

## 配置文件

`%APPDATA%\IP切换器\configs.json`，结构：

```json
{
  "configs": [ { "id": "...", "name": "...", "mode": "dhcp|static", "ip": "", "mask": "", "gateway": "", "dns": [], "searchDomains": [], "pacId": "", "pacEnabled": false } ],
  "pacs":    [ { "id": "...", "name": "...", "url": "" } ],
  "settings":{ "pacEnabled": false, "pacId": "" }
}
```

旧版（顶层数组、PAC 内嵌在场景里）启动时自动迁移成上面结构并回写。

## 限制与说明

- **UAC**：Windows 没有 sudoers 式免密通道，每次应用网络配置都会弹一次管理员授权。
- **Traceroute**：普通权限只能走 ICMP `tracert`；UDP / TCP 跟踪需要管理员原始套接字。`*` 表示该跳不回 ICMP（运营商骨干常见），不代表链路断开。
- **归属地数据**：走第三方免费接口 `ip-api.com`（HTTP 明文），国内 IP 一般到城市级；查询会把对端公网 IP 发给该服务，介意外发可断网使用，该列显示「—」。
- 网络操作通过 `netsh` 按接口索引下发；应用配置时提权子进程同样按索引调用，避免网卡名带空格导致的解析问题。

## 源码清单

| 文件 | 职责 |
|---|---|
| `MainForm.cs` | 主窗口：网卡列表、场景编辑、PAC 模块、屏幕常亮、工具箱入口 |
| `Core.cs` | 配置读写、`netsh` 下发、注册表 PAC、适配器枚举 |
| `Program.cs` | 入口、命令行自检参数、提权子流程 |
| `Tools.cs` | 工具箱 11 个页签（探测 / 换算 / 汇总 / 会话 / ICMP / 端口扫描 / 主机扫描 / WHOIS / DNS / Trace） |
| `NetCalc.cs` | 子网换算、路由汇总计算 |
| `Socks.cs` | TCP / UDP 会话枚举与归属地补列 |
| `app.ico` | 程序图标（csc `/win32icon` 内嵌） |
