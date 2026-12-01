using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace IpSwitcher
{
    public static class Socks
    {
        [DllImport("iphlpapi.dll", SetLastError = true)]
        static extern int GetExtendedTcpTable(IntPtr pTable, ref int size, bool sort, int af, int tableClass, int reserved);

        [DllImport("iphlpapi.dll", SetLastError = true)]
        static extern int GetExtendedUdpTable(IntPtr pTable, ref int size, bool sort, int af, int tableClass, int reserved);

        const int AF_INET = 2;
        const int AF_INET6 = 23;
        const int TCP_TABLE_OWNER_PID_ALL = 5;
        const int UDP_TABLE_OWNER_PID = 1;

        // IPv4 地址在表结构里按内存顺序就是那 4 个字节，必须逐字节读；
        // 当成 int32 读再移位会得到字节倒序的地址（192.168.168.151 会变成 151.168.168.192）。
        static string Ip4(IntPtr at, int off)
        {
            byte a = (byte)Marshal.ReadByte(at, off);
            byte b = (byte)Marshal.ReadByte(at, off + 1);
            byte c = (byte)Marshal.ReadByte(at, off + 2);
            byte d = (byte)Marshal.ReadByte(at, off + 3);
            return a + "." + b + "." + c + "." + d;
        }

        static string FormatV6(byte[] b)
        {
            int[] g = new int[8];
            for (int i = 0; i < 8; i++) g[i] = (b[i * 2] << 8) | b[i * 2 + 1];
            int bestStart = -1, bestLen = 0;
            for (int i = 0; i < 8; i++)
            {
                if (g[i] != 0) continue;
                int j = i;
                while (j < 8 && g[j] == 0) j++;
                int len = j - i;
                if (len > bestLen) { bestLen = len; bestStart = i; }
                i = j;
            }
            if (bestLen < 2) { bestStart = -1; bestLen = 0; }
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 8; i++)
            {
                if (i == bestStart)
                {
                    if (sb.Length == 0) sb.Append("::");
                    else
                    {
                        if (sb[sb.Length - 1] != ':') sb.Append(':');
                        sb.Append(':');
                    }
                    i += bestLen - 1;
                    continue;
                }
                if (sb.Length > 0 && sb[sb.Length - 1] != ':') sb.Append(':');
                sb.Append(g[i].ToString("x"));
            }
            return sb.ToString();
        }

        static string Ip6(IntPtr at, int off, uint scope)
        {
            byte[] b = new byte[16];
            for (int i = 0; i < 16; i++) b[i] = (byte)Marshal.ReadByte(at, off + i);
            string s = FormatV6(b);
            if (scope > 0 && scope < 0xFFFFFFFF) s += "%" + scope;
            return s;
        }

        static int Port(uint rawLE)
        {
            // 端口字段是网络序：低 16 位高低字节互换
            return (int)(((rawLE & 0xFF) << 8) | ((rawLE >> 8) & 0xFF));
        }

        static string StateName(int s)
        {
            switch (s)
            {
                case 1: return "CLOSED";
                case 2: return "LISTEN";
                case 3: return "SYN_SENT";
                case 4: return "SYN_RCVD";
                case 5: return "ESTABLISHED";
                case 6: return "FIN_WAIT1";
                case 7: return "FIN_WAIT2";
                case 8: return "CLOSE_WAIT";
                case 9: return "CLOSING";
                case 10: return "LAST_ACK";
                case 11: return "TIME_WAIT";
                case 12: return "DELETE_TCB";
                default: return "?";
            }
        }

        static IntPtr QueryTable(bool tcp, int af, out int count)
        {
            count = 0;
            int size = 8192;
            int tableClass = tcp ? TCP_TABLE_OWNER_PID_ALL : UDP_TABLE_OWNER_PID;
            while (true)
            {
                IntPtr buf = Marshal.AllocHGlobal(size);
                int rc = tcp
                    ? GetExtendedTcpTable(buf, ref size, true, af, tableClass, 0)
                    : GetExtendedUdpTable(buf, ref size, true, af, tableClass, 0);
                if (rc == 0)
                {
                    count = Marshal.ReadInt32(buf);
                    return buf;
                }
                Marshal.FreeHGlobal(buf);
                if (rc == 122)
                {
                    size += 8192;
                    if (size > 64 * 1024 * 1024) return IntPtr.Zero;
                    continue;
                }
                return IntPtr.Zero;
            }
        }

        // 返回 { proto, "", pid, local, remote, state }
        public static List<string[]> List(bool tcp)
        {
            List<string[]> rows = new List<string[]>();
            rows.AddRange(ListV4(tcp));
            rows.AddRange(ListV6(tcp));
            return rows;
        }

        static List<string[]> ListV4(bool tcp)
        {
            List<string[]> rows = new List<string[]>();
            int count = 0;
            IntPtr buf = QueryTable(tcp, AF_INET, out count);
            if (buf == IntPtr.Zero) return rows;
            try
            {
                int rowSize = tcp ? 24 : 12;
                for (int i = 0; i < count; i++)
                {
                    IntPtr at = buf + 4 + i * rowSize;
                    string[] r = new string[6];
                    r[1] = "";
                    if (tcp)
                    {
                        int state = Marshal.ReadInt32(at, 0);
                        string la = Ip4(at, 4);
                        int lp = Port((uint)Marshal.ReadInt32(at, 8));
                        string ra = Ip4(at, 12);
                        int rp = Port((uint)Marshal.ReadInt32(at, 16));
                        r[0] = "6";
                        r[2] = Marshal.ReadInt32(at, 20).ToString();
                        r[3] = la + ":" + lp;
                        r[4] = ra + ":" + rp;
                        r[5] = StateName(state);
                    }
                    else
                    {
                        string la = Ip4(at, 0);
                        int lp = Port((uint)Marshal.ReadInt32(at, 4));
                        r[0] = "17";
                        r[2] = Marshal.ReadInt32(at, 8).ToString();
                        r[3] = la + ":" + lp;
                        r[4] = "*:*";
                        r[5] = "—";
                    }
                    rows.Add(r);
                }
            }
            catch { }
            finally { Marshal.FreeHGlobal(buf); }
            return rows;
        }

        static List<string[]> ListV6(bool tcp)
        {
            List<string[]> rows = new List<string[]>();
            int count = 0;
            IntPtr buf = QueryTable(tcp, AF_INET6, out count);
            if (buf == IntPtr.Zero) return rows;
            try
            {
                int rowSize = tcp ? 56 : 28;
                for (int i = 0; i < count; i++)
                {
                    IntPtr at = buf + 4 + i * rowSize;
                    string[] r = new string[6];
                    r[1] = "";
                    if (tcp)
                    {
                        uint lscope = (uint)Marshal.ReadInt32(at, 16);
                        int lp = Port((uint)Marshal.ReadInt32(at, 20));
                        uint rscope = (uint)Marshal.ReadInt32(at, 40);
                        int rp = Port((uint)Marshal.ReadInt32(at, 44));
                        int state = Marshal.ReadInt32(at, 48);
                        r[0] = "6";
                        r[2] = Marshal.ReadInt32(at, 52).ToString();
                        r[3] = "[" + Ip6(at, 0, lscope) + "]:" + lp;
                        r[4] = "[" + Ip6(at, 24, rscope) + "]:" + rp;
                        r[5] = StateName(state);
                    }
                    else
                    {
                        uint lscope = (uint)Marshal.ReadInt32(at, 16);
                        int lp = Port((uint)Marshal.ReadInt32(at, 20));
                        r[0] = "17";
                        r[2] = Marshal.ReadInt32(at, 24).ToString();
                        r[3] = "[" + Ip6(at, 0, lscope) + "]:" + lp;
                        r[4] = "*:*";
                        r[5] = "—";
                    }
                    rows.Add(r);
                }
            }
            catch { }
            finally { Marshal.FreeHGlobal(buf); }
            return rows;
        }

        public static string ProtoName(string code)
        {
            return code == "6" ? "TCP" : (code == "17" ? "UDP" : code);
        }

        // 从 "1.2.3.4:80" 或 "[fe80::1%2]:80" 取出纯地址
        public static string Address(string endpoint)
        {
            if (endpoint == null) return "";
            string e = endpoint.Trim();
            if (e.StartsWith("["))
            {
                int close = e.IndexOf(']');
                if (close > 0) return e.Substring(1, close - 1);
                return "";
            }
            int colon = e.LastIndexOf(':');
            return colon > 0 ? e.Substring(0, colon) : e;
        }

        // ===== 与系统 netstat 全量对账 =====
        public static string CompareWithNetstat()
        {
            Dictionary<string, int> ours = new Dictionary<string, int>();
            List<string[]> tcpRows = List(true);
            List<string[]> udpRows = List(false);
            foreach (string[] r in tcpRows) AddKey(ours, r);
            foreach (string[] r in udpRows) AddKey(ours, r);

            Dictionary<string, int> sys = new Dictionary<string, int>();
            int sysTcp = 0, sysUdp = 0;
            string text = Netsh.RunExternal(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "netstat.exe"), "-ano");
            foreach (string raw in text.Replace("\r", "").Split('\n'))
            {
                string line = raw.Trim();
                if (line.Length == 0) continue;
                string[] parts = line.Split(new char[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 4) continue;
                string proto = parts[0].ToUpperInvariant();
                if (proto != "TCP" && proto != "UDP") continue;
                string local = parts[1];
                string remote = parts[2];
                string state = "";
                string pid = "";
                if (proto == "TCP")
                {
                    if (parts.Length < 5) continue;
                    state = parts[3].ToUpperInvariant();
                    if (state == "LISTENING") state = "LISTEN";
                    pid = parts[4];
                    sysTcp++;
                }
                else
                {
                    pid = parts[3];
                    sysUdp++;
                }
                string key;
                if (proto == "TCP") key = proto + "|" + local + "|" + remote + "|" + state + "|" + pid;
                else key = proto + "|" + local + "|" + pid;
                Inc(sys, key);
            }

            StringBuilder sb = new StringBuilder();
            sb.AppendLine("TCP：我方 " + tcpRows.Count + " 条 / netstat " + sysTcp + " 条");
            sb.AppendLine("UDP：我方 " + udpRows.Count + " 条 / netstat " + sysUdp + " 条");
            sb.AppendLine();
            int onlyOurs = 0, onlySys = 0;
            List<string> detail = new List<string>();
            foreach (string k in ours.Keys)
            {
                int c = sys.ContainsKey(k) ? sys[k] : 0;
                if (ours[k] > c)
                {
                    onlyOurs += ours[k] - c;
                    if (detail.Count < 15) detail.Add("仅我方: " + k);
                }
            }
            foreach (string k in sys.Keys)
            {
                int c = ours.ContainsKey(k) ? ours[k] : 0;
                if (sys[k] > c)
                {
                    onlySys += sys[k] - c;
                    if (detail.Count < 30) detail.Add("仅系统: " + k);
                }
            }
            sb.AppendLine("我方多出 " + onlyOurs + " 条，系统多出 " + onlySys + " 条");
            foreach (string d in detail) sb.AppendLine("  " + d);
            if (onlyOurs == 0 && onlySys == 0) sb.AppendLine("结论：与 netstat 逐条一致。");
            else sb.AppendLine("结论：有差异（会话是实时变化的，少量抖动正常；逐条见上可判断是否为地址取错）。");
            return sb.ToString();
        }

        static void AddKey(Dictionary<string, int> map, string[] r)
        {
            string key;
            // UDP 表 API 只给本地端点，没对端（netstat 的 UDP 对端来自另一套数据），对账时只比本地与进程
            if (r[0] == "17") key = "UDP|" + r[3] + "|" + r[2];
            else key = "TCP|" + r[3] + "|" + r[4] + "|" + r[5] + "|" + r[2];
            Inc(map, key);
        }

        static void Inc(Dictionary<string, int> map, string k)
        {
            if (map.ContainsKey(k)) map[k]++;
            else map[k] = 1;
        }
    }
}
