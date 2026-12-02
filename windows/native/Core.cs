using System;
using System.Collections;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Management;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

namespace IpSwitcher
{
    public class PacItem
    {
        public string Id = "";
        public string Name = "";
        public string Url = "";
    }

    public class ConfigItem
    {
        public string Id = "";
        public string Name = "";
        public string Mode = "dhcp";
        public string Ip = "";
        public string Mask = "255.255.255.0";
        public string Gateway = "";
        public List<string> Dns = new List<string>();
        public List<string> SearchDomains = new List<string>();
        public string PacId = "";
        public bool PacEnabled = false;
    }

    public class Settings
    {
        public bool PacEnabled = false;
        public string PacId = "";
    }

    public class Store
    {
        public static List<ConfigItem> Configs = new List<ConfigItem>();
        public static List<PacItem> Pacs = new List<PacItem>();
        public static Settings Setting = new Settings();

        public static string Dir
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "IP切换器"); }
        }

        public static string FilePath
        {
            get { return Path.Combine(Dir, "configs.json"); }
        }

        public static string NewId() { return Guid.NewGuid().ToString(); }

        public static ConfigItem NewConfig(string name, string mode)
        {
            ConfigItem c = new ConfigItem();
            c.Id = NewId();
            c.Name = name;
            c.Mode = mode;
            return c;
        }

        static string J(string s)
        {
            if (s == null) return "";
            StringBuilder sb = new StringBuilder();
            foreach (char ch in s)
            {
                if (ch == '\\') sb.Append("\\\\");
                else if (ch == '"') sb.Append("\\\"");
                else if (ch == '\r') sb.Append("\\r");
                else if (ch == '\n') sb.Append("\\n");
                else if (ch == '\t') sb.Append("\\t");
                else if (ch < 32) sb.Append("\\u").Append(((int)ch).ToString("x4"));
                else sb.Append(ch);
            }
            return sb.ToString();
        }

        static string Arr(List<string> items)
        {
            List<string> parts = new List<string>();
            foreach (string s in items)
            {
                if (s == null) continue;
                string t = s.Trim();
                if (t.Length == 0) continue;
                parts.Add("\"" + J(t) + "\"");
            }
            return "[" + string.Join(", ", parts.ToArray()) + "]";
        }

        public static string ToJson()
        {
            StringBuilder sb = new StringBuilder();
            sb.Append("{\r\n  \"configs\": [\r\n");
            List<string> items = new List<string>();
            foreach (ConfigItem c in Configs)
            {
                StringBuilder one = new StringBuilder();
                one.Append("    {\r\n");
                one.Append("      \"id\": \"").Append(J(c.Id)).Append("\",\r\n");
                one.Append("      \"name\": \"").Append(J(c.Name)).Append("\",\r\n");
                one.Append("      \"mode\": \"").Append(J(c.Mode)).Append("\",\r\n");
                one.Append("      \"ip\": \"").Append(J(c.Ip)).Append("\",\r\n");
                one.Append("      \"mask\": \"").Append(J(c.Mask)).Append("\",\r\n");
                one.Append("      \"gateway\": \"").Append(J(c.Gateway)).Append("\",\r\n");
                one.Append("      \"dns\": ").Append(Arr(c.Dns)).Append(",\r\n");
                one.Append("      \"searchDomains\": ").Append(Arr(c.SearchDomains)).Append(",\r\n");
                one.Append("      \"pacId\": \"").Append(J(c.PacId)).Append("\",\r\n");
                one.Append("      \"pacEnabled\": ").Append(c.PacEnabled ? "true" : "false").Append("\r\n");
                one.Append("    }");
                items.Add(one.ToString());
            }
            if (items.Count > 0) sb.Append(string.Join(",\r\n", items.ToArray())).Append("\r\n");
            sb.Append("  ],\r\n  \"pacs\": [\r\n");
            List<string> pits = new List<string>();
            foreach (PacItem p in Pacs)
            {
                StringBuilder one = new StringBuilder();
                one.Append("    {\r\n");
                one.Append("      \"id\": \"").Append(J(p.Id)).Append("\",\r\n");
                one.Append("      \"name\": \"").Append(J(p.Name)).Append("\",\r\n");
                one.Append("      \"url\": \"").Append(J(p.Url)).Append("\"\r\n");
                one.Append("    }");
                pits.Add(one.ToString());
            }
            if (pits.Count > 0) sb.Append(string.Join(",\r\n", pits.ToArray())).Append("\r\n");
            sb.Append("  ],\r\n  \"settings\": {\r\n");
            sb.Append("    \"pacEnabled\": ").Append(Setting.PacEnabled ? "true" : "false").Append(",\r\n");
            sb.Append("    \"pacId\": \"").Append(J(Setting.PacId)).Append("\"\r\n");
            sb.Append("  }\r\n}\r\n");
            return sb.ToString();
        }

        public static void Save()
        {
            try
            {
                if (!Directory.Exists(Dir)) Directory.CreateDirectory(Dir);
                System.IO.File.WriteAllText(FilePath, ToJson(), new UTF8Encoding(false));
            }
            catch { }
        }

        static List<string> Strings(object o)
        {
            List<string> r = new List<string>();
            if (o == null) return r;
            if (o is string)
            {
                string s = ((string)o).Trim();
                if (s.Length > 0) r.Add(s);
                return r;
            }
            if (o is object[])
            {
                foreach (object x in (object[])o) if (x != null)
                    {
                        string s = x.ToString().Trim();
                        if (s.Length > 0) r.Add(s);
                    }
                return r;
            }
            if (o is ArrayList)
            {
                foreach (object x in (ArrayList)o) if (x != null)
                    {
                        string s = x.ToString().Trim();
                        if (s.Length > 0) r.Add(s);
                    }
            }
            return r;
        }

        static string S(Dictionary<string, object> d, string key)
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return "";
            return d[key].ToString();
        }

        static bool B(Dictionary<string, object> d, string key)
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return false;
            object o = d[key];
            if (o is bool) return (bool)o;
            string s = o.ToString().Trim().ToLowerInvariant();
            return s == "true" || s == "1";
        }

        static List<Dictionary<string, object>> Dicts(object o)
        {
            List<Dictionary<string, object>> r = new List<Dictionary<string, object>>();
            if (o == null) return r;
            if (o is object[])
            {
                foreach (object x in (object[])o) if (x is Dictionary<string, object>) r.Add((Dictionary<string, object>)x);
            }
            return r;
        }

        public static void Load()
        {
            Configs = new List<ConfigItem>();
            Pacs = new List<PacItem>();
            Setting = new Settings();
            try
            {
                if (System.IO.File.Exists(FilePath))
                {
                    string raw = System.IO.File.ReadAllText(FilePath, Encoding.UTF8);
                    if (raw.Trim().Length > 0)
                    {
                        JavaScriptSerializer js = new JavaScriptSerializer();
                        js.MaxJsonLength = 16 * 1024 * 1024;
                        object parsed = js.DeserializeObject(raw);
                        if (parsed is Dictionary<string, object>)
                        {
                            Dictionary<string, object> root = (Dictionary<string, object>)parsed;
                            foreach (Dictionary<string, object> c in Dicts(root.ContainsKey("configs") ? root["configs"] : null))
                            {
                                ConfigItem nc = NewConfig(S(c, "name"), S(c, "mode"));
                                string id = S(c, "id"); if (id.Length > 0) nc.Id = id;
                                nc.Ip = S(c, "ip");
                                string m = S(c, "mask"); if (m.Length > 0) nc.Mask = m;
                                nc.Gateway = S(c, "gateway");
                                nc.Dns = Strings(c.ContainsKey("dns") ? c["dns"] : null);
                                nc.SearchDomains = Strings(c.ContainsKey("searchDomains") ? c["searchDomains"] : null);
                                nc.PacId = S(c, "pacId");
                                nc.PacEnabled = B(c, "pacEnabled");
                                Configs.Add(nc);
                            }
                            foreach (Dictionary<string, object> p in Dicts(root.ContainsKey("pacs") ? root["pacs"] : null))
                            {
                                PacItem np = new PacItem();
                                np.Id = S(p, "id");
                                if (np.Id.Length == 0) np.Id = NewId();
                                np.Name = S(p, "name");
                                np.Url = S(p, "url");
                                Pacs.Add(np);
                            }
                            if (root.ContainsKey("settings") && root["settings"] is Dictionary<string, object>)
                            {
                                Dictionary<string, object> st = (Dictionary<string, object>)root["settings"];
                                Setting.PacEnabled = B(st, "pacEnabled");
                                Setting.PacId = S(st, "pacId");
                            }
                        }
                    }
                }
            }
            catch { }
            if (Configs.Count == 0) Defaults();
            Save();
        }

        static void Defaults()
        {
            ConfigItem dhcp = NewConfig("自动获取 (DHCP)", "dhcp");
            Configs = new List<ConfigItem>(new ConfigItem[] { dhcp });

            PacItem p1 = new PacItem(); p1.Id = NewId(); p1.Name = "PAC 1"; p1.Url = "";
            PacItem p2 = new PacItem(); p2.Id = NewId(); p2.Name = "PAC 2"; p2.Url = "";
            Pacs = new List<PacItem>(new PacItem[] { p1, p2 });
            Setting.PacEnabled = false;
            Setting.PacId = p1.Id;
        }

        public static ConfigItem ById(string id)
        {
            foreach (ConfigItem c in Configs) if (c.Id == id) return c;
            return null;
        }

        public static PacItem PacById(string id)
        {
            foreach (PacItem p in Pacs) if (p.Id == id) return p;
            return null;
        }

        public static string PacName(string id)
        {
            PacItem p = PacById(id);
            return p == null ? "" : p.Name;
        }

        public static string PacUrl(string id)
        {
            PacItem p = PacById(id);
            return p == null ? "" : p.Url;
        }
    }

    public static class Netsh
    {
        public static string Run(params string[] args)
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "netsh.exe");
                List<string> q = new List<string>();
                foreach (string a in args) q.Add(a);
                psi.Arguments = string.Join(" ", q.ToArray());
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                using (Process p = Process.Start(psi))
                {
                    MemoryStream ms = new MemoryStream();
                    p.StandardOutput.BaseStream.CopyTo(ms);
                    string err = p.StandardError.ReadToEnd();
                    p.WaitForExit();
                    byte[] bytes = ms.ToArray();
                    string text = "";
                    try { text = new UTF8Encoding(false, true).GetString(bytes); }
                    catch { text = Encoding.GetEncoding(936).GetString(bytes); }
                    if (text.Trim().Length == 0 && err.Trim().Length > 0) text = err;
                    return text.TrimEnd();
                }
            }
            catch (Exception ex) { return "netsh 执行失败：" + ex.Message; }
        }

        public static string RunExternal(string exe, string arguments)
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = exe;
                psi.Arguments = arguments;
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                using (Process p = Process.Start(psi))
                {
                    MemoryStream ms = new MemoryStream();
                    string err;
                    using (Stream st = p.StandardOutput.BaseStream) st.CopyTo(ms);
                    err = p.StandardError.ReadToEnd();
                    p.WaitForExit();
                    byte[] bytes = ms.ToArray();
                    string text = "";
                    try { text = new UTF8Encoding(false, true).GetString(bytes); }
                    catch { try { text = Encoding.GetEncoding(936).GetString(bytes); } catch { text = ""; } }
                    if (text.Trim().Length == 0 && err.Trim().Length > 0) text = err;
                    return text.TrimEnd();
                }
            }
            catch (Exception) { return ""; }
        }

        public static int InterfaceIndex(string alias)        {
            try
            {
                foreach (AdapterInfo a in Adapters.All()) if (a.Alias == alias) return a.IfIndex;
            }
            catch { }
            return 0;
        }
    }

    public class AdapterInfo
    {
        public string Alias = "";
        public string Description = "";
        public int Index = 0;
        public int IfIndex = 0;
        public bool Enabled = false;
        public bool Up = false;
        public bool LinkUp = false;
        public string Mode = "DHCP";
        public string Ip = "";
        public string Mask = "";
        public string Gateway = "";
        public List<string> Dns = new List<string>();
        public int Metric = 0;
        public string Suffix = "";
        public List<string> SearchDomains = new List<string>();
        public string Wins = "";
        public bool Physical = false;
    }

    public static class Adapters
    {
        static List<AdapterInfo> cache = null;
        static DateTime cacheAt = DateTime.MinValue;

        static string[] globalSearch = null;

        static void AppendDomain(List<string> list, string d)
        {
            if (d == null) return;
            string t = d.Trim().TrimEnd('.');
            if (t.Length == 0) return;
            foreach (string x in list) if (string.Equals(x, t, StringComparison.OrdinalIgnoreCase)) return;
            list.Add(t);
        }

        // 系统级搜索域后缀列表：注册表 SearchList / Domain（DNS 后缀搜索列表）
        public static string[] GlobalSearchList()
        {
            if (globalSearch != null) return globalSearch;
            List<string> r = new List<string>();
            try
            {
                using (RegistryKey k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\Tcpip\Parameters"))
                {
                    if (k != null)
                    {
                        object s = k.GetValue("SearchList");
                        if (s != null)
                        {
                            foreach (string part in s.ToString().Split(new char[] { ',', ' ', ';' })) AppendDomain(r, part);
                        }
                        object d = k.GetValue("Domain");
                        if (d != null) AppendDomain(r, d.ToString());
                    }
                }
            }
            catch { }
            globalSearch = r.ToArray();
            return globalSearch;
        }

        public static void Invalidate() { cache = null; globalSearch = null; }

        public static List<AdapterInfo> All()
        {
            if (cache != null && (DateTime.Now - cacheAt).TotalSeconds < 3) return cache;
            List<AdapterInfo> rows = new List<AdapterInfo>();
            try
            {
                string q1 = "SELECT Index, NetConnectionID, Name, NetEnabled, PhysicalAdapter, NetConnectionStatus FROM Win32_NetworkAdapter WHERE NetConnectionID IS NOT NULL";
                List<Dictionary<string, object>> adapters = Wmi.Query(q1);
                List<Dictionary<string, object>> confs = Wmi.Query("SELECT Index, InterfaceIndex, DHCPEnabled, IPAddress, IPSubnet, DefaultIPGateway, DNSServerSearchOrder, IPConnectionMetric, DNSDomain, WINSPrimaryServer, WINSSecondaryServer FROM Win32_NetworkAdapterConfiguration");
                Dictionary<int, Dictionary<string, object>> confMap = new Dictionary<int, Dictionary<string, object>>();
                foreach (Dictionary<string, object> c in confs)
                {
                    int idx = Wmi.Int(c, "Index");
                    if (!confMap.ContainsKey(idx)) confMap[idx] = c;
                }
                foreach (Dictionary<string, object> a in adapters)
                {
                    string alias = Wmi.Str(a, "NetConnectionID");
                    if (alias.Length == 0) continue;
                    AdapterInfo info = new AdapterInfo();
                    info.Alias = alias;
                    info.Description = Wmi.Str(a, "Name");
                    info.Index = Wmi.Int(a, "Index");
                    info.Enabled = Wmi.Bool(a, "NetEnabled");
                    bool physical = Wmi.Bool(a, "PhysicalAdapter");
                    if (confMap.ContainsKey(info.Index))
                    {
                        Dictionary<string, object> c = confMap[info.Index];
                        info.IfIndex = Wmi.Int(c, "InterfaceIndex");
                        bool dhcp = Wmi.Bool(c, "DHCPEnabled");
                        info.Mode = dhcp ? "DHCP" : "手动";
                        string[] ips = Wmi.Strs(c, "IPAddress");
                        foreach (string s in ips) if (s.Contains(".") && !s.StartsWith("169.254.")) { info.Ip = s; break; }
                        string[] masks = Wmi.Strs(c, "IPSubnet");
                        for (int i = 0; i < masks.Length; i++)
                        {
                            if (i < ips.Length && ips[i] == info.Ip) { info.Mask = masks[i]; break; }
                        }
                        if (info.Mask.Length == 0)
                        {
                            foreach (string s in masks) if (s.Contains(".")) { info.Mask = s; break; }
                        }
                        string[] gws = Wmi.Strs(c, "DefaultIPGateway");
                        if (gws.Length > 0) info.Gateway = gws[0];
                        info.Dns = new List<string>();
                        foreach (string d in Wmi.Strs(c, "DNSServerSearchOrder"))
                        {
                            string t = d.Trim();
                            if (t.Length > 0 && !info.Dns.Contains(t)) info.Dns.Add(t);
                        }
                        info.Metric = Wmi.Int(c, "IPConnectionMetric");
                        info.Suffix = Wmi.Str(c, "DNSDomain");
                        info.SearchDomains = new List<string>();
                        AppendDomain(info.SearchDomains, info.Suffix);
                        foreach (string d in GlobalSearchList()) AppendDomain(info.SearchDomains, d);
                        string w1 = Wmi.Str(c, "WINSPrimaryServer");
                        string w2 = Wmi.Str(c, "WINSSecondaryServer");
                        if (w1.Length > 0) info.Wins = w2.Length > 0 ? w1 + ", " + w2 : w1;
                        info.Up = info.Enabled && info.Ip.Length > 0;
                    }
                    else
                    {
                        info.Up = false;
                        if (info.IfIndex == 0) info.IfIndex = 0;
                    }
                    int ncs = Wmi.Int(a, "NetConnectionStatus");
                    info.LinkUp = ncs == 2;
                    info.Physical = physical;
                    rows.Add(info);
                }
            }
            catch { }
            rows.Sort(delegate (AdapterInfo x, AdapterInfo y) { return x.Index.CompareTo(y.Index); });
            cache = rows;
            cacheAt = DateTime.Now;
            return rows;
        }

        public static List<AdapterInfo> Physical()
        {
            List<AdapterInfo> all = All();
            List<AdapterInfo> r = new List<AdapterInfo>();
            foreach (AdapterInfo a in all) if (a.Physical) r.Add(a);
            return r.Count > 0 ? r : all;
        }

        public static string ActiveAlias()
        {
            try
            {
                foreach (AdapterInfo a in All())
                {
                    if (!a.Up || a.Gateway.Length == 0) continue;
                    return a.Alias;
                }
            }
            catch { }
            return "";
        }

        public static bool IsWifi(AdapterInfo a)
        {
            string s = (a.Alias + " " + a.Description).ToLowerInvariant();
            return s.Contains("wi-fi") || s.Contains("wifi") || s.Contains("wlan") || s.Contains("wireless");
        }

        /// 排序：物理链路已连接优先，其次有 IP，最后按索引
        public static void OrderByLink(List<AdapterInfo> rows)
        {
            rows.Sort(delegate (AdapterInfo x, AdapterInfo y)
            {
                int l = y.LinkUp.CompareTo(x.LinkUp);
                if (l != 0) return l;
                int i = (y.Ip.Length > 0).CompareTo(x.Ip.Length > 0);
                if (i != 0) return i;
                return x.Index.CompareTo(y.Index);
            });
        }

        /// 默认选中：物理链路已连接 → 有 IP → WiFi 网卡 → 第一块
        public static AdapterInfo DefaultPick(List<AdapterInfo> rows)
        {
            foreach (AdapterInfo a in rows) if (a.LinkUp) return a;
            foreach (AdapterInfo a in rows) if (a.Ip.Length > 0) return a;
            foreach (AdapterInfo a in rows) if (IsWifi(a)) return a;
            return rows.Count > 0 ? rows[0] : null;
        }
    }

    public static class Wmi
    {
        public static List<Dictionary<string, object>> Query(string wql)
        {
            List<Dictionary<string, object>> rows = new List<Dictionary<string, object>>();
            try
            {
                using (ManagementObjectSearcher s = new ManagementObjectSearcher("root\\CIMV2", wql))
                using (ManagementObjectCollection col = s.Get())
                {
                    foreach (ManagementObject mo in col)
                    {
                        Dictionary<string, object> d = new Dictionary<string, object>();
                        foreach (PropertyData pd in mo.Properties)
                        {
                            try { d[pd.Name] = pd.Value; } catch { }
                        }
                        rows.Add(d);
                        mo.Dispose();
                    }
                }
            }
            catch { }
            return rows;
        }

        public static string Str(Dictionary<string, object> d, string key)
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return "";
            return d[key].ToString();
        }

        public static int Int(Dictionary<string, object> d, string key)
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return 0;
            try { return Convert.ToInt32(d[key], CultureInfo.InvariantCulture); } catch { return 0; }
        }

        public static bool Bool(Dictionary<string, object> d, string key)
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return false;
            object o = d[key];
            if (o is bool) return (bool)o;
            try { return Convert.ToInt32(o, CultureInfo.InvariantCulture) != 0; } catch { return false; }
        }

        public static string[] Strs(Dictionary<string, object> d, string key)
        {
            if (d == null || !d.ContainsKey(key) || d[key] == null) return new string[0];
            object o = d[key];
            if (o is string[]) return (string[])o;
            if (o is object[])
            {
                object[] arr = (object[])o;
                string[] r = new string[arr.Length];
                for (int i = 0; i < arr.Length; i++) r[i] = arr[i] == null ? "" : arr[i].ToString();
                return r;
            }
            string s = o.ToString();
            return s.Length == 0 ? new string[0] : new string[] { s };
        }
    }

    public static class Sys
    {
        [DllImport("user32.dll")]
        static extern bool SetCursorPos(int x, int y);

        [DllImport("kernel32.dll")]
        static extern uint SetThreadExecutionState(uint flags);

        [DllImport("wininet.dll", SetLastError = true)]
        static extern bool InternetSetOption(IntPtr h, int opt, IntPtr buf, int len);

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        static extern int ShellExecuteEx(ref SHELLEXECUTEINFO info);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct SHELLEXECUTEINFO
        {
            public int cbSize;
            public uint fMask;
            public IntPtr hwnd;
            public string lpVerb;
            public string lpFile;
            public string lpParameters;
            public string lpDirectory;
            public int nShow;
            public IntPtr hInstApp;
            public IntPtr lpIDList;
            public string lpClass;
            public IntPtr hkeyClass;
            public uint dwHotKey;
            public IntPtr hIcon;
            public IntPtr hProcess;
        }

        public static bool AwakeSupported = true;
        public static bool KeepAwake(bool on)
        {
            try
            {
                uint f = 0x80000000; // ES_CONTINUOUS
                if (on) f |= 0x00000001 | 0x00000002; // SYSTEM_REQUIRED | DISPLAY_REQUIRED
                uint r = SetThreadExecutionState(f);
                return r != 0;
            }
            catch { return false; }
        }

        public static void NotifyProxyChanged()
        {
            try
            {
                InternetSetOption(IntPtr.Zero, 39, IntPtr.Zero, 0);
                InternetSetOption(IntPtr.Zero, 37, IntPtr.Zero, 0);
            }
            catch { }
        }

        public static string SystemPacUrl()
        {
            try
            {
                using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Internet Settings"))
                {
                    if (k == null) return "";
                    object v = k.GetValue("AutoConfigURL");
                    return v == null ? "" : v.ToString();
                }
            }
            catch { return ""; }
        }

        public static void SetPac(string url)
        {
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Internet Settings", true))
            {
                if (k == null) throw new Exception("无法打开注册表 Internet Settings");
                if (url != null && url.Trim().Length > 0)
                {
                    k.SetValue("AutoConfigURL", url.Trim(), RegistryValueKind.String);
                    k.SetValue("ProxyEnable", 0, RegistryValueKind.DWord);
                }
                else
                {
                    try { k.DeleteValue("AutoConfigURL", false); } catch { }
                }
            }
            NotifyProxyChanged();
        }

        public static int RunElevated(string exe, string args, out string err)
        {
            err = "";
            try
            {
                SHELLEXECUTEINFO sei = new SHELLEXECUTEINFO();
                sei.cbSize = Marshal.SizeOf(typeof(SHELLEXECUTEINFO));
                sei.fMask = 0x00000040; // SEE_MASK_NOCLOSEPROCESS
                sei.lpVerb = "runas";
                sei.lpFile = exe;
                sei.lpParameters = args;
                sei.lpDirectory = Path.GetDirectoryName(exe);
                sei.nShow = 0; // SW_HIDE
                int r = ShellExecuteEx(ref sei);
                if (r == 0)
                {
                    err = "已取消授权或提权失败";
                    return -1;
                }
                if (sei.hProcess != IntPtr.Zero)
                {
                    uint wait = WaitForSingleObject(sei.hProcess, 120000);
                    if (wait != 0)
                    {
                        err = "提权进程超时未结束";
                        CloseHandle(sei.hProcess);
                        return -1;
                    }
                    uint code = 0;
                    GetExitCodeProcess(sei.hProcess, out code);
                    CloseHandle(sei.hProcess);
                    return (int)code;
                }
                return 0;
            }
            catch (Exception ex)
            {
                err = ex.Message;
                return -1;
            }
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern uint WaitForSingleObject(IntPtr h, uint ms);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetExitCodeProcess(IntPtr h, out uint code);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr h);
    }
}
