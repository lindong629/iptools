using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace IpSwitcher
{
    public static class Ui
    {
        public static Font F9() { return new Font("Microsoft YaHei UI", 9f); }
        public static Font FB() { return new Font("Microsoft YaHei UI", 9f, FontStyle.Bold); }
        public static Font Mono() { return new Font("NSimSun", 10f); }

        public static Label Lbl(string text, int x, int y, int w, int h)
        {
            Label l = new Label();
            l.Text = text;
            l.AutoSize = false;
            l.Location = new Point(x, y);
            l.Size = new Size(w, h);
            return l;
        }

        public static Button Btn(string text, int x, int y, int w, int h)
        {
            Button b = new Button();
            b.Text = text;
            b.Location = new Point(x, y);
            b.Size = new Size(w, h);
            b.UseVisualStyleBackColor = true;
            return b;
        }

        public static TextBox Txt(string text, int x, int y, int w)
        {
            TextBox t = new TextBox();
            t.Text = text;
            t.Location = new Point(x, y);
            t.Size = new Size(w, 26);
            return t;
        }

        public static ComboBox Cbo(int x, int y, int w)
        {
            ComboBox c = new ComboBox();
            c.DropDownStyle = ComboBoxStyle.DropDownList;
            c.Location = new Point(x, y);
            c.Size = new Size(w, 26);
            return c;
        }

        public static int Cells(string s)
        {
            int w = 0;
            foreach (char ch in s) w += ch > 255 ? 2 : 1;
            return w;
        }

        public static string PadLabel(string label, int cells)
        {
            int pad = cells - Cells(label) - 2;
            if (pad < 0) pad = 0;
            return label + "：" + new string(' ', pad);
        }

        public static string PadRight(string s, int cells)
        {
            int pad = cells - Cells(s);
            if (pad < 0) pad = 0;
            return s + new string(' ', pad);
        }
    }

    public static class StatusText
    {
        public static string Build(string alias)
        {
            StringBuilder sb = new StringBuilder();
            try
            {
                AdapterInfo a = null;
                foreach (AdapterInfo x in Adapters.All()) if (x.Alias == alias) { a = x; break; }
                if (a == null) throw new Exception("未找到网络适配器「" + alias + "」");

                List<string[]> pairs = new List<string[]>();
                pairs.Add(new string[] { "获取方式", a.Mode == "DHCP" ? "自动（DHCP）" : "手动" });
                string ipText;
                if (a.Ip.Length > 0) ipText = a.Ip;
                else if (a.Mode == "DHCP" && a.LinkUp) ipText = "—（正在获取 DHCP 租约…）";
                else ipText = "（未配置）";
                pairs.Add(new string[] { "IP 地址", ipText });

                int bits = -1;
                int? mb = IpUtil.MaskBits(a.Mask);
                if (mb != null) bits = mb.Value;
                pairs.Add(new string[] { "子网掩码", bits >= 0 ? IpUtil.MaskText(bits) + "（/" + bits + "）" : (a.Mask.Length > 0 ? a.Mask : "（无）") });

                pairs.Add(new string[] { "默认网关", a.Gateway.Length > 0 ? a.Gateway : "（无）" });
                pairs.Add(new string[] { "DNS 服务器", a.Dns.Count > 0 ? string.Join(", ", a.Dns.ToArray()) : "（无）" });
                pairs.Add(new string[] { "搜索域", a.SearchDomains.Count > 0 ? string.Join(", ", a.SearchDomains.ToArray()) : "（无）" });
                if (a.Wins.Length > 0) pairs.Add(new string[] { "WINS 服务器", a.Wins });
                if (a.Metric > 0) pairs.Add(new string[] { "接口跃点数", a.Metric.ToString() });

                string pac = Sys.SystemPacUrl();
                pairs.Add(new string[] { "PAC 自动代理", pac.Length > 0 ? pac : "未设置" });

                string head = "接口：" + alias + "（索引 " + (a.IfIndex > 0 ? a.IfIndex.ToString() : a.Index.ToString()) + "，" + (a.Up ? "已连接" : "已断开") + "）";
                sb.AppendLine(head);
                foreach (string[] pr in pairs) sb.AppendLine(Ui.PadLabel(pr[0], 12) + pr[1]);
            }
            catch (Exception ex)
            {
                sb.AppendLine("读取接口配置失败：" + ex.Message);
            }
            return sb.ToString();
        }
    }

    public static class IpUtil
    {
        public static uint? Parse(string s)
        {
            if (s == null) return null;
            string t = s.Trim();
            string[] p = t.Split('.');
            if (p.Length != 4) return null;
            uint v = 0;
            foreach (string x in p)
            {
                if (x.Length == 0 || x.Length > 3) return null;
                int b;
                if (!int.TryParse(x, out b)) return null;
                if (b < 0 || b > 255) return null;
                v = v * 256 + (uint)b;
            }
            return v;
        }

        public static string ToText(uint v)
        {
            return ((v >> 24) & 255) + "." + ((v >> 16) & 255) + "." + ((v >> 8) & 255) + "." + (v & 255);
        }

        public static uint MaskFromBits(int bits)
        {
            if (bits <= 0) return 0;
            if (bits >= 32) return 0xFFFFFFFF;
            return 0xFFFFFFFFu << (32 - bits);
        }

        public static string MaskText(int bits) { return ToText(MaskFromBits(bits)); }

        public static int? MaskBits(string maskOrLen)
        {
            if (maskOrLen == null) return null;
            string t = maskOrLen.Trim();
            if (t.Length == 0) return null;
            if (t.Contains("/"))
            {
                string[] p = t.Split('/');
                int n;
                if (p.Length >= 2 && int.TryParse(p[1].Trim(), out n))
                    return (n >= 0 && n <= 32) ? (int?)n : null;
                t = p[0].Trim();
            }
            int bare;
            if (t.Length <= 2 && int.TryParse(t.TrimStart('/'), out bare))
                return (bare >= 0 && bare <= 32) ? (int?)bare : null;
            uint? m = Parse(t);
            if (m == null) return null;
            int bits = 0;
            for (int i = 0; i < 32; i++)
            {
                if ((m.Value & (1u << (31 - i))) != 0) bits++; else break;
            }
            if (MaskFromBits(bits) != m.Value) return null;
            return bits;
        }

        public static bool IsIPv4(string s)
        {
            return Parse(s) != null;
        }
    }

    public class ApplyRequest
    {
        public string Alias = "";
        public int Index = 0;
        public string Mode = "dhcp";
        public string Ip = "";
        public string Mask = "";
        public string Gateway = "";
        public List<string> Dns = new List<string>();
        public List<string> Suffixes = new List<string>();
        public string PacUrl = null;
        public bool PacOnly = false;

        public void WriteTo(string path)
        {
            StringBuilder sb = new StringBuilder();
            sb.AppendLine("alias=" + Alias);
            sb.AppendLine("idx=" + Index);
            sb.AppendLine("mode=" + Mode);
            sb.AppendLine("ip=" + Ip);
            sb.AppendLine("mask=" + Mask);
            sb.AppendLine("gw=" + Gateway);
            sb.AppendLine("dns=" + string.Join(",", Dns.ToArray()));
            sb.AppendLine("suffix=" + string.Join(",", Suffixes.ToArray()));
            sb.AppendLine("pac=" + (PacUrl == null ? "" : PacUrl));
            sb.AppendLine("pacOnly=" + (PacOnly ? "1" : "0"));
            System.IO.File.WriteAllText(path, sb.ToString(), new UTF8Encoding(false));
        }

        public static ApplyRequest ReadFrom(string path)
        {
            ApplyRequest r = new ApplyRequest();
            foreach (string raw in System.IO.File.ReadAllLines(path, Encoding.UTF8))
            {
                int eq = raw.IndexOf('=');
                if (eq <= 0) continue;
                string k = raw.Substring(0, eq).Trim();
                string v = raw.Substring(eq + 1).Trim();
                if (k == "alias") r.Alias = v;
                else if (k == "idx") int.TryParse(v, out r.Index);
                else if (k == "mode") r.Mode = v;
                else if (k == "ip") r.Ip = v;
                else if (k == "mask") r.Mask = v;
                else if (k == "gw") r.Gateway = v;
                else if (k == "dns") r.Dns = SplitList(v);
                else if (k == "suffix") r.Suffixes = SplitList(v);
                else if (k == "pac") r.PacUrl = v;
                else if (k == "pacOnly") r.PacOnly = (v == "1");
            }
            return r;
        }

        static List<string> SplitList(string v)
        {
            List<string> r = new List<string>();
            if (v == null) return r;
            foreach (string s in v.Split(','))
            {
                string t = s.Trim();
                if (t.Length > 0) r.Add(t);
            }
            return r;
        }
    }

    public static class Applier
    {
        public static string LogPath(string payload) { return payload + ".log"; }

        public static string BuildCommands(ApplyRequest r)
        {
            StringBuilder sb = new StringBuilder();
            string target = r.Index > 0 ? r.Index.ToString() : "\"" + r.Alias + "\"";
            if (r.Mode == "dhcp")
            {
                sb.AppendLine("netsh interface ipv4 set address " + target + " source=dhcp");
                if (r.Dns.Count > 0)
                {
                    sb.AppendLine("netsh interface ipv4 set dnsservers " + target + " static " + r.Dns[0] + " primary");
                    for (int i = 1; i < r.Dns.Count; i++)
                        sb.AppendLine("netsh interface ipv4 add dnsservers " + target + " " + r.Dns[i] + " index=" + (i + 1));
                }
                else sb.AppendLine("netsh interface ipv4 set dnsservers " + target + " source=dhcp");
            }
            else
            {
                if (r.Gateway.Length > 0)
                    sb.AppendLine("netsh interface ipv4 set address " + target + " static " + r.Ip + " " + r.Mask + " " + r.Gateway);
                else
                    sb.AppendLine("netsh interface ipv4 set address " + target + " static " + r.Ip + " " + r.Mask);
                if (r.Dns.Count > 0)
                {
                    sb.AppendLine("netsh interface ipv4 set dnsservers " + target + " static " + r.Dns[0] + " primary");
                    for (int i = 1; i < r.Dns.Count; i++)
                        sb.AppendLine("netsh interface ipv4 add dnsservers " + target + " " + r.Dns[i] + " index=" + (i + 1));
                }
                else sb.AppendLine("netsh interface ipv4 set dnsservers " + target + " source=dhcp");
            }
            return sb.ToString().TrimEnd();
        }

        public static void Execute(ApplyRequest r, StringBuilder log)
        {
            if (!r.PacOnly)
            {
                string cmds = BuildCommands(r);
                log.AppendLine("--- 执行 ---");
                log.AppendLine(cmds);
                List<string> lines = new List<string>();
                foreach (string one in cmds.Split('\n'))
                {
                    string t = one.Trim();
                    if (t.Length == 0) continue;
                    lines.Add(t);
                }
                foreach (string line in lines)
                {
                    List<string> args = Cmd.Split(line);
                    string argsText = string.Join(" ", args.GetRange(1, args.Count - 1).ToArray());
                    string outp = Netsh.Run(argsText.Split(' '));
                    log.AppendLine("$ " + line);
                    if (outp.Trim().Length > 0) log.AppendLine(outp.Trim());
                }

                // 连接特定后缀（Domain）：用 WMI 写入
                try
                {
                    string suffix = r.Suffixes.Count > 0 ? r.Suffixes[0] : "";
                    using (System.Management.ManagementObjectSearcher s = new System.Management.ManagementObjectSearcher(
                        "root\\CIMV2", "SELECT * FROM Win32_NetworkAdapterConfiguration WHERE Index = " + r.Index))
                    using (System.Management.ManagementObjectCollection col = s.Get())
                    {
                        foreach (System.Management.ManagementObject mo in col)
                        {
                            System.Management.ManagementBaseObject inParams = mo.GetMethodParameters("SetDNSDomain");
                            inParams["DNSDomain"] = suffix;
                            mo.InvokeMethod("SetDNSDomain", inParams, null);
                            log.AppendLine("后缀已设置：" + (suffix.Length == 0 ? "（清空）" : suffix));
                            mo.Dispose();
                        }
                    }
                }
                catch (Exception ex) { log.AppendLine("设置后缀失败：" + ex.Message); }
            }

            if (r.PacUrl != null)
            {
                try
                {
                    Sys.SetPac(r.PacUrl);
                    log.AppendLine("PAC 已设置为：" + (r.PacUrl.Length == 0 ? "（关闭）" : r.PacUrl));
                }
                catch (Exception ex) { log.AppendLine("PAC 设置失败：" + ex.Message); }
            }
        }
    }

    public static class Cmd
    {
        public static List<string> Split(string line)
        {
            List<string> parts = new List<string>();
            StringBuilder cur = new StringBuilder();
            bool quote = false;
            foreach (char ch in line)
            {
                if (ch == '"') { quote = !quote; continue; }
                if (ch == ' ' && !quote)
                {
                    if (cur.Length > 0) { parts.Add(cur.ToString()); cur.Length = 0; }
                    continue;
                }
                cur.Append(ch);
            }
            if (cur.Length > 0) parts.Add(cur.ToString());
            return parts;
        }
    }

    public class Program
    {
        [STAThread]
        public static void Main(string[] args)
        {
            if (args.Length >= 2 && args[0] == "/apply")
            {
                string payload = args[1];
                StringBuilder log = new StringBuilder();
                int code = 0;
                try
                {
                    ApplyRequest r = ApplyRequest.ReadFrom(payload);
                    Applier.Execute(r, log);
                }
                catch (Exception ex)
                {
                    log.AppendLine("失败：" + ex.Message);
                    code = 1;
                }
                try { System.IO.File.WriteAllText(Applier.LogPath(payload), log.ToString(), new UTF8Encoding(false)); } catch { }
                Environment.Exit(code);
                return;
            }

            if (args.Length >= 2 && args[0] == "/net")
            {
                StringBuilder sb = new StringBuilder();
                try
                {
                    string alias = args.Length >= 3 ? args[2] : Adapters.ActiveAlias();
                    sb.AppendLine("== 适配器 DNS / 搜索域 ==");
                    foreach (AdapterInfo a in Adapters.All())
                    {
                        sb.AppendLine(a.Alias + " | " + a.Mode + " | IP " + (a.Ip.Length > 0 ? a.Ip : "-") + " | DNS " + (a.Dns.Count > 0 ? string.Join(", ", a.Dns.ToArray()) : "-") + " | 搜索域 " + (a.SearchDomains.Count > 0 ? string.Join(", ", a.SearchDomains.ToArray()) : "-"));
                    }
                    sb.AppendLine();
                    if (alias.Length > 0) sb.Append(StatusText.Build(alias));
                    else sb.AppendLine("（未找到已连接且有网关的适配器）");
                    string[] g = Adapters.GlobalSearchList();
                    sb.AppendLine("系统搜索域列表：" + (g.Length > 0 ? string.Join(", ", g) : "（无）"));
                }
                catch (Exception ex) { sb.AppendLine("错误：" + ex); }
                System.IO.File.WriteAllText(args[1], sb.ToString(), new UTF8Encoding(false));
                Environment.Exit(0);
                return;
            }

            if (args.Length >= 2 && args[0] == "/trace")
            {
                string host = args.Length >= 3 ? args[2] : "www.baidu.com";
                int mh = 20, ws = 1;
                if (args.Length >= 4) int.TryParse(args[3], out mh);
                if (args.Length >= 5) int.TryParse(args[4], out ws);
                if (mh < 1) mh = 1;
                if (mh > 64) mh = 64;
                if (ws < 1) ws = 1;
                if (ws > 5) ws = 5;
                string report;
                try { report = ToolsForm.TraceReport(host, mh, ws); }
                catch (Exception ex) { report = "错误：" + ex; }
                System.IO.File.WriteAllText(args[1], report, new UTF8Encoding(false));
                Environment.Exit(0);
                return;
            }

            if (args.Length >= 2 && args[0] == "/diag")
            {
                StringBuilder sb = new StringBuilder();
                try
                {
                    Store.Load();
                    sb.AppendLine("== 配置 ==");
                    sb.AppendLine("场景数 " + Store.Configs.Count + "，PAC " + Store.Pacs.Count);
                    foreach (ConfigItem c in Store.Configs) sb.AppendLine("  " + c.Name + " | " + c.Mode + " | " + c.Ip + " | " + c.Mask + " | " + string.Join(",", c.Dns.ToArray()));
                    sb.AppendLine("== 适配器 ==");
                    foreach (AdapterInfo a in Adapters.All())
                        sb.AppendLine("  [" + a.Index + "] " + a.Alias + " up=" + a.Up + " phy=" + a.Physical + " " + a.Mode + " " + a.Ip);
                    sb.AppendLine("当前出口：" + Adapters.ActiveAlias());
                    sb.AppendLine("== 状态框 ==");
                    sb.AppendLine(StatusText.Build(Adapters.ActiveAlias()));
                    sb.AppendLine("== 子网换算 ==");
                    sb.AppendLine(Subnet.Report("192.168.168.0/24", "", 4));
                    sb.AppendLine("== 路由汇总 ==");
                    sb.AppendLine(Summary.Report("10.0.0.0/25\r\n10.0.0.128/25\r\n10.0.1.0/25"));
                    sb.AppendLine("== 会话 ==");
                    List<string[]> tcpRows = Socks.List(true);
                    sb.AppendLine("TCP 会话 " + tcpRows.Count + " 条（含 IPv4/IPv6）");
                    List<string> ips = new List<string>();
                    int shown = 0;
                    foreach (string[] r in tcpRows)
                    {
                        if (r[5] != "ESTABLISHED") continue;
                        if (shown >= 8) break;
                        sb.AppendLine("  " + r[3] + " -> " + r[4] + " " + r[5] + " pid=" + r[2]);
                        string addr = Socks.Address(r[4]);
                        if (addr.Length > 0 && !Geo.IsPrivate(addr)) ips.Add(addr);
                        shown++;
                    }
                    int udpN = Socks.List(false).Count;
                    sb.AppendLine("UDP 会话 " + udpN + " 条");
                    Geo.Fill(ips);
                    foreach (string ip in ips) sb.AppendLine("  归属地 " + ip + " → " + Geo.Full(ip));
                    sb.AppendLine();
                    sb.AppendLine("== 会话与 netstat 对账 ==");
                    sb.AppendLine(Socks.CompareWithNetstat());
                    sb.AppendLine("== WHOIS 片段 ==");
                    string who = Probes.Whois("223.5.5.5", 5000);
                    string[] wl = who.Replace("\r", "").Split('\n');
                    for (int i = 0; i < Math.Min(8, wl.Length); i++) sb.AppendLine("  " + wl[i]);
                    sb.AppendLine("== DNS ==");
                    sb.AppendLine(DnsQuery.Query("www.baidu.com", "A", "223.5.5.5", 3000));
                    sb.AppendLine("== Traceroute 前 6 跳 ==");
                    for (int hop = 1; hop <= 6; hop++)
                    {
                        System.Net.NetworkInformation.PingReply r = new System.Net.NetworkInformation.Ping().Send("www.baidu.com", 900, new byte[32], new System.Net.NetworkInformation.PingOptions(hop, true));
                        string addr = r.Address == null ? "" : r.Address.ToString();
                        if (addr.Length > 0) Geo.Fill(new List<string>(new string[] { addr }));
                        sb.AppendLine("  " + hop + "  " + addr + "  " + r.Status + "  " + r.RoundtripTime + "ms  " + (addr.Length > 0 ? Geo.Text(addr) : ""));
                    }
                    sb.AppendLine("== 屏幕常亮 ==");
                    sb.AppendLine("KeepAwake(on)=" + Sys.KeepAwake(true) + " KeepAwake(off)=" + Sys.KeepAwake(false));
                }
                catch (Exception ex) { sb.AppendLine("诊断异常：" + ex); }
                System.IO.File.WriteAllText(args[1], sb.ToString(), new UTF8Encoding(false));
                Environment.Exit(0);
                return;
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            if (args.Length >= 1 && args[0] == "/tools")
            {
                // 直接打开网络工具箱（/tools trace 打开 Traceroute 页并预填目标），便于自检
                string host = args.Length >= 3 ? args[2] : "";
                int tab = args.Length >= 2 && args[1] == "trace" ? 10 : 0;
                Application.Run(new ToolsForm(tab, host, args.Length >= 4 && args[3] == "run"));
                return;
            }
            Store.Load();
            Application.Run(new MainForm());
        }
    }
}



