using System;
using System.Collections.Generic;
using System.Text;

namespace IpSwitcher
{
    public static class Subnet
    {
        public static string Report(string block, string maskText, int subnets)
        {
            StringBuilder sb = new StringBuilder();
            string ipPart = block;
            int bits = -1;
            int slash = block.IndexOf('/');
            if (slash > 0)
            {
                ipPart = block.Substring(0, slash).Trim();
                int b;
                if (int.TryParse(block.Substring(slash + 1).Trim(), out b) && b >= 0 && b <= 32) bits = b;
            }
            uint? v = IpUtil.Parse(ipPart);
            if (v == null) return "网络地址格式不正确。";
            if (bits < 0)
            {
                int? mb = IpUtil.MaskBits(maskText);
                if (mb == null) return "子网掩码无法识别，可填 255.255.255.0 或 24。";
                bits = mb.Value;
            }
            uint mask = bits == 0 ? 0 : (0xFFFFFFFFu << (32 - bits));
            uint net = v.Value & mask;
            uint bcast = net | (~mask);
            long total = (long)(bcast - net) + 1;

            sb.AppendLine("输入：" + block + (maskText.Length > 0 ? "  掩码 " + maskText : ""));
            sb.AppendLine("网络地址：" + IpUtil.ToText(net) + " / " + bits);
            sb.AppendLine("子网掩码：" + IpUtil.MaskText(bits) + "（/" + bits + "）");
            sb.AppendLine("广播地址：" + IpUtil.ToText(bcast));
            if (bits >= 31)
            {
                sb.AppendLine("可用主机：" + IpUtil.ToText(net) + " ~ " + IpUtil.ToText(bcast) + "（共 " + total + " 个）");
            }
            else
            {
                sb.AppendLine("可用主机：" + IpUtil.ToText(net + 1) + " ~ " + IpUtil.ToText(bcast - 1) + "（共 " + (total - 2) + " 个）");
            }
            uint blockMask = mask;
            string cls = ClassOf(net);
            sb.AppendLine("地址类别：" + cls);
            sb.AppendLine("私有地址：" + (Geo.IsPrivate(IpUtil.ToText(net)) ? "是" : "否"));

            if (subnets > 1)
            {
                int need = 0;
                int cap = 1;
                while (cap < subnets) { cap = cap * 2; need++; }
                if (need > 32 - bits || need > 30)
                {
                    sb.AppendLine();
                    sb.AppendLine("子网数 " + subnets + " 超出可用空间（/K 最多 2^" + (32 - bits) + " 个子网）。");
                    return sb.ToString();
                }
                int nb = bits + need;
                uint step = 1u << (32 - nb);
                uint snMask = IpUtil.MaskFromBits(nb);
                sb.AppendLine();
                sb.AppendLine("等分为 " + cap + " 个子网（每子网 /" + nb + "）：");
                int shown = 0;
                for (uint i = 0; i < cap; i++)
                {
                    uint sn = net + i * step;
                    uint snB = sn | (~snMask);
                    sb.AppendLine(Ui.PadRight("子网 " + (i + 1), 9) + Ui.PadRight(IpUtil.ToText(sn) + "/" + nb, 20)
                        + " 掩码 " + Ui.PadRight(IpUtil.MaskText(nb), 16)
                        + " 主机 " + IpUtil.ToText(sn + 1) + " ~ " + IpUtil.ToText(snB - 1));
                    shown++;
                    if (shown > 256)
                    {
                        sb.AppendLine("… 其余 " + (cap - shown) + " 个子网省略");
                        break;
                    }
                }
            }
            return sb.ToString().TrimEnd();
        }

        static string ClassOf(uint net)
        {
            byte a = (byte)(net >> 24);
            if (a < 128) return "A 类";
            if (a < 192) return "B 类";
            if (a < 224) return "C 类";
            if (a < 240) return "D 类（组播）";
            return "E 类（保留）";
        }
    }

    public static class Summary
    {
        class Net
        {
            public uint Addr;
            public int Bits;
        }

        public static string Report(string text)
        {
            List<Net> list = new List<Net>();
            StringBuilder err = new StringBuilder();
            foreach (string raw in text.Replace("\r", "").Split('\n'))
            {
                string line = raw.Trim();
                if (line.Length == 0 || line.StartsWith("#")) continue;
                string[] parts = line.Split(new char[] { ' ', '\t', ',' }, StringSplitOptions.RemoveEmptyEntries);
                string ipPart = parts[0];
                int bits = -1;
                int slash = ipPart.IndexOf('/');
                if (slash > 0)
                {
                    int b;
                    if (int.TryParse(ipPart.Substring(slash + 1), out b) && b >= 0 && b <= 32) bits = b;
                    ipPart = ipPart.Substring(0, slash);
                }
                uint? v = IpUtil.Parse(ipPart);
                if (v == null) { err.AppendLine("跳过无法识别的行：" + line); continue; }
                if (bits < 0 && parts.Length > 1)
                {
                    int? mb = IpUtil.MaskBits(parts[1]);
                    if (mb != null) bits = mb.Value;
                }
                if (bits < 0) { err.AppendLine("缺少掩码，已按 /32 处理：" + line); bits = 32; }
                Net n = new Net();
                n.Bits = bits;
                n.Addr = v.Value & (bits == 0 ? 0 : (0xFFFFFFFFu << (32 - bits)));
                list.Add(n);
            }
            if (list.Count == 0) return "没有可计算的网段。" + (err.Length > 0 ? "\r\n" + err.ToString() : "");

            bool changed = true;
            int inputCount = list.Count;
            while (changed)
            {
                changed = false;
                for (int i = 0; i < list.Count && !changed; i++)
                {
                    for (int j = i + 1; j < list.Count; j++)
                    {
                        Net a = list[i];
                        Net b = list[j];
                        if (a.Bits != b.Bits) continue;
                        if (a.Bits <= 0) continue;
                        uint size = 1u << (32 - a.Bits);
                        if ((a.Addr ^ b.Addr) == size && (a.Addr & size) == 0)
                        {
                            a.Addr = a.Addr & IpUtil.MaskFromBits(a.Bits - 1);
                            a.Bits--;
                            list.RemoveAt(j);
                            changed = true;
                            break;
                        }
                    }
                }
            }

            StringBuilder sb = new StringBuilder();
            sb.AppendLine("输入 " + inputCount + " 个网段，汇总后 " + list.Count + " 条：");
            List<string> outs = new List<string>();
            foreach (Net n in list)
            {
                string mask = IpUtil.MaskText(n.Bits);
                outs.Add(Ui.PadRight(IpUtil.ToText(n.Addr) + "/" + n.Bits, 20) + " 掩码 " + mask);
            }
            foreach (string o in outs) sb.AppendLine(o);
            sb.AppendLine();
            sb.Append("汇总后共 " + list.Count + " 条。");
            if (err.Length > 0) sb.AppendLine().Append(err.ToString().TrimEnd());
            return sb.ToString();
        }
    }
}
