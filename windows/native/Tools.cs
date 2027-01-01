using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using System.Web.Script.Serialization;

namespace IpSwitcher
{
    public class GeoInfo
    {
        public string Country = "";
        public string Region = "";
        public string City = "";
        public string District = "";
        public double Lat = 0;
        public double Lon = 0;
        public string Isp = "";
        public string Asn = "";
        public bool Ok = false;
    }

    public static class Geo
    {
        static Dictionary<string, GeoInfo> cache = new Dictionary<string, GeoInfo>();
        static object locker = new object();

        public static bool IsPrivate(string ip)
        {
            if (ip == null) return true;
            string t = ip.Trim();
            if (t.Length == 0) return true;
            if (t.Contains(":"))
            {
                string low = t.ToLowerInvariant();
                if (low == "::1" || low == "::") return true;
                if (low.StartsWith("fe8") || low.StartsWith("fe9") || low.StartsWith("fea") || low.StartsWith("feb")) return true;
                if (low.StartsWith("fc") || low.StartsWith("fd")) return true;
                return false;
            }
            uint? v = IpUtil.Parse(t);
            if (v == null) return false;
            uint x = v.Value;
            if ((x & 0xFF000000) == 0x0A000000) return true;
            if ((x & 0xFFF00000) == 0xAC100000) return true;
            if ((x & 0xFFFF0000) == 0xC0A80000) return true;
            if ((x & 0xFF000000) == 0x7F000000) return true;
            if ((x & 0xFFFF0000) == 0xA9FE0000) return true;
            if ((x & 0xFF000000) == 0x00000000) return true;
            return false;
        }

        public static void Fill(List<string> ips)
        {
            List<string> need = new List<string>();
            lock (locker)
            {
                foreach (string ip in ips)
                {
                    if (ip == null || ip.Trim().Length == 0) continue;
                    string t = ip.Trim();
                    if (cache.ContainsKey(t)) continue;
                    if (IsPrivate(t)) { cache[t] = new GeoInfo(); cache[t].Ok = false; continue; }
                    need.Add(t);
                }
            }
            for (int i = 0; i < need.Count; i += 100)
            {
                List<string> chunk = need.GetRange(i, Math.Min(100, need.Count - i));
                List<Dictionary<string, object>> rows = Query(chunk);
                lock (locker)
                {
                    foreach (Dictionary<string, object> d in rows)
                    {
                        GeoInfo g = new GeoInfo();
                        string q = S(d, "query");
                        g.Ok = S(d, "status") == "success";
                        g.Country = S(d, "country");
                        g.Region = S(d, "regionName");
                        g.City = S(d, "city");
                        g.District = S(d, "district");
                        object lat = d.ContainsKey("lat") ? d["lat"] : null;
                        object lon = d.ContainsKey("lon") ? d["lon"] : null;
                        if (lat != null) g.Lat = Convert.ToDouble(lat, System.Globalization.CultureInfo.InvariantCulture);
                        if (lon != null) g.Lon = Convert.ToDouble(lon, System.Globalization.CultureInfo.InvariantCulture);
                        g.Isp = S(d, "isp");
                        g.Asn = S(d, "as");
                        if (q.Length > 0) cache[q] = g;
                    }
                }
            }
        }

        static string S(Dictionary<string, object> d, string k)
        {
            if (d == null || !d.ContainsKey(k) || d[k] == null) return "";
            return d[k].ToString();
        }

        static List<Dictionary<string, object>> Query(List<string> ips)
        {
            List<Dictionary<string, object>> result = new List<Dictionary<string, object>>();
            try
            {
                string body = "[" + string.Join(",", Quote(ips).ToArray()) + "]";
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://ip-api.com/batch?lang=zh-CN&fields=query,status,country,regionName,city,district,lat,lon,isp,as");
                req.Method = "POST";
                req.ContentType = "application/json";
                req.Timeout = 8000;
                req.ReadWriteTimeout = 8000;
                byte[] data = Encoding.UTF8.GetBytes(body);
                req.ContentLength = data.Length;
                using (Stream s = req.GetRequestStream()) s.Write(data, 0, data.Length);
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                {
                    string text = sr.ReadToEnd();
                    JavaScriptSerializer js = new JavaScriptSerializer();
                    js.MaxJsonLength = 8 * 1024 * 1024;
                    object o = js.DeserializeObject(text);
                    if (o is object[])
                    {
                        foreach (object x in (object[])o)
                            if (x is Dictionary<string, object>) result.Add((Dictionary<string, object>)x);
                    }
                }
            }
            catch { }
            return result;
        }

        static List<string> Quote(List<string> ips)
        {
            List<string> r = new List<string>();
            foreach (string ip in ips) r.Add("\"" + ip + "\"");
            return r;
        }

        public static string Text(string ip)
        {
            GeoInfo g = Get(ip);
            if (IsPrivate(ip)) return "内网 / 本机";
            if (g == null || !g.Ok) return "";
            StringBuilder sb = new StringBuilder();
            List<string> parts = new List<string>();
            if (g.Country.Length > 0) parts.Add(g.Country);
            if (g.Region.Length > 0) parts.Add(g.Region);
            if (g.City.Length > 0) parts.Add(g.City);
            if (g.District.Length > 0) parts.Add(g.District);
            sb.Append(string.Join(" ", parts.ToArray()));
            if (g.Lat != 0 || g.Lon != 0) sb.Append("  (").Append(g.Lat.ToString("0.####", System.Globalization.CultureInfo.InvariantCulture)).Append(", ").Append(g.Lon.ToString("0.####", System.Globalization.CultureInfo.InvariantCulture)).Append(")");
            return sb.ToString();
        }

        // 列表里只显示地名，不带经纬度，避免列被截断
        public static string Short(string ip)
        {
            GeoInfo g = Get(ip);
            if (IsPrivate(ip)) return "内网 / 本机";
            if (g == null || !g.Ok) return "";
            List<string> parts = new List<string>();
            if (g.Country.Length > 0) parts.Add(g.Country);
            if (g.Region.Length > 0) parts.Add(g.Region);
            if (g.City.Length > 0) parts.Add(g.City);
            if (g.District.Length > 0) parts.Add(g.District);
            return string.Join(" ", parts.ToArray());
        }

        // 缩写归属地：去「中国」前缀、省市连写，例如「广东深圳」
        public static string Loc(string ip)
        {
            GeoInfo g = Get(ip);
            if (IsPrivate(ip)) return "内网 / 本机";
            if (g == null || !g.Ok) return "";
            string country = g.Country.Trim();
            bool cn = country.Length == 0 || country.Contains("中国");
            string region = TrimArea(g.Region);
            string city = TrimArea(g.City);
            List<string> parts = new List<string>();
            if (!cn) parts.Add(country);
            if (region.Length > 0) parts.Add(region);
            if (city.Length > 0 && city != region) parts.Add(city);
            return string.Join(cn ? "" : " ", parts.ToArray());
        }

        static string TrimArea(string s)
        {
            string t = (s == null ? "" : s.Trim());
            while (t.Length > 1 && (t.EndsWith("省") || t.EndsWith("市"))) t = t.Substring(0, t.Length - 1);
            return t;
        }

        // 运营商简称：联通 / 电信 / 移动 / 教育网 / 云厂商
        public static string Carrier(string ip)
        {
            GeoInfo g = Get(ip);
            if (g == null || !g.Ok) return "";
            string u = g.Isp.ToUpperInvariant();
            if (u.Contains("UNICOM")) return "联通";
            if (u.Contains("CHINANET") || u.Contains("CHINA169") || u.Contains("CNC") || u.Contains("TELECOM")) return "电信";
            if (u.Contains("CMCC") || u.Contains("MOBILE")) return "移动";
            if (u.Contains("CERNET")) return "教育网";
            if (u.Contains("ALIBABA") || u.Contains("ALIYUN")) return "阿里云";
            if (u.Contains("TENCENT")) return "腾讯云";
            if (u.Contains("HUAWEI")) return "华为云";
            if (u.Contains("AMAZON") || u.Contains("AWS")) return "AWS";
            if (u.Contains("GOOGLE")) return "谷歌";
            if (u.Contains("CLOUDFLARE")) return "Cloudflare";
            if (u.Contains("MICROSOFT")) return "微软";
            return "";
        }

        public static string AsnOf(string ip)
        {
            GeoInfo g = Get(ip);
            if (g == null || !g.Ok) return "";
            Match m = Regex.Match(g.Asn == null ? "" : g.Asn, @"AS\d{1,10}");
            return m.Success ? m.Value : "";
        }

        // 「广东深圳电信 AS17816」
        public static string Tag(string ip)
        {
            if (IsPrivate(ip)) return "内网 / 本机";
            string loc = Loc(ip);
            string car = Carrier(ip);
            string asn = AsnOf(ip);
            string s = loc;
            if (car.Length > 0) s += car;
            if (asn.Length > 0) s += (s.Length > 0 ? " " : "") + asn;
            return s;
        }

        public static string Full(string ip)
        {
            GeoInfo g = Get(ip);
            if (IsPrivate(ip)) return "内网 / 本机";
            if (g == null || !g.Ok) return "";
            StringBuilder sb = new StringBuilder(Text(ip));
            if (g.Isp.Length > 0) sb.Append("  ").Append(g.Isp);
            if (g.Asn.Length > 0) sb.Append(" ").Append(g.Asn);
            return sb.ToString();
        }

        public static string Isp(string ip)
        {
            GeoInfo g = Get(ip);
            if (g == null || !g.Ok) return "";
            if (g.Isp.Length == 0 && g.Asn.Length == 0) return "";
            return (g.Isp + " " + g.Asn).Trim();
        }

        static GeoInfo Get(string ip)
        {
            lock (locker)
            {
                if (cache.ContainsKey(ip)) return cache[ip];
            }
            return null;
        }
    }

    public static class DnsQuery
    {
        static ushort NextId()
        {
            return (ushort)(new Random().Next(1, 60000));
        }

        public static string Query(string name, string type, string server, int timeoutMs)
        {
            int qtype = 1;
            switch (type.ToUpperInvariant())
            {
                case "A": qtype = 1; break;
                case "AAAA": qtype = 28; break;
                case "CNAME": qtype = 5; break;
                case "MX": qtype = 15; break;
                case "NS": qtype = 2; break;
                case "TXT": qtype = 16; break;
                case "SOA": qtype = 6; break;
                case "SRV": qtype = 33; break;
                case "PTR": qtype = 12; break;
                default: qtype = 1; break;
            }
            byte[] packet = Build(name, qtype);
            if (server == null || server.Trim().Length == 0) server = "223.5.5.5";
            try
            {
                UdpClient c = new UdpClient();
                c.Client.ReceiveTimeout = timeoutMs;
                IPEndPoint ep = new IPEndPoint(IPAddress.Parse(server.Trim()), 53);
                c.Send(packet, packet.Length, ep);
                IPEndPoint from = new IPEndPoint(IPAddress.Any, 0);
                byte[] resp = c.Receive(ref from);
                c.Close();
                return Parse(resp, name, type);
            }
            catch (Exception ex)
            {
                return "查询失败：" + ex.Message;
            }
        }

        static void Be(BinaryWriter w, ushort v)
        {
            w.Write((byte)(v >> 8));
            w.Write((byte)(v & 0xFF));
        }

        static byte[] Build(string name, int qtype)
        {
            MemoryStream ms = new MemoryStream();
            BinaryWriter w = new BinaryWriter(ms);
            ushort id = NextId();
            Be(w, id);
            Be(w, 0x0100);
            Be(w, 1);
            Be(w, 0);
            Be(w, 0);
            Be(w, 0);
            foreach (string part in name.TrimEnd('.').Split('.'))
            {
                byte[] b = Encoding.ASCII.GetBytes(part);
                w.Write((byte)b.Length);
                w.Write(b);
            }
            w.Write((byte)0);
            Be(w, (ushort)qtype);
            Be(w, 1);
            w.Flush();
            return ms.ToArray();
        }

        static int U16(byte[] d, int o)
        {
            if (o + 1 >= d.Length) return 0;
            return ((d[o] & 0xFF) << 8) | (d[o + 1] & 0xFF);
        }

        static int U32(byte[] d, int o)
        {
            if (o + 3 >= d.Length) return 0;
            return ((d[o] & 0xFF) << 24) | ((d[o + 1] & 0xFF) << 16) | ((d[o + 2] & 0xFF) << 8) | (d[o + 3] & 0xFF);
        }

        static string Parse(byte[] data, string name, string type)
        {
            if (data.Length < 12) return "响应过短";
            int qd = U16(data, 4);
            int an = U16(data, 6);
            int offset = 12;
            for (int i = 0; i < qd; i++) offset = SkipName(data, offset) + 4;
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < an; i++)
            {
                offset = SkipName(data, offset);
                if (offset + 10 > data.Length) break;
                int rtype = U16(data, offset);
                int ttl = U32(data, offset + 4);
                int rdlen = U16(data, offset + 8);
                offset += 10;
                string value = "";
                if (rtype == 1 && rdlen == 4)
                {
                    value = data[offset] + "." + data[offset + 1] + "." + data[offset + 2] + "." + data[offset + 3];
                }
                else if (rtype == 28 && rdlen == 16)
                {
                    value = new IPAddress(Slice(data, offset, 16)).ToString();
                }
                else if (rtype == 5 || rtype == 2 || rtype == 12)
                {
                    value = ReadName(data, offset);
                }
                else if (rtype == 15 && rdlen >= 3)
                {
                    int pref = U16(data, offset);
                    value = pref + " " + ReadName(data, offset + 2);
                }
                else if (rtype == 16)
                {
                    StringBuilder t = new StringBuilder();
                    int p = offset;
                    int end = offset + rdlen;
                    while (p < end)
                    {
                        int len = data[p]; p++;
                        if (len == 0) break;
                        t.Append(Encoding.UTF8.GetString(Slice(data, p, Math.Min(len, end - p))));
                        p += len;
                    }
                    value = "\"" + t.ToString() + "\"";
                }
                else if (rtype == 6)
                {
                    int off2 = offset;
                    string m1 = ReadName(data, off2);
                    off2 = SkipName(data, off2);
                    string m2 = ReadName(data, off2);
                    value = m1 + " " + m2;
                }
                else if (rtype == 33 && rdlen >= 7)
                {
                    int prio = U16(data, offset);
                    int weight = U16(data, offset + 2);
                    int port = U16(data, offset + 4);
                    string target = ReadName(data, offset + 6);
                    value = prio + " " + weight + " " + port + " " + target;
                }
                else value = "（类型 " + rtype + "，长度 " + rdlen + "）";
                sb.AppendLine(Ui.PadRight(TypeName(rtype), 6) + "  TTL " + Ui.PadRight(ttl.ToString(), 6) + value);
                offset += rdlen;
            }
            if (sb.Length == 0)
            {
                int rcode = data.Length > 3 ? (data[3] & 0x0F) : -1;
                return "没有解析到任何记录（answers=" + an + ", rcode=" + rcode + ", 长度 " + data.Length + "）。";
            }
            return sb.ToString().TrimEnd();
        }

        static string TypeName(int t)
        {
            switch (t)
            {
                case 1: return "A";
                case 2: return "NS";
                case 5: return "CNAME";
                case 6: return "SOA";
                case 12: return "PTR";
                case 15: return "MX";
                case 16: return "TXT";
                case 28: return "AAAA";
                case 33: return "SRV";
                default: return "TYPE" + t;
            }
        }

        static byte[] Slice(byte[] d, int off, int len)
        {
            byte[] r = new byte[len];
            Array.Copy(d, off, r, 0, len);
            return r;
        }

        static int SkipName(byte[] d, int off)
        {
            while (off < d.Length)
            {
                int len = d[off];
                if (len == 0) return off + 1;
                if ((len & 0xC0) == 0xC0) return off + 2;
                off += len + 1;
            }
            return off;
        }

        static string ReadName(byte[] d, int off)
        {
            StringBuilder sb = new StringBuilder();
            int p = off;
            int guard = 0;
            while (p < d.Length && guard < 20)
            {
                guard++;
                int len = d[p];
                if (len == 0) break;
                if ((len & 0xC0) == 0xC0)
                {
                    int ptr = ((len & 0x3F) << 8) | d[p + 1];
                    string rest = ReadName(d, ptr);
                    if (rest.Length > 0) sb.Append(rest);
                    return sb.ToString();
                }
                sb.Append(Encoding.ASCII.GetString(d, p + 1, len)).Append('.');
                p += len + 1;
            }
            return sb.ToString().TrimEnd('.');
        }
    }

    public static class Probes
    {
        public static long TcpOnce(string host, int port, int timeoutMs)
        {
            Stopwatch sw = Stopwatch.StartNew();
            try
            {
                TcpClient c = new TcpClient();
                IAsyncResult ar = c.BeginConnect(host, port, null, null);
                bool ok = ar.AsyncWaitHandle.WaitOne(timeoutMs);
                if (!ok) { c.Close(); sw.Stop(); return -1; }
                c.EndConnect(ar);
                c.Close();
                sw.Stop();
                return sw.ElapsedMilliseconds;
            }
            catch { sw.Stop(); return -1; }
        }

        public static string UdpOnce(string host, int port, int timeoutMs)
        {
            try
            {
                IPHostEntry he = Dns.GetHostEntry(host);
                IPAddress addr = null;
                foreach (IPAddress a in he.AddressList) if (a.AddressFamily == AddressFamily.InterNetwork) { addr = a; break; }
                if (addr == null) return "解析失败：没有 IPv4 地址";
                UdpClient c = new UdpClient();
                c.Client.ReceiveTimeout = timeoutMs;
                byte[] q = DnsBuild("example.com");
                IPEndPoint ep = new IPEndPoint(addr, port);
                Stopwatch sw = Stopwatch.StartNew();
                c.Send(q, q.Length, ep);
                IPEndPoint from = new IPEndPoint(IPAddress.Any, 0);
                try
                {
                    c.Receive(ref from);
                    sw.Stop();
                    c.Close();
                    return "收到回包：" + from.Address + "  往返 " + sw.ElapsedMilliseconds + " ms";
                }
                catch (SocketException)
                {
                    sw.Stop();
                    c.Close();
                    return "超时无回包（" + timeoutMs + " ms）。UDP 无回包不等于端口关闭，可能被过滤。";
                }
            }
            catch (Exception ex) { return "失败：" + ex.Message; }
        }

        static byte[] DnsBuild(string name)
        {
            MemoryStream ms = new MemoryStream();
            BinaryWriter w = new BinaryWriter(ms);
            byte[] hdr = new byte[] { 0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 };
            w.Write(hdr);
            foreach (string part in name.Split('.'))
            {
                byte[] b = Encoding.ASCII.GetBytes(part);
                w.Write((byte)b.Length); w.Write(b);
            }
            w.Write((byte)0);
            w.Write(new byte[] { 0x00, 0x01, 0x00, 0x01 });
            w.Flush();
            return ms.ToArray();
        }

        public static string Whois(string query, int timeoutMs)
        {
            List<string> servers = new List<string>(new string[] { "whois.iana.org" });
            string result = "";
            for (int depth = 0; depth < 3; depth++)
            {
                string srv = servers[depth];
                string text = WhoisRaw(srv, query, timeoutMs);
                if (text.Trim().Length == 0)
                {
                    string fb = FallbackServer(query);
                    text = WhoisRaw(fb, query, timeoutMs);
                }
                result += "===== " + srv + " =====\r\n" + text + "\r\n";
                string refHost = Referral(text, depth == 0);
                if (refHost.Length == 0) break;
                servers.Add(refHost);
            }
            return result.TrimEnd();
        }

        static string FallbackServer(string q)
        {
            if (q.EndsWith(".cn") || q.Contains(".")) return "whois.apnic.net";
            return "whois.ripe.net";
        }

        static string Referral(string text, bool iana)
        {
            foreach (string raw in text.Replace("\r", "").Split('\n'))
            {
                string line = raw.Trim();
                string lower = line.ToLowerInvariant();
                if (iana && lower.StartsWith("refer:"))
                {
                    string v = line.Substring(line.IndexOf(':') + 1).Trim();
                    if (v.Length > 0) return v;
                }
                if (!iana && (lower.StartsWith("referralserver:") || lower.StartsWith("whois:")))
                {
                    string v = line.Substring(line.IndexOf(':') + 1).Trim();
                    v = v.Replace("rwhois://", "").Replace("whois://", "");
                    int slash = v.IndexOf('/');
                    if (slash > 0) v = v.Substring(0, slash);
                    if (v.Length > 0) return v;
                }
            }
            return "";
        }

        static string WhoisRaw(string server, string query, int timeoutMs)
        {
            try
            {
                TcpClient c = new TcpClient();
                IAsyncResult ar = c.BeginConnect(server, 43, null, null);
                if (!ar.AsyncWaitHandle.WaitOne(timeoutMs)) { c.Close(); return ""; }
                c.EndConnect(ar);
                NetworkStream ns = c.GetStream();
                ns.ReadTimeout = timeoutMs;
                byte[] q = Encoding.ASCII.GetBytes(query + "\r\n");
                ns.Write(q, 0, q.Length);
                MemoryStream ms = new MemoryStream();
                byte[] buf = new byte[4096];
                int n;
                try
                {
                    while ((n = ns.Read(buf, 0, buf.Length)) > 0) ms.Write(buf, 0, n);
                }
                catch { }
                c.Close();
                return Encoding.UTF8.GetString(ms.ToArray());
            }
            catch (Exception ex) { return "连接 " + server + " 失败：" + ex.Message; }
        }

        public static List<int> Ports(string spec)
        {
            List<int> r = new List<int>();
            if (spec == null) return r;
            foreach (string part in spec.Split(new char[] { ',', '，', ' ' }, StringSplitOptions.RemoveEmptyEntries))
            {
                string p = part.Trim();
                int dash = p.IndexOf('-');
                if (dash > 0)
                {
                    int a, b;
                    if (int.TryParse(p.Substring(0, dash), out a) && int.TryParse(p.Substring(dash + 1), out b))
                    {
                        if (a > b) { int t = a; a = b; b = t; }
                        for (int i = a; i <= b && i - a < 4096; i++)
                            if (i > 0 && i <= 65535 && !r.Contains(i)) r.Add(i);
                    }
                    continue;
                }
                int one;
                if (int.TryParse(p, out one) && one > 0 && one <= 65535 && !r.Contains(one)) r.Add(one);
            }
            return r;
        }
    }

    // ===== 主机存活扫描 =====
    public class HostHit
    {
        public string Ip = "";
        public long Ms = 0;
    }

    public static class HostScan
    {
        public const int MaxAddresses = 4096;

        public static int MaskBits(uint m)
        {
            int b = 0;
            for (int i = 31; i >= 0; i--)
            {
                if ((m & (1u << i)) != 0) b++; else break;
            }
            return b;
        }

        // 当前网段：优先有 IPv4 网关的接口，其次第一个非 loopback / 169.254 的接口
        public static bool CurrentSubnet(out uint net, out int bits, out string dev)
        {
            net = 0; bits = 0; dev = "";
            try
            {
                bool hasGw = false, hasAny = false;
                uint gwNet = 0, anyNet = 0;
                int gwBits = 0, anyBits = 0;
                string gwDev = "", anyDev = "";
                foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (ni.OperationalStatus != OperationalStatus.Up) continue;
                    if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                    if (ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel) continue;
                    IPInterfaceProperties props = ni.GetIPProperties();
                    bool gw = false;
                    try
                    {
                        foreach (GatewayIPAddressInformation g in props.GatewayAddresses)
                        {
                            if (g.Address != null && g.Address.AddressFamily == AddressFamily.InterNetwork) { gw = true; break; }
                        }
                    }
                    catch { gw = false; }
                    foreach (UnicastIPAddressInformation ua in props.UnicastAddresses)
                    {
                        if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                        uint? v = IpUtil.Parse(ua.Address.ToString());
                        if (v == null) continue;
                        uint ip = v.Value;
                        if ((ip >> 24) == 127) continue;
                        if ((ip & 0xFFFF0000u) == 0xA9FE0000u) continue;
                        int b = 24;
                        try
                        {
                            if (ua.IPv4Mask != null)
                            {
                                uint? mv = IpUtil.Parse(ua.IPv4Mask.ToString());
                                if (mv != null) b = MaskBits(mv.Value);
                            }
                        }
                        catch { b = 24; }
                        uint n = ip & IpUtil.MaskFromBits(b);
                        if (!hasAny) { anyNet = n; anyBits = b; anyDev = ni.Name; hasAny = true; }
                        if (gw && !hasGw) { gwNet = n; gwBits = b; gwDev = ni.Name; hasGw = true; }
                    }
                }
                if (hasGw) { net = gwNet; bits = gwBits; dev = gwDev; return true; }
                if (hasAny) { net = anyNet; bits = anyBits; dev = anyDev; return true; }
            }
            catch { }
            return false;
        }

        static List<string> Range(long a, long b)
        {
            List<string> r = new List<string>();
            for (long v = a; v <= b; v++)
            {
                r.Add(IpUtil.ToText((uint)v));
                if (r.Count >= MaxAddresses) break;
            }
            return r;
        }

        // 解析目标：空=当前网段，a.b.c.d/n=网段，a-b=范围，逗号=多 IP，其余=单 IP
        public static bool TryExpand(string raw, out List<string> ips, out string note, out string err)
        {
            ips = new List<string>(); note = ""; err = "";
            string s = raw == null ? "" : raw.Trim();
            if (s.Length == 0)
            {
                uint net; int bits; string dev;
                if (!CurrentSubnet(out net, out bits, out dev))
                {
                    err = "没有找到可用的 IPv4 网卡，请直接输入网段或 IP";
                    return false;
                }
                uint mask = IpUtil.MaskFromBits(bits);
                uint bcast = net | ~mask;
                long start = (long)net + 1;
                long end = bcast > 0 ? (long)bcast - 1 : (long)bcast;
                long cnt = end - start + 1;
                if (cnt <= 0) { err = "当前网段过小（/" + bits + "），没有可扫描地址"; return false; }
                if (cnt > MaxAddresses) { err = "当前网段有 " + cnt + " 个地址，超过上限 " + MaxAddresses + "，请手动指定较小的范围"; return false; }
                ips = Range(start, end);
                note = "当前网段 " + IpUtil.ToText(net) + "/" + bits + "（" + dev + "）";
                return true;
            }
            if (s.Contains("/"))
            {
                string[] parts = s.Split('/');
                uint? v = IpUtil.Parse(parts[0]);
                int? b = IpUtil.MaskBits(parts.Length > 1 ? parts[1] : "");
                if (v == null || b == null) { err = "网段写法不正确，示例：192.168.1.0/24"; return false; }
                uint mask = IpUtil.MaskFromBits(b.Value);
                uint net = v.Value & mask;
                uint bcast = net | ~mask;
                long start = (long)net + 1;
                long end = bcast > 0 ? (long)bcast - 1 : (long)bcast;
                long cnt = end - start + 1;
                if (cnt <= 0) { err = "网段过小（/" + b.Value + "），没有可扫描地址"; return false; }
                if (cnt > MaxAddresses) { err = "网段过大（" + cnt + " 个地址，上限 " + MaxAddresses + "），请缩小范围"; return false; }
                ips = Range(start, end);
                note = "网段 " + IpUtil.ToText(net) + "/" + b.Value;
                return true;
            }
            if (s.Contains("-"))
            {
                string[] parts = s.Split('-');
                uint? a = parts.Length == 2 ? IpUtil.Parse(parts[0]) : null;
                uint? z = parts.Length == 2 ? IpUtil.Parse(parts[1]) : null;
                if (a == null || z == null) { err = "范围写法不正确，示例：192.168.1.1-192.168.1.254"; return false; }
                if (a.Value > z.Value) { err = "范围起始地址大于结束地址"; return false; }
                long cnt = (long)z.Value - (long)a.Value + 1;
                if (cnt > MaxAddresses) { err = "范围过大（" + cnt + " 个地址，上限 " + MaxAddresses + "），请缩小范围"; return false; }
                ips = Range(a.Value, z.Value);
                note = "范围 " + IpUtil.ToText(a.Value) + " - " + IpUtil.ToText(z.Value);
                return true;
            }
            if (s.Contains(","))
            {
                foreach (string p0 in s.Split(','))
                {
                    uint? v = IpUtil.Parse(p0);
                    if (v == null) continue;
                    ips.Add(IpUtil.ToText(v.Value));
                }
                if (ips.Count == 0) { err = "没有有效的 IP（示例：192.168.1.5,192.168.1.6）"; return false; }
                note = "指定 " + ips.Count + " 个 IP";
                return true;
            }
            uint? one = IpUtil.Parse(s);
            if (one == null) { err = "无法识别目标。支持：留空=当前网段；192.168.1.0/24；192.168.1.1-192.168.1.254；192.168.1.5,192.168.1.6；192.168.1.5"; return false; }
            ips.Add(IpUtil.ToText(one.Value));
            note = "指定 IP";
            return true;
        }

        // 并发 Ping；progress(done, total) 按进度回调（后台线程）；返回存活主机与平均时延
        public static List<HostHit> ScanAlive(List<string> ips, int timeoutMs, Action<int, int> progress)
        {
            List<HostHit> alive = new List<HostHit>();
            object lk = new object();
            int total = ips.Count;
            int next = 0;
            int done = 0;
            int step = Math.Max(1, total / 100);
            int threads = Math.Min(64, Math.Max(1, total));
            List<Thread> workers = new List<Thread>();
            for (int w = 0; w < threads; w++)
            {
                Thread th = new Thread(delegate()
                {
                    using (Ping p = new Ping())
                    {
                        while (true)
                        {
                            int i;
                            lock (lk) { if (next >= total) return; i = next; next++; }
                            HostHit hit = null;
                            try
                            {
                                PingReply r = p.Send(ips[i], timeoutMs);
                                if (r != null && r.Status == IPStatus.Success)
                                {
                                    hit = new HostHit();
                                    hit.Ip = ips[i];
                                    hit.Ms = r.RoundtripTime;
                                }
                            }
                            catch { hit = null; }
                            int d;
                            lock (lk)
                            {
                                if (hit != null) alive.Add(hit);
                                done++;
                                d = done;
                            }
                            if (progress != null && (d % step == 0 || d == total)) progress(d, total);
                        }
                    }
                });
                th.IsBackground = true;
                workers.Add(th);
                th.Start();
            }
            foreach (Thread th in workers) th.Join();
            return alive;
        }

        // 读 arp -a：IP → MAC
        public static Dictionary<string, string> ArpTable()
        {
            Dictionary<string, string> map = new Dictionary<string, string>();
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo("arp", "-a");
                psi.UseShellExecute = false;
                psi.RedirectStandardOutput = true;
                psi.CreateNoWindow = true;
                using (Process pr = Process.Start(psi))
                {
                    string outText = pr.StandardOutput.ReadToEnd();
                    pr.WaitForExit(3000);
                    foreach (string raw in outText.Split('\n'))
                    {
                        string line = raw.Trim();
                        if (line.Length == 0) continue;
                        string[] f = line.Split(new char[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
                        if (f.Length < 3) continue;
                        uint? v = IpUtil.Parse(f[0]);
                        if (v == null) continue;
                        string mac = f[1].ToLowerInvariant();
                        if (mac.IndexOf('-') < 0 && mac.IndexOf(':') < 0) continue;
                        if (mac.StartsWith("ff-") || mac.StartsWith("ff:") || mac.StartsWith("01-00-5e") || mac.StartsWith("01:00:5e")) continue;
                        string nm = NormalizeMac(mac);
                        map[IpUtil.ToText(v.Value)] = nm.Length > 0 ? nm : mac;
                    }
                }
            }
            catch { }
            return map;
        }
        // ===== MAC 厂商（OUI）判断 =====
        static Dictionary<string, string> ouiMap = null;
        static readonly object ouiLock = new object();

        // 读取 OUI 表（嵌入资源 oui.csv，每行：6 位十六进制前缀<TAB>厂商名；也支持 exe 同目录 oui.csv）
        static Dictionary<string, string> OuiTable()
        {
            lock (ouiLock)
            {
                if (ouiMap != null) return ouiMap;
                Dictionary<string, string> m = new Dictionary<string, string>();
                try
                {
                    Stream s = null;
                    try
                    {
                        System.Reflection.Assembly asm = System.Reflection.Assembly.GetExecutingAssembly();
                        s = asm.GetManifestResourceStream("oui.csv");
                    }
                    catch { }
                    if (s == null)
                    {
                        try
                        {
                            string dir = Path.GetDirectoryName(System.Reflection.Assembly.GetExecutingAssembly().Location);
                            string fp = Path.Combine(dir, "oui.csv");
                            if (File.Exists(fp)) s = File.OpenRead(fp);
                        }
                        catch { }
                    }
                    if (s != null)
                    {
                        using (s)
                        using (StreamReader rd = new StreamReader(s, Encoding.UTF8))
                        {
                            string line;
                            while ((line = rd.ReadLine()) != null)
                            {
                                int tab = line.IndexOf('\t');
                                if (tab <= 0) continue;
                                string k = line.Substring(0, tab).Trim().ToUpperInvariant();
                                string v = line.Substring(tab + 1).Trim();
                                if (k.Length == 6 && v.Length > 0) m[k] = v;
                            }
                        }
                    }
                }
                catch { }
                ouiMap = m;
                return m;
            }
        }

        // 补齐被缩写的 MAC（有的来源会省掉前导 0，如 4:a1:51:2c:e5:9c → 04:A1:51:2C:E5:9C），
        // 也兼容 001c.4212.3456 点分写法；统一输出 6 段大写冒号格式，无法识别返回空串
        public static string NormalizeMac(string mac)
        {
            if (string.IsNullOrEmpty(mac)) return "";
            string s = mac.Trim();
            string[] parts = s.Split(new char[] { ':', '-', '.' }, StringSplitOptions.RemoveEmptyEntries);
            List<string> octets = new List<string>();
            if (parts.Length == 3 && parts[0].Length == 4 && parts[1].Length == 4 && parts[2].Length == 4)
            {
                string h = (parts[0] + parts[1] + parts[2]).ToUpperInvariant();
                octets.Add(h.Substring(0, 2)); octets.Add(h.Substring(2, 2)); octets.Add(h.Substring(4, 2));
                octets.Add(h.Substring(6, 2)); octets.Add(h.Substring(8, 2)); octets.Add(h.Substring(10, 2));
            }
            else if (parts.Length == 6)
            {
                foreach (string p in parts)
                {
                    string t = p.Trim().ToUpperInvariant();
                    if (t.Length == 0 || t.Length > 2) return "";
                    octets.Add(t.Length == 1 ? "0" + t : t);
                }
            }
            else
            {
                string h = s.ToUpperInvariant();
                if (h.Length == 12)
                {
                    for (int i = 0; i < 12; i += 2) octets.Add(h.Substring(i, 2));
                }
            }
            if (octets.Count != 6) return "";
            foreach (string o in octets)
            {
                if (o.Length != 2 || !Uri.IsHexDigit(o[0]) || !Uri.IsHexDigit(o[1])) return "";
            }
            return string.Join(":", octets.ToArray());
        }

        // 由 MAC 判断厂商：组播 / 本地管理（随机）地址给出说明，其余查 OUI 表；查不到返回空串
        public static string OuiVendor(string mac)
        {
            string norm = NormalizeMac(mac);
            if (norm.Length != 17) return "";
            string hex = norm.Replace(":", "");
            byte firstByte;
            if (!byte.TryParse(hex.Substring(0, 2), System.Globalization.NumberStyles.HexNumber,
                                System.Globalization.CultureInfo.InvariantCulture, out firstByte)) return "";
            if ((firstByte & 0x01) != 0) return "组播地址";
            if ((firstByte & 0x02) != 0) return "本地随机 MAC";
            string v;
            return OuiTable().TryGetValue(hex.Substring(0, 6), out v) ? v : "";
        }
    }

    public class ToolsForm : Form
    {
        string traceHostInit = "";
        bool traceAutoRun = false;
        Button traceRunButton;

        public ToolsForm() : this(0, "", false) { }

        public ToolsForm(int startTab, string traceHost, bool autoRun)
        {
            traceHostInit = traceHost == null ? "" : traceHost;
            traceAutoRun = autoRun;
            Text = "网络工具箱";
            ClientSize = new Size(900, 640);
            StartPosition = FormStartPosition.CenterParent;
            FormBorderStyle = FormBorderStyle.Sizable;
            MinimizeBox = false;
            MaximizeBox = false;
            Font = Ui.F9();
            KeyPreview = true;
            KeyDown += delegate(object s, KeyEventArgs e) { if (e.KeyCode == Keys.Escape) Close(); };

            TabControl tabs = new TabControl();
            tabs.Location = new Point(10, 10);
            tabs.Size = new Size(876, 620);
            Controls.Add(tabs);

            tabs.TabPages.Add(BuildTcp());
            tabs.TabPages.Add(BuildUdp());
            tabs.TabPages.Add(BuildSubnet());
            tabs.TabPages.Add(BuildSummary());
            tabs.TabPages.Add(BuildSessions());
            tabs.TabPages.Add(BuildIcmp());
            tabs.TabPages.Add(BuildScan());
            tabs.TabPages.Add(BuildHostScan());
            tabs.TabPages.Add(BuildWhois());
            tabs.TabPages.Add(BuildDns());
            tabs.TabPages.Add(BuildTrace());
            if (startTab >= 0 && startTab < tabs.TabPages.Count) tabs.SelectedIndex = startTab;
            if (traceAutoRun) Shown += delegate { if (traceRunButton != null) traceRunButton.PerformClick(); };
        }

        static TabPage Page(string title)
        {
            TabPage p = new TabPage(title);
            p.Padding = new Padding(0);
            return p;
        }

        static TextBox Output(int x, int y, int w, int h)
        {
            TextBox t = new TextBox();
            t.Multiline = true;
            t.ReadOnly = true;
            t.ScrollBars = ScrollBars.Vertical;
            t.WordWrap = true;
            t.Font = Ui.Mono();
            t.Location = new Point(x, y);
            t.Size = new Size(w, h);
            return t;
        }

        TabPage BuildTcp()
        {
            TabPage p = Page("TCP 探测");
            p.Controls.Add(Ui.Lbl("主机", 12, 16, 40, 22));
            TextBox host = Ui.Txt("www.baidu.com", 52, 13, 200);
            p.Controls.Add(host);
            p.Controls.Add(Ui.Lbl("端口", 266, 16, 40, 22));
            TextBox port = Ui.Txt("443", 306, 13, 70);
            p.Controls.Add(port);
            p.Controls.Add(Ui.Lbl("次数", 390, 16, 40, 22));
            TextBox count = Ui.Txt("3", 430, 13, 50);
            p.Controls.Add(count);
            p.Controls.Add(Ui.Lbl("超时(ms)", 494, 16, 70, 22));
            TextBox tmo = Ui.Txt("2000", 566, 13, 60);
            p.Controls.Add(tmo);
            Button run = Ui.Btn("开始 TCP 探测", 640, 11, 120, 28);
            p.Controls.Add(run);
            EnterRun(host, run);
            EnterRun(port, run);
            EnterRun(count, run);
            EnterRun(tmo, run);
            TextBox outBox = Output(12, 50, 838, 500);
            p.Controls.Add(outBox);
            TextBox copy = Ui.Txt("", 12, 558, 760);
            copy.Visible = false;
            p.Controls.Add(copy);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            run.Click += delegate
            {
                string h = Clean(host.Text);
                int pt, cnum, t;
                if (!int.TryParse(Clean(port.Text), out pt)) { outBox.Text = "端口不正确"; return; }
                if (!int.TryParse(Clean(count.Text), out cnum)) cnum = 3;
                if (!int.TryParse(Clean(tmo.Text), out t)) t = 2000;
                if (cnum < 1) cnum = 1;
                if (cnum > 20) cnum = 20;
                outBox.Text = "正在探测 " + h + ":" + pt + " …";
                string hh = h; int pp = pt, cc = cnum, tt = t;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    StringBuilder sb = new StringBuilder();
                    List<long> okMs = new List<long>();
                    for (int i = 1; i <= cc; i++)
                    {
                        long ms = Probes.TcpOnce(hh, pp, tt);
                        if (ms >= 0) { sb.AppendLine("第 " + i + " 次：连接成功  " + ms + " ms"); okMs.Add(ms); }
                        else sb.AppendLine("第 " + i + " 次：失败 / 超时（" + tt + " ms）");
                    }
                    if (okMs.Count > 0)
                    {
                        long min = long.MaxValue, max = 0, sum = 0;
                        foreach (long v in okMs) { if (v < min) min = v; if (v > max) max = v; sum += v; }
                        sb.AppendLine();
                        sb.AppendLine("成功 " + okMs.Count + "/" + cc);
                        sb.AppendLine("最小 " + min + " ms   平均 " + (sum / okMs.Count) + " ms   最大 " + max + " ms");
                    }
                    else sb.AppendLine().Append("目标端口不可达或被过滤。");
                    SetText(outBox, sb.ToString());
                });
            };
            return p;
        }

        TabPage BuildUdp()
        {
            TabPage p = Page("UDP 探测");
            p.Controls.Add(Ui.Lbl("主机", 12, 16, 40, 22));
            TextBox host = Ui.Txt("223.5.5.5", 52, 13, 200);
            p.Controls.Add(host);
            p.Controls.Add(Ui.Lbl("端口", 266, 16, 40, 22));
            TextBox port = Ui.Txt("53", 306, 13, 70);
            p.Controls.Add(port);
            p.Controls.Add(Ui.Lbl("超时(ms)", 390, 16, 70, 22));
            TextBox tmo = Ui.Txt("3000", 462, 13, 60);
            p.Controls.Add(tmo);
            Button run = Ui.Btn("发送 UDP 探测", 540, 11, 130, 28);
            p.Controls.Add(run);
            EnterRun(host, run);
            EnterRun(port, run);
            EnterRun(tmo, run);
            Label hint = Ui.Lbl("发一个标准 DNS 查询包并等回包。UDP 无回包不代表端口关闭。", 12, 46, 700, 20);
            hint.ForeColor = Color.Gray;
            p.Controls.Add(hint);
            TextBox outBox = Output(12, 70, 838, 480);
            p.Controls.Add(outBox);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            run.Click += delegate
            {
                string h = Clean(host.Text);
                int pt, t;
                if (!int.TryParse(Clean(port.Text), out pt)) { outBox.Text = "端口不正确"; return; }
                if (!int.TryParse(Clean(tmo.Text), out t)) t = 3000;
                outBox.Text = "正在向 " + h + ":" + pt + " 发送 DNS 查询包 …";
                string hh = h; int pp = pt, tt = t;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    SetText(outBox, Probes.UdpOnce(hh, pp, tt));
                });
            };
            return p;
        }

        TabPage BuildSubnet()
        {
            TabPage p = Page("子网换算");
            p.Controls.Add(Ui.Lbl("网络地址块", 12, 16, 84, 22));
            TextBox ip = Ui.Txt("192.168.168.0/24", 100, 13, 200);
            p.Controls.Add(ip);
            p.Controls.Add(Ui.Lbl("子网掩码", 316, 16, 76, 22));
            TextBox mask = Ui.Txt("255.255.255.0", 396, 13, 130);
            p.Controls.Add(mask);
            p.Controls.Add(Ui.Lbl("子网数", 540, 16, 56, 22));
            TextBox subn = Ui.Txt("1", 600, 13, 60);
            p.Controls.Add(subn);
            Button run = Ui.Btn("换算", 676, 11, 90, 28);
            p.Controls.Add(run);
            EnterRun(ip, run);
            EnterRun(mask, run);
            EnterRun(subn, run);
            TextBox outBox = Output(12, 50, 838, 500);
            p.Controls.Add(outBox);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            run.Click += delegate
            {
                int n;
                if (!int.TryParse(Clean(subn.Text), out n)) n = 1;
                outBox.Text = Subnet.Report(Clean(ip.Text), Clean(mask.Text), n);
            };
            return p;
        }

        TabPage BuildSummary()
        {
            TabPage p = Page("路由汇总");
            Label l = Ui.Lbl("每行一个网段：10.0.0.0/24 或 10.0.0.0 255.255.255.0", 12, 14, 500, 20);
            l.ForeColor = Color.Gray;
            p.Controls.Add(l);
            TextBox input = new TextBox();
            input.Multiline = true;
            input.ScrollBars = ScrollBars.Vertical;
            input.Font = Ui.Mono();
            input.Location = new Point(12, 38);
            input.Size = new Size(838, 160);
            p.Controls.Add(input);
            Button run = Ui.Btn("计算汇总", 12, 206, 110, 30);
            p.Controls.Add(run);
            TextBox outBox = Output(12, 244, 838, 300);
            p.Controls.Add(outBox);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            run.Click += delegate { outBox.Text = Summary.Report(input.Text); };
            return p;
        }

        TabPage BuildSessions()
        {
            TabPage p = Page("TCP / UDP 会话");
            RadioButton rbTcp = new RadioButton();
            rbTcp.Text = "TCP";
            rbTcp.Checked = true;
            rbTcp.Location = new Point(12, 12);
            rbTcp.Size = new Size(60, 22);
            p.Controls.Add(rbTcp);

            RadioButton rbUdp = new RadioButton();
            rbUdp.Text = "UDP";
            rbUdp.Location = new Point(74, 12);
            rbUdp.Size = new Size(60, 22);
            p.Controls.Add(rbUdp);

            Button refresh = Ui.Btn("刷新", 140, 8, 80, 28);
            p.Controls.Add(refresh);

            CheckBox auto = new CheckBox();
            auto.Text = "5 秒自动刷新";
            auto.Location = new Point(232, 11);
            auto.Size = new Size(130, 22);
            p.Controls.Add(auto);

            Button copyBtn = Ui.Btn("复制", 760, 8, 90, 28);
            p.Controls.Add(copyBtn);

            ListView lv = new ListView();
            lv.View = View.Details;
            lv.FullRowSelect = true;
            lv.GridLines = true;
            lv.MultiSelect = false;
            lv.Location = new Point(12, 42);
            lv.Size = new Size(838, 500);
            lv.Columns.Add("协议", 48);
            lv.Columns.Add("进程", 128);
            lv.Columns.Add("PID", 52);
            lv.Columns.Add("本地地址", 170);
            lv.Columns.Add("对端地址", 170);
            lv.Columns.Add("状态", 92);
            lv.Columns.Add("归属地", 168);
            p.Controls.Add(lv);

            ToolTip tip = new ToolTip();
            lv.ShowItemToolTips = true;

            System.Windows.Forms.Timer autoTimer = new System.Windows.Forms.Timer();
            autoTimer.Interval = 5000;
            autoTimer.Tick += delegate { Fill(lv, rbTcp.Checked, tip); };
            auto.CheckedChanged += delegate
            {
                if (auto.Checked) autoTimer.Start(); else autoTimer.Stop();
            };
            refresh.Click += delegate { Fill(lv, rbTcp.Checked, tip); };
            copyBtn.Click += delegate
            {
                StringBuilder sb = new StringBuilder();
                foreach (ListViewItem it in lv.Items)
                {
                    List<string> parts = new List<string>();
                    foreach (ListViewItem.ListViewSubItem si in it.SubItems) parts.Add(si.Text);
                    sb.AppendLine(string.Join("\t", parts.ToArray()));
                }
                Clipboard.SetText(sb.ToString());
            };
            rbTcp.CheckedChanged += delegate { if (rbTcp.Checked) Fill(lv, true, tip); };
            rbUdp.CheckedChanged += delegate { if (rbUdp.Checked) Fill(lv, false, tip); };

            p.Enter += delegate { Fill(lv, rbTcp.Checked, tip); };
            return p;
        }

        static string ProtoName(int p) { return p == 6 ? "TCP" : (p == 17 ? "UDP" : p.ToString()); }

        static string ProcName(int pid)
        {
            try { return Process.GetProcessById(pid).ProcessName; }
            catch { return "—"; }
        }

        static void Fill(ListView lv, bool tcp, ToolTip tip)
        {
            lv.BeginUpdate();
            lv.Items.Clear();
            List<string[]> rows = Socks.List(tcp);
            List<string> ips = new List<string>();
            foreach (string[] r in rows)
            {
                string addr = Socks.Address(r[4]);
                if (addr.Length > 0 && !Geo.IsPrivate(addr)) ips.Add(addr);
            }
            Geo.Fill(ips);
            foreach (string[] r in rows)
            {
                string addr = Socks.Address(r[4]);
                ListViewItem it = new ListViewItem(Socks.ProtoName(r[0]));
                it.SubItems.Add(ProcName(int.Parse(r[2])));
                it.SubItems.Add(r[2]);
                it.SubItems.Add(r[3]);
                it.SubItems.Add(r[4]);
                it.SubItems.Add(r[5]);
                string gt = Geo.Short(addr);
                it.SubItems.Add(gt.Length > 0 ? gt : (Geo.IsPrivate(addr) ? "内网 / 本机" : ""));
                string full = Geo.Full(addr);
                if (full.Length > 0) it.ToolTipText = addr + "  " + full;
                else it.ToolTipText = addr;
                lv.Items.Add(it);
            }
            lv.EndUpdate();
        }

        TabPage BuildIcmp()
        {
            TabPage p = Page("ICMP");
            p.Controls.Add(Ui.Lbl("目标", 12, 16, 40, 22));
            TextBox host = Ui.Txt("223.5.5.5", 52, 13, 200);
            p.Controls.Add(host);
            p.Controls.Add(Ui.Lbl("次数", 266, 16, 40, 22));
            TextBox count = Ui.Txt("4", 306, 13, 50);
            p.Controls.Add(count);
            p.Controls.Add(Ui.Lbl("超时(ms)", 370, 16, 70, 22));
            TextBox tmo = Ui.Txt("2000", 442, 13, 60);
            p.Controls.Add(tmo);
            Button run = Ui.Btn("开始 Ping", 520, 11, 110, 28);
            p.Controls.Add(run);
            EnterRun(host, run);
            EnterRun(count, run);
            EnterRun(tmo, run);
            TextBox outBox = Output(12, 50, 838, 500);
            p.Controls.Add(outBox);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            run.Click += delegate
            {
                string h = Clean(host.Text);
                int cnum, t;
                if (!int.TryParse(Clean(count.Text), out cnum)) cnum = 4;
                if (!int.TryParse(Clean(tmo.Text), out t)) t = 2000;
                if (cnum < 1) cnum = 1;
                if (cnum > 30) cnum = 30;
                outBox.Text = "正在 Ping " + h + " …";
                string hh = h; int cc = cnum, tt = t;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    StringBuilder sb = new StringBuilder();
                    List<string> okIps = new List<string>();
                    int recv = 0;
                    long min = long.MaxValue, max = 0, sum = 0;
                    try
                    {
                        Ping ping = new Ping();
                        for (int i = 1; i <= cc; i++)
                        {
                            PingReply r = ping.Send(hh, tt, Encoding.ASCII.GetBytes("abcdefghijklmnopqrstuvwabcdefghi"));
                            if (r.Status == IPStatus.Success)
                            {
                                recv++;
                                long ms = r.RoundtripTime;
                                if (ms < min) min = ms;
                                if (ms > max) max = ms;
                                sum += ms;
                                string ip = r.Address.ToString();
                                okIps.Add(ip);
                                sb.AppendLine("来自 " + Ui.PadRight(ip, 17) + " 时间 " + Ui.PadRight(ms + " ms", 9) + " TTL " + r.Options.Ttl + "   " + Geo.Text(ip));
                            }
                            else
                            {
                                sb.AppendLine("第 " + i + " 次：" + r.Status.ToString());
                            }
                            Thread.Sleep(200);
                        }
                    }
                    catch (Exception ex) { sb.AppendLine("失败：" + ex.Message); }
                    Geo.Fill(okIps);
                    sb.AppendLine();
                    sb.AppendLine("统计：发送 " + cc + "，接收 " + recv + "，丢包 " + ((cc - recv) * 100 / cc) + "%");
                    if (recv > 0) sb.AppendLine("时延 最小 " + min + " ms  平均 " + (sum / recv) + " ms  最大 " + max + " ms");
                    SetText(outBox, sb.ToString());
                });
            };
            return p;
        }

        TabPage BuildScan()
        {
            TabPage p = Page("端口扫描");
            p.Controls.Add(Ui.Lbl("目标", 12, 16, 40, 22));
            TextBox host = Ui.Txt("127.0.0.1", 52, 13, 200);
            p.Controls.Add(host);
            p.Controls.Add(Ui.Lbl("端口", 266, 16, 40, 22));
            TextBox ports = Ui.Txt("22,80,443,3389,8080,1-1024", 306, 13, 300);
            p.Controls.Add(ports);
            p.Controls.Add(Ui.Lbl("超时(ms)", 620, 16, 70, 22));
            TextBox tmo = Ui.Txt("1500", 692, 13, 60);
            p.Controls.Add(tmo);
            Button run = Ui.Btn("开始扫描", 760, 11, 90, 28);
            p.Controls.Add(run);
            EnterRun(host, run);
            EnterRun(ports, run);
            EnterRun(tmo, run);
            TextBox outBox = Output(12, 50, 838, 500);
            p.Controls.Add(outBox);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            run.Click += delegate
            {
                string h = Clean(host.Text);
                List<int> ps = Probes.Ports(Clean(ports.Text));
                if (ps.Count == 0) { outBox.Text = "端口写法不正确，示例：22,80,443 或 1-1024"; return; }
                int t;
                if (!int.TryParse(Clean(tmo.Text), out t)) t = 1500;
                outBox.Text = "准备扫描 " + h + " 的 " + ps.Count + " 个端口 …";
                string hh = h; List<int> pp = ps; int tt = t;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    StringBuilder sb = new StringBuilder();
                    List<int> open = new List<int>();
                    int done = 0;
                    object lk = new object();
                    int threads = Math.Min(64, pp.Count);
                    int next = 0;
                    List<Thread> workers = new List<Thread>();
                    for (int w = 0; w < threads; w++)
                    {
                        Thread th = new Thread(delegate()
                        {
                            while (true)
                            {
                                int i;
                                lock (lk) { if (next >= pp.Count) return; i = next; next++; }
                                int port = pp[i];
                                long ms = Probes.TcpOnce(hh, port, tt);
                                lock (lk)
                                {
                                    if (ms >= 0) { open.Add(port); sb.AppendLine("open     " + Ui.PadRight(port.ToString(), 6) + ms + " ms"); }
                                    else sb.AppendLine("closed   " + port);
                                    done++;
                                    if (done % 20 == 0 || done == pp.Count) SetText(outBox, "正在扫描 " + done + "/" + pp.Count + " …");
                                }
                            }
                        });
                        th.IsBackground = true;
                        workers.Add(th);
                        th.Start();
                    }
                    foreach (Thread th in workers) th.Join();
                    open.Sort();
                    StringBuilder fin = new StringBuilder();
                    fin.AppendLine("扫描完成：" + hh + "  共 " + pp.Count + " 个端口，open " + open.Count + " 个");
                    if (open.Count > 0)
                    {
                        fin.Append("开放端口：");
                        for (int i = 0; i < open.Count; i++)
                        {
                            if (i > 0) fin.Append(", ");
                            fin.Append(open[i]);
                        }
                        fin.AppendLine();
                    }
                    fin.AppendLine();
                    fin.Append(sb.ToString());
                    SetText(outBox, fin.ToString());
                });
            };
            return p;
        }

        TabPage BuildHostScan()
        {
            TabPage p = Page("主机扫描");
            p.Controls.Add(Ui.Lbl("目标", 12, 16, 40, 22));
            TextBox target = Ui.Txt("", 52, 13, 520);
            p.Controls.Add(target);
            p.Controls.Add(Ui.Lbl("超时(ms)", 580, 16, 70, 22));
            TextBox tmo = Ui.Txt("800", 652, 13, 60);
            p.Controls.Add(tmo);
            Button run = Ui.Btn("开始扫描", 730, 11, 110, 28);
            p.Controls.Add(run);
            EnterRun(target, run);
            EnterRun(tmo, run);

            ProgressBar bar = new ProgressBar();
            bar.Location = new Point(12, 47);
            bar.Size = new Size(400, 18);
            bar.Minimum = 0;
            bar.Maximum = 100;
            bar.Value = 0;
            bar.Visible = false;
            p.Controls.Add(bar);
            Label status = Ui.Lbl("就绪", 424, 46, 420, 22);
            status.AutoEllipsis = true;
            p.Controls.Add(status);

            TextBox outBox = Output(12, 74, 838, 474);
            p.Controls.Add(outBox);
            outBox.Text = "主机存活扫描：并发 Ping 网段内地址，显示每台存活主机的时延、MAC 与厂商，可导出 CSV。\r\n\r\n" +
                          "目标写法（留空 = 扫描当前网段）：\r\n" +
                          "  192.168.1.0/24                      网段（CIDR）\r\n" +
                          "  192.168.1.1-192.168.1.254            地址范围\r\n" +
                          "  192.168.1.5,192.168.1.6              多个指定 IP\r\n" +
                          "  192.168.1.5                          单个 IP\r\n" +
                          "单次最多扫描 4096 个地址；云主机 / 防火墙常禁 Ping，属正常现象。";
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            List<HostHit> lastHits = new List<HostHit>();
            Dictionary<string, string> lastMacs = new Dictionary<string, string>();
            Button exp = Ui.Btn("导出 CSV", 672, 554, 86, 26);
            p.Controls.Add(exp);
            exp.Click += delegate
            {
                if (lastHits.Count == 0)
                {
                    status.Text = "还没有可导出的扫描结果";
                    return;
                }
                using (SaveFileDialog dlg = new SaveFileDialog())
                {
                    dlg.Title = "导出主机扫描结果";
                    dlg.Filter = "CSV 文件 (*.csv)|*.csv";
                    dlg.FileName = "主机扫描_" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".csv";
                    if (dlg.ShowDialog() != DialogResult.OK) return;
                    StringBuilder csv = new StringBuilder();
                    csv.AppendLine("IP,时延(ms),MAC,厂商,状态");
                    foreach (HostHit h in lastHits)
                    {
                        string mac = lastMacs.ContainsKey(h.Ip) ? lastMacs[h.Ip] : "";
                        string ven = mac.Length > 0 ? HostScan.OuiVendor(mac).Replace(",", " ") : "";
                        csv.AppendLine(h.Ip + "," + h.Ms + "," + mac + "," + ven + ",存活");
                    }
                    try
                    {
                        File.WriteAllText(dlg.FileName, csv.ToString(), new UTF8Encoding(true));
                        status.Text = "已导出：" + Path.GetFileName(dlg.FileName) + "（" + lastHits.Count + " 行）";
                    }
                    catch (Exception ex) { status.Text = "导出失败：" + ex.Message; }
                }
            };

            run.Click += delegate
            {
                List<string> ips; string note, err;
                if (!HostScan.TryExpand(Clean(target.Text), out ips, out note, out err))
                {
                    bar.Visible = false;
                    status.Text = err;
                    outBox.Text = err;
                    return;
                }
                int t;
                if (!int.TryParse(Clean(tmo.Text), out t)) t = 800;
                if (t < 200) t = 200;
                if (t > 10000) t = 10000;
                int total = ips.Count;
                DateTime started = DateTime.Now;
                lastHits = new List<HostHit>();
                lastMacs = new Dictionary<string, string>();
                run.Enabled = false;
                bar.Visible = true;
                bar.Minimum = 0;
                bar.Maximum = total;
                bar.Value = 0;
                status.Text = "扫描中 0 / " + total + "（0%）";
                outBox.Text = "扫描范围：" + note + "\r\n共 " + total + " 个地址，正在并发 Ping…";
                List<string> work = ips;
                int tt = t;
                string rangeNote = note;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    List<HostHit> alive = HostScan.ScanAlive(work, tt, delegate(int done, int tot)
                    {
                        int pct = tot > 0 ? (int)((long)done * 100 / tot) : 100;
                        string txt = "扫描中 " + done + " / " + tot + "（" + pct + "%）";
                        try
                        {
                            MethodInvoker apply = delegate
                            {
                                try
                                {
                                    if (done >= bar.Minimum && done <= bar.Maximum) bar.Value = done;
                                    status.Text = txt;
                                }
                                catch { }
                            };
                            if (bar.InvokeRequired) bar.BeginInvoke(apply); else apply();
                        }
                        catch { }
                    });
                    Dictionary<string, string> macs = HostScan.ArpTable();
                    alive.Sort(delegate(HostHit a, HostHit b2)
                    {
                        uint? ua = IpUtil.Parse(a.Ip);
                        uint? ub = IpUtil.Parse(b2.Ip);
                        return (ua ?? 0).CompareTo(ub ?? 0);
                    });
                    double sec = (DateTime.Now - started).TotalSeconds;
                    string secText = sec.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture);
                    StringBuilder sb = new StringBuilder();
                    sb.AppendLine("扫描范围：" + rangeNote);
                    sb.AppendLine("共 " + total + " 个地址，存活 " + alive.Count + " 台，用时 " + secText + "s");
                    sb.AppendLine();
                    if (alive.Count == 0)
                    {
                        sb.AppendLine("（未发现存活主机）");
                    }
                    else
                    {
                        sb.AppendLine("  IP 地址            时延       MAC 地址           厂商");
                        sb.AppendLine("  " + new string('─', 74));
                        foreach (HostHit h in alive)
                        {
                            string mac = macs.ContainsKey(h.Ip) ? macs[h.Ip] : "";
                            string ven = mac.Length > 0 ? HostScan.OuiVendor(mac) : "";
                            if (ven.Length == 0) ven = "—";
                            else if (ven.Length > 32) ven = ven.Substring(0, 31) + "…";
                            string ipCol = Ui.PadRight(h.Ip, 16);
                            string msCol = (h.Ms + " ms").PadLeft(8);
                            string macCol = Ui.PadRight(mac.Length > 0 ? mac : "—", 17);
                            sb.AppendLine("  ✅  " + ipCol + "  " + msCol + "   " + macCol + "  " + ven);
                        }
                    }
                    sb.AppendLine();
                    sb.AppendLine("—— 扫描完成：存活 " + alive.Count + " 台，用时 " + secText + "s ——");
                    string report = sb.ToString();
                    int aliveCount = alive.Count;
                    List<HostHit> hitsFinal = alive;
                    Dictionary<string, string> macsFinal = macs;
                    try
                    {
                        MethodInvoker apply = delegate
                        {
                            try { bar.Value = total; } catch { }
                            status.Text = "扫描完成：共 " + total + " 个地址，存活 " + aliveCount + " 台，用时 " + secText + "s";
                            run.Enabled = true;
                            lastHits = hitsFinal;
                            lastMacs = macsFinal;
                            SetText(outBox, report);
                        };
                        if (bar.InvokeRequired) bar.BeginInvoke(apply); else apply();
                    }
                    catch { }
                });
            };
            return p;
        }

        TabPage BuildWhois()
        {
            TabPage p = Page("WHOIS");
            p.Controls.Add(Ui.Lbl("查询对象", 12, 16, 70, 22));
            TextBox q = Ui.Txt("8.8.8.8", 84, 13, 300);
            p.Controls.Add(q);
            p.Controls.Add(Ui.Lbl("超时(ms)", 396, 16, 70, 22));
            TextBox tmo = Ui.Txt("8000", 468, 13, 60);
            p.Controls.Add(tmo);
            Button run = Ui.Btn("查询 WHOIS", 540, 11, 110, 28);
            p.Controls.Add(run);
            EnterRun(q, run);
            EnterRun(tmo, run);
            TextBox outBox = Output(12, 50, 838, 500);
            p.Controls.Add(outBox);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            run.Click += delegate
            {
                string query = Clean(q.Text);
                int t;
                if (!int.TryParse(Clean(tmo.Text), out t)) t = 8000;
                outBox.Text = "正在查询 " + query + " …";
                string qq = query; int tt = t;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    SetText(outBox, Probes.Whois(qq, tt));
                });
            };
            return p;
        }

        TabPage BuildDns()
        {
            TabPage p = Page("DNS");
            p.Controls.Add(Ui.Lbl("域名", 12, 16, 40, 22));
            TextBox name = Ui.Txt("www.baidu.com", 52, 13, 240);
            p.Controls.Add(name);
            p.Controls.Add(Ui.Lbl("类型", 306, 16, 40, 22));
            ComboBox type = new ComboBox();
            type.DropDownStyle = ComboBoxStyle.DropDownList;
            type.Location = new Point(346, 12);
            type.Size = new Size(100, 26);
            type.Items.AddRange(new object[] { "A", "AAAA", "CNAME", "MX", "NS", "TXT", "SOA", "SRV", "PTR" });
            type.SelectedIndex = 0;
            p.Controls.Add(type);
            p.Controls.Add(Ui.Lbl("DNS 服务器", 462, 16, 84, 22));
            TextBox server = Ui.Txt("223.5.5.5", 550, 13, 130);
            p.Controls.Add(server);
            Button run = Ui.Btn("开始查询", 700, 11, 100, 28);
            p.Controls.Add(run);
            EnterRun(name, run);
            EnterRun(server, run);
            TextBox outBox = Output(12, 50, 838, 500);
            p.Controls.Add(outBox);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };

            run.Click += delegate
            {
                string n = Clean(name.Text);
                string ty = type.SelectedItem.ToString();
                string srv = Clean(server.Text);
                outBox.Text = "正在查询 " + n + " 的 " + ty + " 记录 …";
                ThreadPool.QueueUserWorkItem(delegate
                {
                    StringBuilder sb = new StringBuilder();
                    sb.AppendLine("查询 " + n + "  类型 " + ty + "  服务器 " + srv);
                    sb.AppendLine();
                    sb.AppendLine(DnsQuery.Query(n, ty, srv, 3000));
                    SetText(outBox, sb.ToString());
                });
            };
            return p;
        }

        public class TraceRow
        {
            public int N;
            public string Ip = "";
            public double Avg = 0;
            public string Tag = "查询中…";
            public string Proto = "ICMP";
        }

        TabPage BuildTrace()
        {
            TabPage p = Page("Traceroute");
            p.Controls.Add(Ui.Lbl("目标", 12, 16, 40, 22));
            TextBox host = Ui.Txt(traceHostInit.Length > 0 ? traceHostInit : "www.baidu.com", 52, 13, 200);
            p.Controls.Add(host);
            p.Controls.Add(Ui.Lbl("最大跳", 266, 16, 56, 22));
            TextBox maxHops = Ui.Txt("20", 326, 13, 50);
            p.Controls.Add(maxHops);
            p.Controls.Add(Ui.Lbl("单跳等待s", 386, 16, 76, 22));
            TextBox wait = Ui.Txt("1", 464, 13, 46);
            p.Controls.Add(wait);
            Button run = Ui.Btn("开始追踪", 526, 11, 100, 28);
            p.Controls.Add(run);
            Label info = new Label();
            info.SetBounds(14, 50, 836, 20);
            info.Font = Ui.Mono();
            info.ForeColor = Color.FromArgb(64, 64, 64);
            info.Text = "";
            info.AutoEllipsis = true;
            p.Controls.Add(info);
            TextBox outBox = Output(12, 76, 838, 468);
            p.Controls.Add(outBox);
            Button cp = Ui.Btn("复制结果", 764, 554, 86, 26);
            p.Controls.Add(cp);
            cp.Click += delegate { Clipboard.SetText(outBox.Text); };
            Label hint = new Label();
            hint.SetBounds(12, 558, 744, 20);
            hint.Font = Ui.Mono();
            hint.ForeColor = Color.FromArgb(120, 120, 120);
            hint.Text = TraceHint;
            hint.AutoEllipsis = true;
            p.Controls.Add(hint);

            EnterRun(host, run);
            EnterRun(maxHops, run);
            EnterRun(wait, run);
            traceRunButton = run;

            run.Click += delegate
            {
                string h = Clean(host.Text);
                if (h.Length == 0) { outBox.Text = "请填写追踪目标"; return; }
                int mh, ws;
                if (!int.TryParse(Clean(maxHops.Text), out mh)) mh = 20;
                if (!int.TryParse(Clean(wait.Text), out ws)) ws = 1;
                if (mh < 1) mh = 1;
                if (mh > 64) mh = 64;
                if (ws < 1) ws = 1;
                if (ws > 5) ws = 5;

                string header = "目标：" + h + "    追踪中 …";
                List<TraceRow> rows = new List<TraceRow>();
                object lk = new object();
                string noteText = "";
                info.Text = header;
                outBox.Text = "正在追踪 …";
                run.Enabled = false;

                Action redraw = delegate
                {
                    string text;
                    lock (lk) { text = RenderTable(rows); }
                    info.Text = header + (noteText.Length > 0 ? "  ·  " + noteText : "");
                    SetText(outBox, text);
                };

                ThreadPool.QueueUserWorkItem(delegate
                {
                    string hd, note;
                    TraceRun(h, mh, ws, rows, lk, redraw, out hd, out note);
                    noteText = note;
                    string text;
                    lock (lk) { text = RenderTable(rows); }
                    info.Text = hd + (noteText.Length > 0 ? "  ·  " + noteText : "");
                    SetText(outBox, text);
                    try
                    {
                        if (run.InvokeRequired) run.BeginInvoke((MethodInvoker)delegate { run.Enabled = true; });
                        else run.Enabled = true;
                    }
                    catch { }
                });
            };
            return p;
        }

        // 真正跑 tracert 并逐行解析的公共核心，界面和 /trace 自检都走这里
        static void TraceRun(string h, int mh, int ws, List<TraceRow> rows, object lk, Action redraw, out string header, out string note)
        {
            string targetIp = ResolveFirstIp(h);
            header = "目标：" + h + (targetIp.Length > 0 ? " (" + targetIp + ")" : "") + "    最多 " + mh + " 跳";
            note = "";
            bool arrived = false;
            int arrivedHop = 0;
            int geoPending = 0;
            Process proc = new Process();
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "tracert.exe";
                psi.Arguments = "-d -h " + mh + " -w " + (ws * 1000) + " " + h;
                psi.UseShellExecute = false;
                psi.RedirectStandardOutput = true;
                psi.CreateNoWindow = true;
                try { psi.StandardOutputEncoding = Encoding.GetEncoding(936); } catch { }
                proc.StartInfo = psi;
                proc.Start();

                string line;
                int lastHop = 0;
                while (!arrived && (line = proc.StandardOutput.ReadLine()) != null)
                {
                    string t = line.Trim();
                    if (t.Length == 0) continue;

                    // 头部「到 www.a.shifen.com [157.148.69.186] 的路由」里拿到真实目标地址
                    if (t.IndexOf('[') >= 0 && t.IndexOf(']') > 0)
                    {
                        int a = t.IndexOf('['), b = t.IndexOf(']', a + 1);
                        if (b > a)
                        {
                            string cand = t.Substring(a + 1, b - a - 1).Trim();
                            if (IpUtil.IsIPv4(cand)) targetIp = cand;
                        }
                    }

                    string[] tk = t.Split(new char[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
                    if (tk.Length == 0) continue;
                    int hop;
                    int hopParsed;
                    int start = 0;
                    bool hasHopNum = false;
                    if (int.TryParse(tk[0], out hopParsed))
                    {
                        hop = hopParsed; lastHop = hop; start = 1; hasHopNum = true;
                    }
                    else if (lastHop > 0) hop = lastHop;
                    else continue;

                    string ip = "";
                    List<double> vals = new List<double>();
                    for (int i = start; i < tk.Length; i++)
                    {
                        string tokv = tk[i];
                        if (tokv == "*") continue;
                        string cand = tokv.Trim('<', '>');
                        if (IpUtil.IsIPv4(cand)) { if (ip.Length == 0) ip = cand; continue; }
                        string low = tokv.ToLowerInvariant();
                        if ((low == "ms" || low == "毫秒") && i > 0)
                        {
                            string prev = tk[i - 1];
                            double v;
                            if (prev.StartsWith("<")) vals.Add(0.5);
                            else if (double.TryParse(prev, out v)) vals.Add(v);
                        }
                    }
                    if (ip.Length == 0 && vals.Count == 0 && !hasHopNum) continue;

                    bool isTarget = ip.Length > 0 && targetIp.Length > 0 && ip == targetIp;
                    lock (lk)
                    {
                        TraceRow r = null;
                        foreach (TraceRow x in rows) if (x.N == hop) { r = x; break; }
                        if (r == null)
                        {
                            r = new TraceRow();
                            r.N = hop;
                            if (ip.Length > 0 && Geo.IsPrivate(ip)) r.Tag = "内网 / 本机";
                            rows.Add(r);
                            rows.Sort(delegate(TraceRow x1, TraceRow x2) { return x1.N - x2.N; });
                        }
                        if (r.Ip.Length == 0 && ip.Length > 0) r.Ip = ip;
                        if (vals.Count > 0)
                        {
                            double sum = 0;
                            foreach (double v in vals) sum += v;
                            r.Avg = sum / vals.Count;
                        }
                        r.Proto = "ICMP";
                        if (isTarget) { arrived = true; arrivedHop = hop; }
                    }
                    if (redraw != null) redraw();

                    if (ip.Length > 0 && !Geo.IsPrivate(ip))
                    {
                        string gip = ip;
                        Interlocked.Increment(ref geoPending);
                        Thread gth = new Thread(delegate()
                        {
                            try
                            {
                                Geo.Fill(new List<string>(new string[] { gip }));
                                string tag = Geo.Tag(gip);
                                lock (lk)
                                {
                                    foreach (TraceRow r2 in rows) if (r2.Ip == gip) r2.Tag = tag.Length > 0 ? tag : "未知";
                                }
                                if (redraw != null) redraw();
                            }
                            catch { }
                            finally { Interlocked.Decrement(ref geoPending); }
                        });
                        gth.IsBackground = true;
                        gth.Start();
                    }

                    if (arrived)
                    {
                        note = "第 " + arrivedHop + " 跳已到达目标，后面的探测已停止";
                        try { proc.Kill(); } catch { }
                        lock (lk) { rows.RemoveAll(delegate(TraceRow x) { return x.N > arrivedHop; }); }
                        break;
                    }
                }
            }
            catch (Exception ex)
            {
                note = "追踪失败：" + ex.Message;
            }
            finally
            {
                try { if (!proc.HasExited) proc.Kill(); } catch { }
            }

            // 等归属地查询收尾，最多 10 秒
            for (int i = 0; i < 100; i++)
            {
                if (geoPending <= 0) break;
                Thread.Sleep(100);
            }

            lock (lk)
            {
                foreach (TraceRow r in rows)
                {
                    if (r.Ip.Length > 0 && Geo.IsPrivate(r.Ip)) r.Tag = "内网 / 本机";
                    else if (r.Tag == "查询中…") r.Tag = "未知";
                }
            }
            if (note.Length == 0 && !arrived)
                note = "已跑完 " + mh + " 跳，未到达目标地址（目标可能不回 ICMP，或路径被设备过滤）";
        }

        public static string TraceReport(string h, int mh, int ws)
        {
            List<TraceRow> rows = new List<TraceRow>();
            object lk = new object();
            string header, note;
            TraceRun(h, mh, ws, rows, lk, null, out header, out note);
            return RenderTrace(header, rows, note);
        }

        const string TraceHint = "提示：* 表示该跳不回 ICMP（正常现象，运营商骨干常见），不代表网络断开。";

        static string RenderTable(List<TraceRow> rows)
        {
            StringBuilder sb = new StringBuilder();
            sb.AppendLine(Ui.PadRight("跳", 4) + Ui.PadRight("地址", 18) + Ui.PadRight("时延(均值,ms)", 16) + Ui.PadRight("归属地 / 运营商", 32) + "协议");
            sb.AppendLine(new string('-', 82));
            foreach (TraceRow r in rows)
            {
                string ip = r.Ip.Length > 0 ? r.Ip : "*";
                string ms = r.Avg > 0 ? (r.Avg <= 0.5 ? "<1" : r.Avg.ToString("0.0")) : "*";
                string tag = r.Ip.Length > 0 ? r.Tag : "无响应";
                sb.AppendLine(Ui.PadRight(r.N.ToString(), 4) + Fit(ip, 18) + Ui.PadRight(ms, 16) + Fit(tag, 32) + (r.Ip.Length > 0 ? r.Proto : "—"));
            }
            return sb.ToString();
        }

        static string RenderTrace(string header, List<TraceRow> rows, string note)
        {
            StringBuilder sb = new StringBuilder();
            sb.AppendLine(header);
            sb.AppendLine(TraceHint);
            if (note != null && note.Length > 0) sb.AppendLine(note);
            sb.AppendLine();
            sb.Append(RenderTable(rows));
            return sb.ToString();
        }

        static string Fit(string s, int cells)
        {
            if (Ui.Cells(s) <= cells) return Ui.PadRight(s, cells);
            StringBuilder t = new StringBuilder();
            int acc = 0;
            foreach (char c in s)
            {
                int w = c > 255 ? 2 : 1;
                if (acc + w > cells - 1) break;
                t.Append(c); acc += w;
            }
            return Ui.PadRight(t.ToString() + "…", cells);
        }

        static string Clean(string s)
        {
            if (s == null) return "";
            return s.Replace("\r", "").Replace("\n", "").Replace("\t", "").Trim();
        }

        // 输入框回车即开始探测；粘贴进来的多行文本自动去掉换行
        static void EnterRun(TextBox box, Button run)
        {
            box.KeyDown += delegate(object s, KeyEventArgs e)
            {
                if (e.KeyCode == Keys.Enter)
                {
                    e.SuppressKeyPress = true;
                    e.Handled = true;
                    box.Text = Clean(box.Text);
                    if (run.Enabled) run.PerformClick();
                }
                if (e.Control && e.KeyCode == Keys.V)
                {
                    box.BeginInvoke((MethodInvoker)delegate { if (box.Text.IndexOf('\n') >= 0 || box.Text.IndexOf('\r') >= 0) box.Text = Clean(box.Text); });
                }
            };
        }

        static string ResolveFirstIp(string host)
        {
            try
            {
                IPAddress[] ips = Dns.GetHostAddresses(host);
                foreach (IPAddress a in ips) if (a.AddressFamily == AddressFamily.InterNetwork) return a.ToString();
            }
            catch { }
            return "";
        }


        [System.Runtime.InteropServices.DllImport("user32.dll")]
        static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);

        static void SetText(TextBox box, string text)
        {
            try
            {
                Action apply = delegate
                {
                    box.Text = text;
                    SendMessage(box.Handle, 0x00B1, IntPtr.Zero, IntPtr.Zero); // EM_SETSEL 0,0
                    SendMessage(box.Handle, 0x00B7, IntPtr.Zero, IntPtr.Zero); // EM_SCROLLCARET
                    SendMessage(box.Handle, 0x0115, (IntPtr)6, IntPtr.Zero);    // WM_VSCROLL SB_TOP
                    SendMessage(box.Handle, 0x00B6, IntPtr.Zero, (IntPtr)1);    // EM_LINESCROLL +1
                    SendMessage(box.Handle, 0x00B6, IntPtr.Zero, (IntPtr)(-1));  // EM_LINESCROLL -1
                };
                if (box.InvokeRequired) box.BeginInvoke((MethodInvoker)delegate { apply(); });
                else apply();
            }
            catch { }
        }
    }
}
















