# IP 切换器 / 网络工具箱

双端本地小工具：**自动识别当前活动网卡**，把预定义好的网络场景一键应用上去；内置独立 PAC 代理模块、屏幕常亮开关，以及一套网络工具箱。

| 平台 | 版本 | 技术栈 | 配置文件 |
|---|---|---|---|
| macOS | 2.5 | Swift / AppKit（单文件 `main.swift`） | `~/Library/Application Support/IP切换器/configs.json` |
| Windows | v2.5 | C# / WinForms（.NET Framework 4.x，`csc` 编译） | `%APPDATA%\IP切换器\configs.json` |

## 功能

- **物理网卡列表**：一次展开列出全部物理网卡，每项带「获取方式 · 当前 IP · 连接状态」，当前出口按默认路由排第一并高亮；VPN / Bridge 等虚拟服务不列出。
- **场景配置**：自动获取 IP（DHCP）或手动设置静态 IP，含 IP、掩码、网关、DNS、搜索域；支持新建 / 复制 / 编辑 / 改名 / 删除，持久化保存。
- **应用后自动刷新状态**：切换场景（尤其切到 DHCP）后每 0.5 秒自动刷新状态，拿到租约后再等约 1.5 秒让 DNS / 搜索域跟上；等待期间显示「正在获取 DHCP 租约…」，超过 20 秒未拿到会给出提示（不再出现切换后满屏「—」且不再更新）。
- **PAC 自动代理（独立模块）**：主页单独的启用勾选 + PAC 下拉 + 「应用 PAC」；「管理 PAC…」维护多套 PAC（名称 + 地址）；场景可选择应用时是否顺带切换 PAC。
- **屏幕常亮**：一键阻止显示器空闲休眠（退出自动释放，锁屏 / 合盖仍按系统设置）。
- **网络工具箱**：TCP 探测、UDP 探测、子网换算、路由汇总、TCP / UDP 会话、ICMP、端口扫描、主机扫描、WHOIS、DNS、Traceroute，共 11 个页签。
  - **主机扫描**：并发 Ping 网段 / 地址范围 / 指定 IP，带进度条与最终状态；结果按 `✅  IP  时延  MAC  厂商` 排版，MAC 自动补齐被缩写的前导 0，厂商按内置 OUI 表判断，可导出 CSV。
  - 输入框支持粘贴批量数据，自动去掉换行 / 制表符 / 首尾空白；回车即开始探测。
  - Traceroute 逐跳流式刷新，到达目标后停止后续探测；归属地简写为「广东深圳电信 AS17816」这类格式（不含国家、经纬度、双值时延）。

## 仓库结构

```
iptools/
├─ README.md                  # 本文件（双端总览）
├─ .gitignore
├─ data/oui.csv              # 内置 OUI 表（IEEE MA-L，6 位前缀<TAB>厂商名，双端共用）
├─ mac/
│  ├─ main.swift              # macOS 源码（Swift 5 / AppKit）
│  ├─ AppIcon.icns
│  ├─ AppIcon.iconset/
│  ├─ build.sh                # 本地编译 + 组装 .app
│  ├─ screenshots/
│  └─ README.md               # macOS 详细说明
├─ windows/
│  ├─ native/                 # Windows 原生 C# 源码
│  │  ├─ MainForm.cs  Core.cs  Program.cs  Tools.cs  NetCalc.cs  Socks.cs
│  │  └─ app.ico
│  └─ README.md               # Windows 详细说明
└─ .github/workflows/
   ├─ build-macos.yml         # macos-latest 出 .app zip
   └─ build-windows.yml       # windows-latest 用 csc 出 exe zip
```

## 本地构建

### macOS

```bash
cd mac
./build.sh        # swiftc 编译 + 组装 .app + ad-hoc 签名
```

### Windows

```powershell
cd windows\native
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /target:winexe /win32icon:app.ico `
  /r:System.Management.dll /r:System.Web.Extensions.dll `
  /resource:..\..\data\oui.csv,oui.csv `
  /out:IP切换器.exe MainForm.cs Core.cs Program.cs Tools.cs NetCalc.cs Socks.cs
```

## CI 与发布

- 推送到 `main` 或提 PR：两个工作流分别在 `macos-latest` / `windows-latest` 上构建，上传 **artifact**（不发 Release）。
- 打 `v*` 标签（如 `v2.5.0`）：构建完成后自动把 macOS zip 与 Windows zip 挂到对应 Release 附件。
- 版本口径：双端统一为 **2.5**（macOS 与 Windows 同号）；macOS 的免密授权与版本号绑定，换版本后需重新授权一次。

## 平台差异与限制

- **SSH 配置管理器为 macOS 独有**：Windows 版不含 SSH 配置、终端登录、密码保存、`config.d` 导入等功能。
- **Windows 权限**：每次应用网络配置都会弹一次 UAC 授权（Windows 没有 sudoers 式免密通道）。
- **Traceroute（Windows）**：普通权限只能走 ICMP `tracert`；UDP / TCP 跟踪需要管理员原始套接字。`*` 表示该跳不回 ICMP（运营商骨干常见），不代表链路断开。
- **归属地数据**：走第三方免费接口 `ip-api.com`（HTTP 明文），国内 IP 一般到城市级；查询会把对端公网 IP 发给该服务，介意外发可断网使用，该列显示「—」，其他功能不受影响。

## 文档

- [macOS 详细说明](mac/README.md)
- [Windows 详细说明](windows/README.md)
