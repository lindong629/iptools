using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Text;
using System.Windows.Forms;

namespace IpSwitcher
{
    public class MainForm : Form
    {
        public const string AppVersion = "2.5";
        ComboBox cboAdapter;
        TextBox txtStatus;
        ListView lv;
        Label lblDetail;
        ComboBox cboPAC;
        CheckBox chkPAC;
        Button btnApplyPAC;
        Button btnAwake;
        Label lblPACState;
        Button btnTools;
        Timer refreshTimer;
        Timer applyPollTimer;
        int applyPollTicks = 0;
        int applyPollStable = 0;
        bool awakeOn = false;
        Dictionary<string, string> adapterMap = new Dictionary<string, string>();
        List<ConfigItem> viewConfigs = new List<ConfigItem>();

        public MainForm()
        {
            Text = "IP 切换器 v" + AppVersion;
            ClientSize = new Size(1040, 656);
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            Font = Ui.F9();

            Label lblService = Ui.Lbl("网络适配器", 20, 22, 76, 20);
            lblService.Font = Ui.FB();
            Controls.Add(lblService);

            cboAdapter = Ui.Cbo(96, 18, 470);
            cboAdapter.DropDownWidth = 560;
            cboAdapter.DrawMode = DrawMode.OwnerDrawFixed;
            cboAdapter.ItemHeight = 20;
            cboAdapter.DrawItem += DrawAdapterItem;
            cboAdapter.SelectedIndexChanged += delegate { UpdateStatus(); };
            Controls.Add(cboAdapter);

            Button btnRefresh = Ui.Btn("刷新", 574, 17, 76, 28);
            btnRefresh.Click += delegate { RefreshAll(true); };
            Controls.Add(btnRefresh);

            btnAwake = Ui.Btn("☀ 屏幕常亮", 658, 17, 132, 28);
            btnAwake.Click += delegate { ToggleAwake(); };
            Controls.Add(btnAwake);
            if (!Sys.AwakeSupported)
            {
                btnAwake.Text = "屏幕常亮（不可用）";
                btnAwake.Enabled = false;
            }

            btnTools = Ui.Btn("网络工具箱", 798, 17, 150, 28);
            btnTools.Font = Ui.FB();
            btnTools.BackColor = Color.FromArgb(232, 240, 254);
            btnTools.Click += delegate
            {
                using (ToolsForm tf = new ToolsForm()) tf.ShowDialog(this);
            };
            Controls.Add(btnTools);

            Label lblAutoDot = Ui.Lbl("●", 958, 22, 14, 20);
            lblAutoDot.ForeColor = Color.FromArgb(46, 170, 80);
            Controls.Add(lblAutoDot);

            Label lblAuto = Ui.Lbl("为当前出口", 973, 22, 70, 20);
            lblAuto.ForeColor = Color.Gray;
            Controls.Add(lblAuto);

            txtStatus = new TextBox();
            txtStatus.Multiline = true;
            txtStatus.ReadOnly = true;
            txtStatus.ScrollBars = ScrollBars.Vertical;
            txtStatus.WordWrap = false;
            txtStatus.Font = Ui.Mono();
            txtStatus.BackColor = Color.FromArgb(250, 250, 250);
            txtStatus.Location = new Point(20, 56);
            txtStatus.Size = new Size(1000, 150);
            Controls.Add(txtStatus);

            Label lblList = Ui.Lbl("场景配置", 20, 214, 80, 20);
            lblList.Font = Ui.FB();
            Controls.Add(lblList);

            Label lblHint = Ui.Lbl("双击一行即应用（点一次就生效）", 104, 216, 300, 18);
            lblHint.ForeColor = Color.Gray;
            Controls.Add(lblHint);

            lv = new ListView();
            lv.View = View.Details;
            lv.FullRowSelect = true;
            lv.GridLines = true;
            lv.HideSelection = false;
            lv.MultiSelect = false;
            lv.Location = new Point(20, 238);
            lv.Size = new Size(1000, 240);
            lv.Columns.Add("场景名称", 230);
            lv.Columns.Add("获取方式", 100);
            lv.Columns.Add("IP / 掩码", 200);
            lv.Columns.Add("网关", 150);
            lv.Columns.Add("DNS", 170);
            lv.Columns.Add("PAC", 130);
            lv.SelectedIndexChanged += delegate { UpdateDetail(); };
            lv.DoubleClick += delegate { ApplySelected(false); };
            Controls.Add(lv);

            lblDetail = Ui.Lbl("", 22, 486, 1000, 20);
            lblDetail.ForeColor = Color.DimGray;
            Controls.Add(lblDetail);

            Label lblPAC = Ui.Lbl("PAC 自动代理", 20, 516, 86, 20);
            lblPAC.Font = Ui.FB();
            Controls.Add(lblPAC);

            chkPAC = new CheckBox();
            chkPAC.Text = "启用";
            chkPAC.Location = new Point(110, 514);
            chkPAC.Size = new Size(60, 22);
            chkPAC.CheckedChanged += delegate
            {
                Store.Setting.PacEnabled = chkPAC.Checked;
                cboPAC.Enabled = chkPAC.Checked;
                btnApplyPAC.Enabled = chkPAC.Checked;
                Store.Save();
            };
            Controls.Add(chkPAC);

            cboPAC = Ui.Cbo(172, 512, 300);
            Controls.Add(cboPAC);

            btnApplyPAC = Ui.Btn("应用 PAC", 478, 511, 96, 28);
            btnApplyPAC.Click += delegate { ApplyPacOnly(); };
            Controls.Add(btnApplyPAC);

            Button btnManagePAC = Ui.Btn("管理 PAC…", 580, 511, 100, 28);
            btnManagePAC.Click += delegate { ManagePac(); };
            Controls.Add(btnManagePAC);

            lblPACState = Ui.Lbl("", 686, 516, 340, 20);
            lblPACState.ForeColor = Color.DimGray;
            Controls.Add(lblPACState);

            Button btnApply = Ui.Btn("应用此配置", 20, 556, 130, 34);
            btnApply.Click += delegate { ApplySelected(false); };
            Controls.Add(btnApply);

            Button btnAdd = Ui.Btn("新建", 162, 556, 78, 34);
            btnAdd.Click += delegate { AddConfig(); };
            Controls.Add(btnAdd);

            Button btnEdit = Ui.Btn("编辑", 246, 556, 78, 34);
            btnEdit.Click += delegate { EditConfig(); };
            Controls.Add(btnEdit);

            Button btnDup = Ui.Btn("复制", 330, 556, 78, 34);
            btnDup.Click += delegate { DupConfig(); };
            Controls.Add(btnDup);

            Button btnDel = Ui.Btn("删除", 414, 556, 78, 34);
            btnDel.Click += delegate { DelConfig(); };
            Controls.Add(btnDel);

            Label lblFoot = Ui.Lbl("修改网络配置需要管理员权限，每次应用会弹一次 UAC 授权。", 508, 566, 512, 18);
            lblFoot.ForeColor = Color.Gray;
            Controls.Add(lblFoot);

            refreshTimer = new Timer();
            refreshTimer.Interval = 1600;
            refreshTimer.Tick += delegate
            {
                refreshTimer.Stop();
                RefreshAll(false);
            };

            applyPollTimer = new Timer();
            applyPollTimer.Interval = 800;
            applyPollTimer.Tick += delegate { ApplyPollTick(); };

            Load += delegate
            {
                RefreshAll(false);
                RefreshPacCombo();
            };
        }

        void ToggleAwake()
        {
            awakeOn = !awakeOn;
            if (awakeOn)
            {
                if (Sys.KeepAwake(true))
                {
                    btnAwake.Text = "☀ 常亮中 · 点此关闭";
                    btnAwake.BackColor = Color.FromArgb(198, 239, 206);
                    txtStatus.Text = "已开启屏幕常亮：显示器不会因空闲而关闭（锁屏/合盖仍按系统设置）。";
                }
                else
                {
                    awakeOn = false;
                    MessageBox.Show(this, "当前系统不支持屏幕常亮控制。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                }
            }
            else
            {
                Sys.KeepAwake(false);
                btnAwake.Text = "☀ 屏幕常亮";
                btnAwake.BackColor = Color.FromArgb(240, 240, 240);
                txtStatus.Text = "已关闭屏幕常亮。";
            }
        }

        void DrawAdapterItem(object sender, DrawItemEventArgs e)
        {
            bool dropped = cboAdapter.DroppedDown;
            if (dropped) e.DrawBackground();
            else e.Graphics.FillRectangle(SystemBrushes.Window, e.Bounds);
            if (e.Index < 0 && cboAdapter.SelectedIndex < 0) return;
            string txt = "";
            if (e.Index >= 0 && e.Index < cboAdapter.Items.Count) txt = cboAdapter.Items[e.Index].ToString();
            else if (cboAdapter.SelectedIndex >= 0) txt = cboAdapter.SelectedItem.ToString();
            string alias = adapterMap.ContainsKey(txt) ? adapterMap[txt] : "";
            bool active = alias.Length > 0 && alias == Adapters.ActiveAlias();
            Rectangle r = e.Bounds;
            int x = r.Left + 2;
            if (active)
            {
                TextRenderer.DrawText(e.Graphics, "●", cboAdapter.Font, new Point(x, r.Top + 1), Color.FromArgb(46, 170, 80), TextFormatFlags.NoPadding);
                x += 14;
            }
            Color fore = (dropped && (e.State & DrawItemState.Selected) != 0) ? SystemColors.HighlightText : cboAdapter.ForeColor;
            TextRenderer.DrawText(e.Graphics, txt, cboAdapter.Font, new Rectangle(x, r.Top, r.Right - x, r.Height), fore, TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            if ((e.State & DrawItemState.Focus) != 0 && (e.State & DrawItemState.NoFocusRect) == 0) e.DrawFocusRectangle();
        }

        void RefreshAll(bool userAction)
        {
            string before = "";
            if (cboAdapter.SelectedIndex >= 0)
            {
                string key = cboAdapter.SelectedItem.ToString();
                if (adapterMap.ContainsKey(key)) before = adapterMap[key];
            }
            Adapters.Invalidate();
            List<AdapterInfo> rows = Adapters.Physical();
            Adapters.OrderByLink(rows);

            adapterMap.Clear();
            cboAdapter.BeginUpdate();
            cboAdapter.Items.Clear();
            int selectAt = -1;
            foreach (AdapterInfo a in rows)
            {
                string txt = a.Alias + " · " + a.Mode;
                if (a.LinkUp) txt += a.Ip.Length > 0 ? " · " + a.Ip : " · 已连接（无 IP）";
                else txt += " · 未连接";
                adapterMap[txt] = a.Alias;
                cboAdapter.Items.Add(txt);
                if (before.Length > 0 && a.Alias == before) selectAt = cboAdapter.Items.Count - 1;
            }
            cboAdapter.EndUpdate();
            if (selectAt < 0)
            {
                AdapterInfo def = Adapters.DefaultPick(rows);
                if (def != null) selectAt = rows.IndexOf(def);
            }
            if (selectAt < 0 && cboAdapter.Items.Count > 0) selectAt = 0;
            if (selectAt >= 0) cboAdapter.SelectedIndex = selectAt;
            else txtStatus.Text = "未找到可用网络适配器";

            RefreshList();
            RefreshPacCombo();
            RefreshTopPac();
        }

        void UpdateStatus()
        {
            if (cboAdapter.SelectedIndex < 0) { txtStatus.Text = "未找到可用网络适配器"; return; }
            string key = cboAdapter.SelectedItem.ToString();
            if (!adapterMap.ContainsKey(key)) return;
            string alias = adapterMap[key];
            txtStatus.Text = "正在读取…";
            Application.DoEvents();
            txtStatus.Text = StatusText.Build(alias);
        }

        /// 应用配置后的自动刷新：切到 DHCP 后系统通常要过几秒才拿到租约，
        /// 以前 1.6 秒只刷新一次，会读到没有地址的状态且不再更新。
        /// 现在每 0.8 秒刷新一次，拿到 IP 后再等 3 拍（约 2.4 秒，让 DNS 跟上）停止，最长 20 秒。
        void ApplyPollTick()
        {
            applyPollTimer.Stop();
            applyPollTicks++;
            RefreshAll(false);
            UpdateStatus();
            string alias = SelectedAlias();
            bool hasIp = false;
            if (alias.Length > 0)
            {
                foreach (AdapterInfo x in Adapters.All())
                    if (x.Alias == alias && x.Ip.Length > 0) { hasIp = true; break; }
            }
            if (hasIp) applyPollStable++; else applyPollStable = 0;
            if (hasIp && applyPollStable >= 3) return;
            if (applyPollTicks >= 25)
            {
                if (!hasIp)
                    txtStatus.AppendText(Environment.NewLine + Environment.NewLine + "⚠️ 已等待 20 秒仍未获取到地址：请检查网线 / Wi-Fi 是否连接，或该网络是否有 DHCP 服务（或点「刷新」重试）。");
                return;
            }
            applyPollTimer.Start();
        }

        string SelectedAlias()
        {
            if (cboAdapter.SelectedIndex < 0) return "";
            string key = cboAdapter.SelectedItem.ToString();
            return adapterMap.ContainsKey(key) ? adapterMap[key] : "";
        }

        void RefreshList()
        {
            lv.BeginUpdate();
            lv.Items.Clear();
            viewConfigs.Clear();
            foreach (ConfigItem c in Store.Configs)
            {
                viewConfigs.Add(c);
                ListViewItem it = new ListViewItem(c.Name);
                it.Tag = c;
                it.SubItems.Add(c.Mode == "dhcp" ? "自动（DHCP）" : "手动");
                it.SubItems.Add(c.Mode == "dhcp" ? "—" : c.Ip + " / " + c.Mask);
                it.SubItems.Add(c.Gateway.Length > 0 ? c.Gateway : "—");
                it.SubItems.Add(c.Dns.Count > 0 ? string.Join(", ", c.Dns.ToArray()) : "—");
                string pac = "不改动";
                if (c.PacEnabled)
                {
                    string pn = Store.PacName(c.PacId);
                    pac = pn.Length > 0 ? pn : "未指定";
                }
                it.SubItems.Add(pac);
                lv.Items.Add(it);
            }
            lv.EndUpdate();
            if (lv.Items.Count > 0 && lv.SelectedIndices.Count == 0) lv.Items[0].Selected = true;
            UpdateDetail();
        }

        void UpdateDetail()
        {
            if (lv.SelectedItems.Count == 0) { lblDetail.Text = ""; return; }
            ConfigItem c = (ConfigItem)lv.SelectedItems[0].Tag;
            StringBuilder sb = new StringBuilder();
            if (c.Mode == "dhcp") sb.Append("自动获取 IP（DHCP）");
            else
            {
                sb.Append("IP ").Append(c.Ip).Append("  掩码 ").Append(c.Mask);
                if (c.Gateway.Length > 0) sb.Append("  网关 ").Append(c.Gateway);
            }
            if (c.Dns.Count > 0) sb.Append("  DNS ").Append(string.Join(", ", c.Dns.ToArray()));
            if (c.SearchDomains.Count > 0) sb.Append("  域 ").Append(string.Join(", ", c.SearchDomains.ToArray()));
            if (c.PacEnabled)
            {
                string pn = Store.PacName(c.PacId);
                sb.Append(pn.Length > 0 ? "  PAC " + pn : "  PAC 未指定");
            }
            else sb.Append("  PAC 不改动");
            lblDetail.Text = sb.ToString();
        }

        public void RefreshPacCombo()
        {
            string before = "";
            if (cboPAC.SelectedIndex >= 0) before = Store.Pacs.Count > 0 && cboPAC.SelectedIndex < Store.Pacs.Count ? Store.Pacs[cboPAC.SelectedIndex].Id : "";
            cboPAC.BeginUpdate();
            cboPAC.Items.Clear();
            foreach (PacItem p in Store.Pacs) cboPAC.Items.Add(p.Name);
            cboPAC.EndUpdate();
            int at = -1;
            for (int i = 0; i < Store.Pacs.Count; i++) if (Store.Pacs[i].Id == before) at = i;
            if (at < 0 && Store.Pacs.Count > 0) at = 0;
            if (at >= 0) cboPAC.SelectedIndex = at;
            chkPAC.Checked = Store.Setting.PacEnabled;
            cboPAC.Enabled = chkPAC.Checked;
            btnApplyPAC.Enabled = chkPAC.Checked;
        }

        void RefreshTopPac()
        {
            string pac = Sys.SystemPacUrl();
            lblPACState.Text = "系统当前：" + (pac.Length > 0 ? pac : "未设置");
        }

        ApplyRequest BuildRequest(ConfigItem c, string alias)
        {
            ApplyRequest r = new ApplyRequest();
            r.Alias = alias;
            r.Index = Netsh.InterfaceIndex(alias);
            r.Mode = c.Mode;
            r.Ip = c.Ip;
            r.Mask = c.Mask;
            r.Gateway = c.Gateway;
            r.Dns = c.Dns;
            r.Suffixes = c.SearchDomains;
            if (c.PacEnabled) r.PacUrl = Store.PacUrl(c.PacId);
            else r.PacUrl = null;
            return r;
        }

        void RunApply(ApplyRequest r, string what)
        {
            string payload = Path.Combine(Path.GetTempPath(), "ips_" + Guid.NewGuid().ToString("N") + ".txt");
            try
            {
                r.WriteTo(payload);
                string err;
                int code = Sys.RunElevated(Application.ExecutablePath, "/apply \"" + payload + "\"", out err);
                if (code < 0)
                {
                    MessageBox.Show(this, "应用未完成：" + err, "应用", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
                string logPath = Applier.LogPath(payload);
                string logText = "";
                try { if (System.IO.File.Exists(logPath)) logText = System.IO.File.ReadAllText(logPath, Encoding.UTF8); } catch { }
                if (!r.PacOnly)
                {
                    StringBuilder sb = new StringBuilder();
                    sb.AppendLine("已应用「" + what + "」到 " + r.Alias + "（索引 " + r.Index + "）。");
                    if (logText.Trim().Length > 0) sb.AppendLine(logText.Trim());
                    txtStatus.Text = sb.ToString();
                }
                else
                {
                    RefreshTopPac();
                    MessageBox.Show(this, logText.Trim().Length > 0 ? logText.Trim() : "PAC 已应用。", "应用 PAC", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
                RefreshTopPac();
                refreshTimer.Stop();
                if (r.PacOnly)
                {
                    refreshTimer.Start();
                }
                else
                {
                    // 应用配置后每 0.8 秒轮询刷新状态，等 DHCP 租约 / DNS 就绪
                    applyPollTicks = 0;
                    applyPollStable = 0;
                    applyPollTimer.Stop();
                    applyPollTimer.Start();
                }
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "应用失败：" + ex.Message, "应用", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            finally
            {
                try { if (System.IO.File.Exists(payload)) System.IO.File.Delete(payload); } catch { }
                try { string lp = Applier.LogPath(payload); if (System.IO.File.Exists(lp)) System.IO.File.Delete(lp); } catch { }
            }
        }

        void ApplySelected(bool fromDoubleClick)
        {
            if (lv.SelectedItems.Count == 0)
            {
                MessageBox.Show(this, "请先在列表里选一个场景。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            string alias = SelectedAlias();
            if (alias.Length == 0) { MessageBox.Show(this, "没有可用的网络适配器。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning); return; }
            ConfigItem c = (ConfigItem)lv.SelectedItems[0].Tag;
            ApplyRequest r = BuildRequest(c, alias);
            if (r.Index <= 0) { MessageBox.Show(this, "未能取到接口索引，无法应用。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning); return; }
            RunApply(r, c.Name);
        }

        void ApplyPacOnly()
        {
            if (Store.Pacs.Count == 0) { MessageBox.Show(this, "还没有 PAC 配置，请先「管理 PAC…」。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
            int at = cboPAC.SelectedIndex;
            if (at < 0 || at >= Store.Pacs.Count) return;
            ApplyRequest r = new ApplyRequest();
            r.PacOnly = true;
            r.PacUrl = Store.Pacs[at].Url;
            Store.Setting.PacEnabled = chkPAC.Checked;
            Store.Setting.PacId = Store.Pacs[at].Id;
            Store.Save();
            RunApply(r, "PAC");
        }

        void ManagePac()
        {
            using (PacManager pm = new PacManager())
            {
                pm.ShowDialog(this);
            }
            Store.Save();
            RefreshPacCombo();
            RefreshList();
        }

        void AddConfig()
        {
            int n = Store.Configs.Count + 1;
            while (true)
            {
                bool dup = false;
                foreach (ConfigItem x in Store.Configs) if (x.Name == "新场景 " + n) { dup = true; break; }
                if (!dup) break;
                n++;
            }
            ConfigItem c = Store.NewConfig("新场景 " + n, "dhcp");
            using (ConfigEditor ed = new ConfigEditor(c, false))
            {
                if (ed.ShowDialog(this) != DialogResult.OK) return;
                Store.Configs.Add(ed.Result);
                Store.Save();
                RefreshList();
                SelectRow(ed.Result);
                UpdateDetail();
            }
        }

        void EditConfig()
        {
            if (lv.SelectedItems.Count == 0) { MessageBox.Show(this, "请先选一个场景。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
            ConfigItem c = (ConfigItem)lv.SelectedItems[0].Tag;
            using (ConfigEditor ed = new ConfigEditor(c, true))
            {
                if (ed.ShowDialog(this) != DialogResult.OK) return;
                int at = Store.Configs.IndexOf(c);
                if (at >= 0) Store.Configs[at] = ed.Result;
                Store.Save();
                RefreshList();
                SelectRow(ed.Result);
                UpdateDetail();
            }
        }

        void DupConfig()
        {
            if (lv.SelectedItems.Count == 0) { MessageBox.Show(this, "请先选一个场景。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
            ConfigItem c = (ConfigItem)lv.SelectedItems[0].Tag;
            ConfigItem n = Copy(c);
            n.Id = Store.NewId();
            n.Name = c.Name + " 副本";
            Store.Configs.Add(n);
            Store.Save();
            RefreshList();
            SelectRow(n);
        }

        void DelConfig()
        {
            if (lv.SelectedItems.Count == 0) { MessageBox.Show(this, "请先选一个场景。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
            ConfigItem c = (ConfigItem)lv.SelectedItems[0].Tag;
            if (MessageBox.Show(this, "确定删除「" + c.Name + "」吗？", "删除", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            Store.Configs.Remove(c);
            Store.Save();
            RefreshList();
        }

        void SelectRow(ConfigItem c)
        {
            foreach (ListViewItem it in lv.Items)
            {
                ConfigItem t = (ConfigItem)it.Tag;
                if (t.Id == c.Id) { it.Selected = true; it.Focused = true; it.EnsureVisible(); break; }
            }
        }

        static ConfigItem Copy(ConfigItem c)
        {
            ConfigItem n = new ConfigItem();
            n.Id = c.Id;
            n.Name = c.Name;
            n.Mode = c.Mode;
            n.Ip = c.Ip;
            n.Mask = c.Mask;
            n.Gateway = c.Gateway;
            n.Dns = new List<string>(c.Dns);
            n.SearchDomains = new List<string>(c.SearchDomains);
            n.PacId = c.PacId;
            n.PacEnabled = c.PacEnabled;
            return n;
        }
    }

    public class ConfigEditor : Form
    {
        public ConfigItem Result;
        ConfigItem src;
        TextBox txtName, txtIp, txtMask, txtGw, txtDns, txtSuffix;
        ComboBox cboMode, cboPac;
        CheckBox chkPac;

        public ConfigEditor(ConfigItem c, bool editing)
        {
            src = c;
            Text = "编辑场景配置";
            ClientSize = new Size(660, 500);
            StartPosition = FormStartPosition.CenterParent;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = false;
            Font = Ui.F9();

            int lx = 12, fx = 110, fw = 500;

            Controls.Add(Ui.Lbl("配置名称", lx, 16, 92, 20));
            txtName = Ui.Txt(c.Name, fx, 12, fw);
            Controls.Add(txtName);

            Controls.Add(Ui.Lbl("获取方式", lx, 56, 92, 20));
            cboMode = Ui.Cbo(fx, 52, fw);
            cboMode.Items.Add("自动获取 IP（DHCP）");
            cboMode.Items.Add("手动设置 IP");
            cboMode.SelectedIndex = c.Mode == "dhcp" ? 0 : 1;
            cboMode.SelectedIndexChanged += delegate { SyncEnabled(); };
            Controls.Add(cboMode);

            Controls.Add(Ui.Lbl("IP 地址", lx, 96, 92, 20));
            txtIp = Ui.Txt(c.Ip, fx, 92, fw);
            Controls.Add(txtIp);

            Controls.Add(Ui.Lbl("子网掩码", lx, 136, 92, 20));
            txtMask = Ui.Txt(c.Mask, fx, 132, fw);
            Controls.Add(txtMask);

            Controls.Add(Ui.Lbl("网关", lx, 176, 92, 20));
            txtGw = Ui.Txt(c.Gateway, fx, 172, fw);
            Controls.Add(txtGw);

            Controls.Add(Ui.Lbl("DNS 服务器", lx, 216, 92, 20));
            txtDns = Ui.Txt(string.Join(", ", c.Dns.ToArray()), fx, 212, fw);
            Controls.Add(txtDns);

            Controls.Add(Ui.Lbl("搜索域", lx, 256, 92, 20));
            txtSuffix = Ui.Txt(string.Join(", ", c.SearchDomains.ToArray()), fx, 252, fw);
            Controls.Add(txtSuffix);

            Controls.Add(Ui.Lbl("PAC 配置", lx, 296, 92, 20));
            cboPac = Ui.Cbo(fx, 292, fw);
            cboPac.Items.Add("（未指定）");
            foreach (PacItem p in Store.Pacs) cboPac.Items.Add(p.Name);
            int at = 0;
            for (int i = 0; i < Store.Pacs.Count; i++) if (Store.Pacs[i].Id == c.PacId) at = i + 1;
            cboPac.SelectedIndex = at;
            Controls.Add(cboPac);

            chkPac = new CheckBox();
            chkPac.Text = "应用此场景时启用 PAC 自动代理（不勾选则不改动系统 PAC）";
            chkPac.Location = new Point(fx, 330);
            chkPac.Size = new Size(430, 24);
            chkPac.Checked = c.PacEnabled;
            Controls.Add(chkPac);

            Label hint = Ui.Lbl("提示：DNS 多个用逗号分隔；搜索域留空表示不设置。", fx, 388, 500, 20);
            hint.ForeColor = Color.Gray;
            Controls.Add(hint);

            Button ok = Ui.Btn("保存", 410, 448, 90, 32);
            ok.DialogResult = DialogResult.OK;
            ok.Click += delegate { SaveIt(); };
            Controls.Add(ok);

            Button cancel = Ui.Btn("取消", 510, 448, 90, 32);
            cancel.DialogResult = DialogResult.Cancel;
            Controls.Add(cancel);
            CancelButton = cancel;

            SyncEnabled();
        }

        void SyncEnabled()
        {
            bool manual = cboMode.SelectedIndex == 1;
            txtIp.Enabled = manual;
            txtMask.Enabled = manual;
            txtGw.Enabled = manual;
        }

        void SaveIt()
        {
            if (txtName.Text.Trim().Length == 0) { MessageBox.Show(this, "请填写配置名称。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information); DialogResult = DialogResult.None; return; }
            ConfigItem n = new ConfigItem();
            n.Id = src.Id;
            n.Name = txtName.Text.Trim();
            n.Mode = cboMode.SelectedIndex == 0 ? "dhcp" : "static";
            n.Ip = txtIp.Text.Trim();
            n.Mask = txtMask.Text.Trim();
            n.Gateway = txtGw.Text.Trim();
            n.Dns = SplitList(txtDns.Text);
            n.SearchDomains = SplitList(txtSuffix.Text);
            if (n.Mode == "static")
            {
                if (!IpUtil.IsIPv4(n.Ip)) { MessageBox.Show(this, "IP 地址格式不正确。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning); DialogResult = DialogResult.None; return; }
                int? bits = IpUtil.MaskBits(n.Mask);
                if (bits == null) { MessageBox.Show(this, "子网掩码无法识别（可填 255.255.255.0 或 24）。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning); DialogResult = DialogResult.None; return; }
                if (n.Gateway.Length > 0 && !IpUtil.IsIPv4(n.Gateway)) { MessageBox.Show(this, "网关格式不正确。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning); DialogResult = DialogResult.None; return; }
            }
            foreach (string d in n.Dns)
                if (!IpUtil.IsIPv4(d)) { MessageBox.Show(this, "DNS 服务器格式不正确：" + d, "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning); DialogResult = DialogResult.None; return; }
            if (chkPac.Checked && cboPac.SelectedIndex > 0)
                n.PacId = Store.Pacs[cboPac.SelectedIndex - 1].Id;
            else n.PacId = "";
            n.PacEnabled = chkPac.Checked && cboPac.SelectedIndex > 0;
            Result = n;
        }

        public static List<string> SplitList(string text)
        {
            List<string> r = new List<string>();
            if (text == null) return r;
            foreach (string s in text.Split(new char[] { ',', '，', ';', '；', ' ' }))
            {
                string t = s.Trim();
                if (t.Length > 0) r.Add(t);
            }
            return r;
        }
    }

    public class PacManager : Form
    {
        ListView lv;

        public PacManager()
        {
            Text = "管理 PAC 配置文件";
            ClientSize = new Size(720, 420);
            StartPosition = FormStartPosition.CenterParent;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = false;
            Font = Ui.F9();

            lv = new ListView();
            lv.View = View.Details;
            lv.FullRowSelect = true;
            lv.GridLines = true;
            lv.HideSelection = false;
            lv.MultiSelect = false;
            lv.Location = new Point(16, 16);
            lv.Size = new Size(688, 320);
            lv.Columns.Add("名称", 200);
            lv.Columns.Add("地址", 460);
            Controls.Add(lv);

            Button add = Ui.Btn("新增", 16, 352, 90, 30);
            add.Click += delegate { Add(); };
            Controls.Add(add);

            Button edit = Ui.Btn("编辑", 114, 352, 90, 30);
            edit.Click += delegate { Edit(); };
            Controls.Add(edit);

            Button del = Ui.Btn("删除", 212, 352, 90, 30);
            del.Click += delegate { Del(); };
            Controls.Add(del);

            Button close = Ui.Btn("关闭", 610, 352, 90, 30);
            close.DialogResult = DialogResult.OK;
            Controls.Add(close);
            CancelButton = close;

            Fill();
        }

        void Fill()
        {
            lv.BeginUpdate();
            lv.Items.Clear();
            foreach (PacItem p in Store.Pacs)
            {
                ListViewItem it = new ListViewItem(p.Name);
                it.Tag = p;
                it.SubItems.Add(p.Url);
                lv.Items.Add(it);
            }
            lv.EndUpdate();
            if (lv.Items.Count > 0) lv.Items[0].Selected = true;
        }

        void Add()
        {
            PacItem p = new PacItem();
            p.Id = Store.NewId();
            p.Name = "PAC（" + (Store.Pacs.Count + 1) + "）";
            p.Url = "";
            using (PacEditor ed = new PacEditor(p))
            {
                if (ed.ShowDialog(this) != DialogResult.OK) return;
                Store.Pacs.Add(ed.Result);
                Store.Save();
                Fill();
            }
        }

        void Edit()
        {
            if (lv.SelectedItems.Count == 0) return;
            PacItem p = (PacItem)lv.SelectedItems[0].Tag;
            using (PacEditor ed = new PacEditor(p))
            {
                if (ed.ShowDialog(this) != DialogResult.OK) return;
                int at = Store.Pacs.IndexOf(p);
                if (at >= 0) Store.Pacs[at] = ed.Result;
                Store.Save();
                Fill();
            }
        }

        void Del()
        {
            if (lv.SelectedItems.Count == 0) return;
            PacItem p = (PacItem)lv.SelectedItems[0].Tag;
            if (MessageBox.Show(this, "确定删除「" + p.Name + "」吗？", "删除", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            Store.Pacs.Remove(p);
            Store.Save();
            Fill();
        }
    }

    public class PacEditor : Form
    {
        public PacItem Result;
        TextBox txtName, txtUrl;
        PacItem src;

        public PacEditor(PacItem p)
        {
            src = p;
            Text = "PAC 配置";
            ClientSize = new Size(560, 190);
            StartPosition = FormStartPosition.CenterParent;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = false;
            Font = Ui.F9();

            Controls.Add(Ui.Lbl("名称", 14, 20, 70, 20));
            txtName = Ui.Txt(p.Name, 100, 16, 430);
            Controls.Add(txtName);

            Controls.Add(Ui.Lbl("地址", 14, 66, 70, 20));
            txtUrl = Ui.Txt(p.Url, 100, 62, 430);
            Controls.Add(txtUrl);

            Button ok = Ui.Btn("保存", 330, 130, 90, 30);
            ok.DialogResult = DialogResult.OK;
            ok.Click += delegate
            {
                if (txtName.Text.Trim().Length == 0 || txtUrl.Text.Trim().Length == 0)
                {
                    MessageBox.Show(this, "名称和地址都要填写。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    DialogResult = DialogResult.None;
                    return;
                }
                PacItem n = new PacItem();
                n.Id = src.Id;
                n.Name = txtName.Text.Trim();
                n.Url = txtUrl.Text.Trim();
                Result = n;
            };
            Controls.Add(ok);

            Button cancel = Ui.Btn("取消", 430, 130, 90, 30);
            cancel.DialogResult = DialogResult.Cancel;
            Controls.Add(cancel);
            CancelButton = cancel;
        }
    }
}
