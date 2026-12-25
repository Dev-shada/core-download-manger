# Core Download Manager - Modern Frameless Native Windows App
# Copyright (c) 2026 Q_E7. All Rights Reserved. (Discord: Q_E7)

$ErrorActionPreference = "Stop"

Get-Process -Name "CoreDownloadManager" -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Milliseconds 350

$InstallDir = Join-Path $env:LOCALAPPDATA "CoreDownloadManager"
$DesktopDir = [Environment]::GetFolderPath("Desktop")
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

$cscCandidates = @(
    (Join-Path $env:SystemRoot "Microsoft.NET\Framework64\v4.0.30319\csc.exe"),
    (Join-Path $env:SystemRoot "Microsoft.NET\Framework\v4.0.30319\csc.exe")
)
$csc = $cscCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $csc) {
    Write-Host "[ERROR] Built-in .NET Framework 4.x csc.exe not found." -ForegroundColor Red
    exit 1
}

$csFile  = Join-Path $InstallDir "CoreDMNative.cs"
$exeFile = Join-Path $InstallDir "CoreDownloadManager.exe"
$deskExe = Join-Path $DesktopDir "CoreDownloadManager.exe"

Write-Host "Building Modern Frameless Core Download Manager (Q_E7)..." -ForegroundColor Cyan

$code = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Net;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

public class CoreTheme
{
    public string Name;
    public Color Bg;
    public Color Side;
    public Color Panel;
    public Color Border;
    public Color Text;
    public Color Muted;
    public Color Accent;

    public CoreTheme(string name, string bg, string side, string panel, string border, string text, string muted, string accent)
    {
        Name = name;
        Bg = ColorTranslator.FromHtml(bg);
        Side = ColorTranslator.FromHtml(side);
        Panel = ColorTranslator.FromHtml(panel);
        Border = ColorTranslator.FromHtml(border);
        Text = ColorTranslator.FromHtml(text);
        Muted = ColorTranslator.FromHtml(muted);
        Accent = ColorTranslator.FromHtml(accent);
    }
}

public class CoreMirror
{
    public string Url;
    public long PingMs;
    public bool Active;
}

public class CoreItem
{
    public int Id;
    public string Name;
    public string Url;
    public string Category;
    public string SaveDir;
    public string SavePath;
    public string Status;
    public string Error;
    public long TotalBytes;
    public long DownloadedBytes;
    public double SpeedBps;
    public int Threads;
    public bool SupportsRange;
    public List<CoreMirror> Mirrors = new List<CoreMirror>();
    public long[] SegDone;
    public long[] SegTotal;
    public long[] SegStart;
    public long[] SegEnd;
    public CancellationTokenSource Cts;
    public long LastSampleBytes;
    public DateTime LastSampleTime;
}

public class ModernListPanel : Panel
{
    public List<CoreItem> DisplayItems = new List<CoreItem>();
    public int SelectedId = -1;
    public int HoverId = -1;
    public CoreTheme Theme;
    public event Action<CoreItem, MouseEventArgs> ItemRightClick;
    public event Action<MouseEventArgs> EmptyRightClick;
    public event Action<CoreItem> ItemDoubleClick;

    private const int RowH = 66;
    private const int RowGap = 6;
    private const int Pad = 10;

    public ModernListPanel()
    {
        DoubleBuffered = true;
        AutoScroll = true;
        ResizeRedraw = true;
    }

    public void UpdateScrollSize()
    {
        int totalH = Pad * 2 + DisplayItems.Count * (RowH + RowGap);
        AutoScrollMinSize = new Size(0, Math.Max(0, totalH));
        Invalidate();
    }

    private Rectangle RowRect(int index)
    {
        int y = Pad + index * (RowH + RowGap) + AutoScrollPosition.Y;
        return new Rectangle(Pad, y, Math.Max(200, ClientSize.Width - Pad * 2), RowH);
    }

    private int HitTestIndex(Point pt)
    {
        for (int i = 0; i < DisplayItems.Count; i++)
        {
            if (RowRect(i).Contains(pt)) return i;
        }
        return -1;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        int idx = HitTestIndex(e.Location);
        int hid = idx >= 0 ? DisplayItems[idx].Id : -1;
        if (hid != HoverId) { HoverId = hid; Invalidate(); }
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        if (HoverId != -1) { HoverId = -1; Invalidate(); }
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        int idx = HitTestIndex(e.Location);
        if (idx >= 0)
        {
            SelectedId = DisplayItems[idx].Id;
            Invalidate();
            if (e.Button == MouseButtons.Right && ItemRightClick != null)
                ItemRightClick(DisplayItems[idx], e);
        }
        else
        {
            if (e.Button == MouseButtons.Right && EmptyRightClick != null)
                EmptyRightClick(e);
        }
    }

    protected override void OnMouseDoubleClick(MouseEventArgs e)
    {
        base.OnMouseDoubleClick(e);
        int idx = HitTestIndex(e.Location);
        if (idx >= 0 && ItemDoubleClick != null)
            ItemDoubleClick(DisplayItems[idx]);
    }

    private static GraphicsPath RoundRect(Rectangle r, int rad)
    {
        GraphicsPath p = new GraphicsPath();
        int d = rad * 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    private static string ExtTag(string name)
    {
        string ext = "";
        try { ext = Path.GetExtension(name ?? "").TrimStart('.').ToUpperInvariant(); } catch { }
        if (ext.Length == 0) return "FILE";
        return ext.Length > 4 ? ext.Substring(0, 4) : ext;
    }

    private static string FmtB(long b)
    {
        if (b <= 0) return "0 B";
        string[] u = new string[] { "B", "KB", "MB", "GB", "TB" };
        double d = b; int i = 0;
        while (d >= 1024 && i < u.Length - 1) { d /= 1024; i++; }
        return d.ToString(i == 0 ? "0" : "0.0") + " " + u[i];
    }

    private static string FmtEta(long rem, double bps)
    {
        if (bps < 1 || rem <= 0) return "-";
        long s = (long)Math.Round(rem / bps);
        if (s < 60) return s + "s";
        long m = s / 60;
        if (m < 60) return m + "m " + (s % 60) + "s";
        return (m / 60) + "h " + (m % 60) + "m";
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        if (Theme == null) return;
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.CompositingQuality = CompositingQuality.HighQuality;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;

        using (SolidBrush bgb = new SolidBrush(Theme.Bg))
            g.FillRectangle(bgb, ClientRectangle);

        if (DisplayItems.Count == 0)
        {
            using (Font fTitle = new Font("Segoe UI", 12f, FontStyle.Bold))
            using (Font fSub = new Font("Segoe UI", 9.2f))
            using (SolidBrush bT = new SolidBrush(Theme.Text))
            using (SolidBrush bM = new SolidBrush(Theme.Muted))
            {
                StringFormat sf = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
                g.DrawString("No downloads yet", fTitle, bT, new Rectangle(0, ClientSize.Height / 2 - 22, ClientSize.Width, 28), sf);
                g.DrawString("Click + Add URL or right-click here to paste a link", fSub, bM, new Rectangle(0, ClientSize.Height / 2 + 8, ClientSize.Width, 24), sf);
            }
            return;
        }

        using (Font fName = new Font("Segoe UI", 9.8f, FontStyle.Bold))
        using (Font fMeta = new Font("Segoe UI", 8.5f))
        using (Font fMono = new Font("Consolas", 9f, FontStyle.Bold))
        using (Font fExt = new Font("Segoe UI", 7.8f, FontStyle.Bold))
        using (SolidBrush bText = new SolidBrush(Theme.Text))
        using (SolidBrush bMuted = new SolidBrush(Theme.Muted))
        using (SolidBrush bAccent = new SolidBrush(Theme.Accent))
        using (SolidBrush bDone = new SolidBrush(Color.FromArgb(16, 185, 129)))
        using (SolidBrush bWarn = new SolidBrush(Color.FromArgb(245, 158, 11)))
        using (SolidBrush bErr = new SolidBrush(Color.FromArgb(239, 68, 68)))
        {
            for (int i = 0; i < DisplayItems.Count; i++)
            {
                CoreItem it = DisplayItems[i];
                Rectangle r = RowRect(i);
                if (r.Bottom < 0 || r.Top > ClientSize.Height) continue;

                bool sel = (it.Id == SelectedId);
                bool hov = (it.Id == HoverId);

                Color cardCol = Theme.Panel;
                if (sel) cardCol = ControlPaint.Light(Theme.Panel, 0.14f);
                else if (hov) cardCol = ControlPaint.Light(Theme.Panel, 0.06f);

                using (GraphicsPath gp = RoundRect(r, 8))
                using (SolidBrush cb = new SolidBrush(cardCol))
                using (Pen cp = new Pen(sel ? Theme.Accent : Theme.Border, sel ? 1.5f : 1f))
                {
                    g.FillPath(cb, gp);
                    g.DrawPath(cp, gp);
                }

                // File extension pill
                Rectangle badge = new Rectangle(r.X + 12, r.Y + 14, 42, 38);
                using (GraphicsPath bp = RoundRect(badge, 7))
                using (SolidBrush bb = new SolidBrush(Color.FromArgb(36, Theme.Accent)))
                using (Pen bpen = new Pen(Color.FromArgb(110, Theme.Accent), 1f))
                {
                    g.FillPath(bb, bp);
                    g.DrawPath(bpen, bp);
                }
                StringFormat sfC = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
                g.DrawString(ExtTag(it.Name), fExt, bAccent, badge, sfC);

                long dl = Interlocked.Read(ref it.DownloadedBytes);
                double pct = it.TotalBytes > 0 ? Math.Min(100.0, (dl * 100.0) / it.TotalBytes) : (it.Status == "completed" ? 100.0 : 0.0);

                // Filename & subtitle
                int leftX = r.X + 66;
                int rightStatsW = 240;
                int barAreaW = Math.Max(120, r.Width - 66 - rightStatsW - 18);

                StringFormat sfEll = new StringFormat { Trimming = StringTrimming.EllipsisCharacter, FormatFlags = StringFormatFlags.NoWrap };
                g.DrawString(it.Name ?? "download", fName, bText, new Rectangle(leftX, r.Y + 9, barAreaW, 22), sfEll);

                string sub = FmtB(dl) + " / " + (it.TotalBytes > 0 ? FmtB(it.TotalBytes) : "?") + "   |   " + it.Threads + "T   |   " + it.Status.ToUpperInvariant();
                if (!string.IsNullOrEmpty(it.Error) && it.Status == "retrying") sub += " (" + it.Error + ")";
                g.DrawString(sub, fMeta, bMuted, new Rectangle(leftX, r.Y + 29, barAreaW, 16), sfEll);

                // Smooth progress bar
                Rectangle track = new Rectangle(leftX, r.Y + 49, barAreaW, 7);
                using (GraphicsPath tp = RoundRect(track, 3))
                using (SolidBrush tb = new SolidBrush(Theme.Bg))
                    g.FillPath(tb, tp);

                int fillW = (int)Math.Round(track.Width * (pct / 100.0));
                if (fillW > 3)
                {
                    Rectangle fill = new Rectangle(track.X, track.Y, fillW, track.Height);
                    SolidBrush stBrush = it.Status == "completed" ? bDone : it.Status == "paused" ? bWarn : it.Status == "error" ? bErr : it.Status == "retrying" ? bWarn : bAccent;
                    using (GraphicsPath fp = RoundRect(fill, 3))
                        g.FillPath(stBrush, fp);
                }

                // Right stats
                int sx = r.Right - rightStatsW - 10;
                StringFormat sfR = new StringFormat { Alignment = StringAlignment.Far, LineAlignment = StringAlignment.Center };
                string spdText = it.Status == "downloading" ? ((it.SpeedBps / 1048576.0).ToString("0.00") + " MB/s") : (it.Status == "retrying" ? "Retrying" : it.Status.ToUpperInvariant());
                SolidBrush spdCol = it.Status == "downloading" ? bAccent : it.Status == "completed" ? bDone : it.Status == "retrying" ? bWarn : it.Status == "error" ? bErr : bMuted;
                g.DrawString(spdText, fMono, spdCol, new Rectangle(sx, r.Y + 12, rightStatsW, 20), sfR);

                string metaRight = pct.ToString("0.0") + "%   |   ETA: " + (it.Status == "downloading" ? FmtEta(it.TotalBytes - dl, it.SpeedBps) : "-");
                g.DrawString(metaRight, fMeta, bMuted, new Rectangle(sx, r.Y + 34, rightStatsW, 18), sfR);
            }
        }
    }
}

public class ModernMenuColors : ProfessionalColorTable
{
    private readonly CoreTheme T;
    public ModernMenuColors(CoreTheme t) { T = t; }
    public override Color MenuItemSelected { get { return Color.FromArgb(40, T.Accent); } }
    public override Color MenuItemBorder { get { return T.Accent; } }
    public override Color MenuBorder { get { return T.Border; } }
    public override Color ToolStripDropDownBackground { get { return T.Panel; } }
    public override Color ImageMarginGradientBegin { get { return T.Panel; } }
    public override Color ImageMarginGradientMiddle { get { return T.Panel; } }
    public override Color ImageMarginGradientEnd { get { return T.Panel; } }
    public override Color SeparatorDark { get { return T.Border; } }
    public override Color SeparatorLight { get { return T.Panel; } }
}

public class ModernMenuRenderer : ToolStripProfessionalRenderer
{
    private readonly CoreTheme T;
    public ModernMenuRenderer(CoreTheme t) : base(new ModernMenuColors(t)) { T = t; }
    protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
    {
        e.TextColor = T.Text;
        base.OnRenderItemText(e);
    }
    protected override void OnRenderItemCheck(ToolStripItemImageRenderEventArgs e)
    {
        using (SolidBrush b = new SolidBrush(T.Accent))
            e.Graphics.FillEllipse(b, e.ImageRectangle.X + 4, e.ImageRectangle.Y + 4, 8, 8);
    }
}

public static class ModernChrome
{
    [DllImport("user32.dll")] public static extern bool ReleaseCapture();
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, int msg, int wParam, int lParam);
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);

    public static void ApplyDwm(IntPtr hwnd, CoreTheme t)
    {
        try
        {
            int pref = 2; // DWMWCP_ROUND
            DwmSetWindowAttribute(hwnd, 33, ref pref, sizeof(int));
            int isDark = (t.Bg.R + t.Bg.G + t.Bg.B) < 380 ? 1 : 0;
            DwmSetWindowAttribute(hwnd, 20, ref isDark, sizeof(int));
        }
        catch { }
    }

    public static Panel MakeDialogHeader(Form f, CoreTheme t, string title, out Control closeBtn)
    {
        Panel hdr = new Panel { Dock = DockStyle.Top, Height = 42, BackColor = t.Side };
        Label lbl = new Label { Text = title, Left = 16, Top = 11, AutoSize = true, ForeColor = t.Text, Font = new Font("Segoe UI", 10.5f, FontStyle.Bold) };
        CaptionButton bx = new CaptionButton("close") { BackColor = t.Side, IconColor = t.Muted };
        bx.Click += delegate { f.DialogResult = DialogResult.Cancel; f.Close(); };
        MouseEventHandler drag = delegate(object s, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left) { ReleaseCapture(); SendMessage(f.Handle, 0xA1, 0x2, 0); }
        };
        hdr.MouseDown += drag;
        lbl.MouseDown += drag;
        hdr.Controls.Add(lbl);
        hdr.Controls.Add(bx);
        closeBtn = bx;
        return hdr;
    }

    public static GraphicsPath RoundRect(Rectangle r, int rad)
    {
        GraphicsPath gp = new GraphicsPath();
        int d = Math.Max(2, rad * 2);
        if (d > r.Width) d = r.Width;
        if (d > r.Height) d = r.Height;
        gp.AddArc(r.X, r.Y, d, d, 180, 90);
        gp.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        gp.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        gp.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        gp.CloseFigure();
        return gp;
    }

    public static Button MakeFlatBtn(string text, int left, int top, int width, int height, Color bg, Color fg, Color border)
    {
        Button b = new Button { Text = text, Left = left, Top = top, Width = width, Height = height, FlatStyle = FlatStyle.Flat, BackColor = bg, ForeColor = fg, Font = new Font("Segoe UI", 9f, FontStyle.Bold), Cursor = Cursors.Hand };
        if (border == Color.Transparent) b.FlatAppearance.BorderSize = 0;
        else { b.FlatAppearance.BorderSize = 1; b.FlatAppearance.BorderColor = border; }
        return b;
    }
}


public class CaptionButton : Panel
{
    public string Kind; // "min", "max", "close"
    public Color HoverBg = Color.FromArgb(40, 255, 255, 255);
    public Color IconColor = Color.LightGray;
    private bool isHover;

    public CaptionButton(string kind)
    {
        Kind = kind;
        Width = 46;
        Dock = DockStyle.Right;
        Cursor = Cursors.Hand;
        DoubleBuffered = true;
        MouseEnter += delegate { isHover = true; Invalidate(); };
        MouseLeave += delegate { isHover = false; Invalidate(); };
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        if (isHover)
        {
            using (SolidBrush hb = new SolidBrush(Kind == "close" ? Color.FromArgb(220, 48, 56) : HoverBg))
                g.FillRectangle(hb, 0, 0, Width, Height);
        }
        Color col = (isHover && Kind == "close") ? Color.White : IconColor;
        int cx = Width / 2;
        int cy = Height / 2;
        using (Pen p = new Pen(col, 1.35f))
        {
            p.StartCap = LineCap.Round;
            p.EndCap = LineCap.Round;
            if (Kind == "min")
            {
                g.DrawLine(p, cx - 5, cy + 1, cx + 5, cy + 1);
            }
            else if (Kind == "max")
            {
                g.SmoothingMode = SmoothingMode.None;
                g.DrawRectangle(p, cx - 5, cy - 5, 9, 9);
            }
            else
            {
                g.DrawLine(p, cx - 5, cy - 5, cx + 5, cy + 5);
                g.DrawLine(p, cx + 5, cy - 5, cx - 5, cy + 5);
            }
        }
    }
}

public class InfoDialog : Form
{
    public InfoDialog(CoreTheme t, string title, string content)
    {
        Text = title;
        FormBorderStyle = FormBorderStyle.None;
        Size = new Size(560, 420);
        StartPosition = FormStartPosition.CenterParent;
        BackColor = t.Panel;
        ForeColor = t.Text;
        Font = new Font("Segoe UI", 9.2f);
        DoubleBuffered = true;

        Control bx;
        Panel hdr = ModernChrome.MakeDialogHeader(this, t, title, out bx);

        TextBox txt = new TextBox
        {
            Left = 18, Top = 58, Width = 524, Height = 296,
            Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical,
            BackColor = t.Bg, ForeColor = t.Text, BorderStyle = BorderStyle.FixedSingle,
            Font = new Font("Consolas", 9f), Text = content
        };

        Panel footer = new Panel { Dock = DockStyle.Bottom, Height = 52, BackColor = t.Side };
        Button btnOk = ModernChrome.MakeFlatBtn("Close", 440, 10, 100, 32, t.Accent, Color.White, Color.Transparent);
        btnOk.Click += delegate { Close(); };
        footer.Controls.Add(btnOk);

        Controls.AddRange(new Control[] { txt, hdr, footer });
        Paint += delegate(object s, PaintEventArgs e)
        {
            using (Pen p = new Pen(t.Border, 1))
                e.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        };
        Load += delegate { ModernChrome.ApplyDwm(Handle, t); };
        AcceptButton = btnOk; CancelButton = btnOk;
    }
}

public class ThemeCard : Panel
{
    public int PresetIdx;
    public CoreTheme Preset;
    public bool IsSelected;
    private readonly CoreTheme Host;
    private bool IsHover;

    public ThemeCard(int idx, CoreTheme preset, CoreTheme host, bool selected)
    {
        PresetIdx = idx;
        Preset = preset;
        Host = host;
        IsSelected = selected;
        Size = new Size(166, 56);
        Margin = new Padding(5);
        Cursor = Cursors.Hand;
        DoubleBuffered = true;
        MouseEnter += delegate { IsHover = true; Invalidate(); };
        MouseLeave += delegate { IsHover = false; Invalidate(); };
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
        Rectangle r = new Rectangle(1, 1, Width - 3, Height - 3);
        using (GraphicsPath gp = ModernChrome.RoundRect(r, 8))
        {
            using (SolidBrush bg = new SolidBrush(Preset.Panel))
                g.FillPath(bg, gp);
            Color bCol = IsSelected ? Host.Accent : (IsHover ? Preset.Accent : Host.Border);
            using (Pen pen = new Pen(bCol, IsSelected ? 2f : 1f))
                g.DrawPath(pen, gp);
        }

        // 3 mini swatch circles
        using (SolidBrush b1 = new SolidBrush(Preset.Bg)) g.FillEllipse(b1, 12, 12, 14, 14);
        using (SolidBrush b2 = new SolidBrush(Preset.Side)) g.FillEllipse(b2, 29, 12, 14, 14);
        using (SolidBrush b3 = new SolidBrush(Preset.Accent)) g.FillEllipse(b3, 46, 12, 14, 14);
        using (Pen sp = new Pen(Color.FromArgb(80, Color.White), 1f))
        {
            g.DrawEllipse(sp, 12, 12, 14, 14);
            g.DrawEllipse(sp, 46, 12, 14, 14);
        }

        using (Font f = new Font("Segoe UI", 8.6f, IsSelected ? FontStyle.Bold : FontStyle.Regular))
        using (SolidBrush tb = new SolidBrush(Preset.Text))
        {
            StringFormat sf = new StringFormat { Trimming = StringTrimming.EllipsisCharacter, FormatFlags = StringFormatFlags.NoWrap };
            g.DrawString((PresetIdx + 1) + ". " + Preset.Name, f, tb, new Rectangle(11, 31, Width - 22, 18), sf);
        }
    }
}

public class ThemeDialog : Form
{
    public bool UseCustomHex { get; private set; }
    public string BaseMode { get; private set; }
    public string CustomHex { get; private set; }
    public int PresetIndex { get; private set; }

    private bool isLight;
    private Button btnDarkMode, btnLightMode;
    private TextBox txtHex;
    private Panel swatch;
    private FlowLayoutPanel grid;
    private readonly List<ThemeCard> cards = new List<ThemeCard>();
    private int selectedIdx;

    public ThemeDialog(CoreTheme[] presets, int curIdx, bool useCustom, string baseMode, string customHex, Action<bool, string, string, int> onPreview)
    {
        CoreTheme host = presets[Math.Min(presets.Length - 1, Math.Max(0, curIdx))];
        if (useCustom)
        {
            string hx = string.IsNullOrEmpty(customHex) ? "#3b82f6" : customHex;
            try { ColorTranslator.FromHtml(hx); } catch { hx = "#3b82f6"; }
            host = (baseMode == "light")
                ? new CoreTheme("Custom Light", "#f3f6fa", "#e9eff6", "#ffffff", "#d0d7de", "#111827", "#4b5c74", hx)
                : new CoreTheme("Custom Dark", "#0d1117", "#121720", "#161d28", "#273244", "#e6edf6", "#8ea0b8", hx);
        }

        isLight = (baseMode == "light");
        selectedIdx = Math.Min(presets.Length - 1, Math.Max(0, curIdx));

        Text = "Appearance & Themes";
        FormBorderStyle = FormBorderStyle.None;
        Size = new Size(588, 520);
        StartPosition = FormStartPosition.CenterParent;
        BackColor = host.Bg;
        ForeColor = host.Text;
        Font = new Font("Segoe UI", 9f);
        DoubleBuffered = true;

        Control bx;
        Panel hdr = ModernChrome.MakeDialogHeader(this, host, "Appearance & Themes  (60 Presets + Custom Hex)", out bx);

        // Top custom hex card
        Panel customCard = new Panel { Left = 16, Top = 56, Width = 556, Height = 72, BackColor = host.Panel };
        customCard.Paint += delegate(object s, PaintEventArgs e)
        {
            using (Pen p = new Pen(host.Border, 1)) e.Graphics.DrawRectangle(p, 0, 0, customCard.Width - 1, customCard.Height - 1);
        };
        Label lBase = new Label { Text = "Custom Theme (Base Mode + Hex Accent)", Left = 14, Top = 9, Width = 340, ForeColor = host.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };

        btnDarkMode = ModernChrome.MakeFlatBtn("Dark", 14, 32, 68, 28, !isLight ? host.Accent : host.Side, !isLight ? Color.White : host.Muted, !isLight ? Color.Transparent : host.Border);
        btnLightMode = ModernChrome.MakeFlatBtn("Light", 88, 32, 68, 28, isLight ? host.Accent : host.Side, isLight ? Color.White : host.Muted, isLight ? Color.Transparent : host.Border);
        btnDarkMode.Click += delegate { isLight = false; UpdateModeButtons(host); };
        btnLightMode.Click += delegate { isLight = true; UpdateModeButtons(host); };

        Label lHex = new Label { Text = "Hex:", Left = 176, Top = 38, Width = 32, ForeColor = host.Muted };
        txtHex = new TextBox { Left = 210, Top = 35, Width = 92, Text = string.IsNullOrEmpty(customHex) ? "#3b82f6" : customHex, BackColor = host.Bg, ForeColor = host.Text, BorderStyle = BorderStyle.FixedSingle, Font = new Font("Consolas", 9.5f) };
        swatch = new Panel { Left = 310, Top = 35, Width = 26, Height = 24, BorderStyle = BorderStyle.FixedSingle };
        TryUpdateSwatch();
        txtHex.TextChanged += delegate { TryUpdateSwatch(); };

        Button btnPick = ModernChrome.MakeFlatBtn("Pick", 344, 32, 68, 28, host.Side, host.Text, host.Border);
        btnPick.Click += delegate
        {
            using (ColorDialog cd = new ColorDialog())
            {
                try { cd.Color = ColorTranslator.FromHtml(txtHex.Text.Trim()); } catch { }
                if (cd.ShowDialog() == DialogResult.OK)
                    txtHex.Text = "#" + cd.Color.R.ToString("x2") + cd.Color.G.ToString("x2") + cd.Color.B.ToString("x2");
            }
        };
        Button btnApplyCustom = ModernChrome.MakeFlatBtn("Apply Hex", 420, 32, 122, 28, host.Accent, Color.White, Color.Transparent);
        btnApplyCustom.Click += delegate
        {
            try
            {
                ColorTranslator.FromHtml(txtHex.Text.Trim());
                UseCustomHex = true; BaseMode = isLight ? "light" : "dark";
                CustomHex = txtHex.Text.Trim(); PresetIndex = selectedIdx;
                if (onPreview != null) onPreview(UseCustomHex, BaseMode, CustomHex, PresetIndex);
            }
            catch { MessageBox.Show("Enter a valid hex code like #3b82f6.", "Theme", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        };
        customCard.Controls.AddRange(new Control[] { lBase, btnDarkMode, btnLightMode, lHex, txtHex, swatch, btnPick, btnApplyCustom });

        Label lPre = new Label { Text = "Premade Themes (" + presets.Length + ")  -  Click to select, double-click to apply", Left = 18, Top = 138, Width = 480, ForeColor = host.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };

        grid = new FlowLayoutPanel { Left = 16, Top = 160, Width = 556, Height = 292, AutoScroll = true, BackColor = host.Bg, Padding = new Padding(4) };
        for (int i = 0; i < presets.Length; i++)
        {
            int idx = i;
            ThemeCard card = new ThemeCard(idx, presets[i], host, idx == selectedIdx);
            card.Click += delegate
            {
                selectedIdx = idx;
                for (int k = 0; k < cards.Count; k++) { cards[k].IsSelected = (k == selectedIdx); cards[k].Invalidate(); }
            };
            card.DoubleClick += delegate
            {
                selectedIdx = idx; UseCustomHex = false; PresetIndex = idx;
                BaseMode = isLight ? "light" : "dark"; CustomHex = txtHex.Text.Trim();
                if (onPreview != null) onPreview(false, BaseMode, CustomHex, selectedIdx);
            };
            cards.Add(card);
            grid.Controls.Add(card);
        }

        UseCustomHex = useCustom;
        BaseMode = isLight ? "light" : "dark";
        CustomHex = string.IsNullOrEmpty(customHex) ? "#3b82f6" : customHex;
        PresetIndex = selectedIdx;

        Panel footer = new Panel { Dock = DockStyle.Bottom, Height = 54, BackColor = host.Side };
        Button btnCancel = ModernChrome.MakeFlatBtn("Cancel", 278, 11, 88, 32, host.Panel, host.Text, host.Border);
        btnCancel.DialogResult = DialogResult.Cancel;
        Button btnApply = ModernChrome.MakeFlatBtn("Apply", 374, 11, 92, 32, host.Panel, host.Text, host.Accent);
        btnApply.Click += delegate
        {
            UseCustomHex = false; PresetIndex = selectedIdx;
            BaseMode = isLight ? "light" : "dark"; CustomHex = txtHex.Text.Trim();
            if (onPreview != null) onPreview(false, BaseMode, CustomHex, selectedIdx);
        };
        Button btnSave = ModernChrome.MakeFlatBtn("Save", 474, 11, 98, 32, host.Accent, Color.White, Color.Transparent);
        btnSave.Click += delegate
        {
            DialogResult = DialogResult.OK; Close();
        };
        footer.Controls.AddRange(new Control[] { btnCancel, btnApply, btnSave });

        Controls.AddRange(new Control[] { customCard, lPre, grid, hdr, footer });
        Paint += delegate(object s, PaintEventArgs e)
        {
            using (Pen p = new Pen(host.Border, 1))
                e.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        };
        Load += delegate { ModernChrome.ApplyDwm(Handle, host); };
        CancelButton = btnCancel;
    }

    private void UpdateModeButtons(CoreTheme host)
    {
        btnDarkMode.BackColor = !isLight ? host.Accent : host.Side;
        btnDarkMode.ForeColor = !isLight ? Color.White : host.Muted;
        btnLightMode.BackColor = isLight ? host.Accent : host.Side;
        btnLightMode.ForeColor = isLight ? Color.White : host.Muted;
    }

    private void TryUpdateSwatch() { try { swatch.BackColor = ColorTranslator.FromHtml(txtHex.Text.Trim()); } catch { } }
}

public class SettingsDialog : Form
{
    public string SaveDirValue { get; private set; }
    public string LangValue { get; private set; }
    public int ThreadsValue { get; private set; }
    public int BufferKbValue { get; private set; }
    public int MaxRetriesValue { get; private set; }
    public bool StartWinValue { get; private set; }
    public bool MinToTrayValue { get; private set; }
    public bool WatchClipValue { get; private set; }
    public bool UninstallRequested { get; private set; }
    public bool DeleteDownloadsOnUninstall { get; private set; }

    private Panel[] pages;
    private Button[] navBtns;
    private readonly CoreTheme T;

    public SettingsDialog(CoreTheme t, string saveDir, string lang, int threads, int bufferKb, int retries, bool startWin, bool minToTray, bool watchClip, Action openThemesAction)
    {
        T = t;
        Text = "Settings - Core Download Manager";
        FormBorderStyle = FormBorderStyle.None;
        Size = new Size(640, 448);
        StartPosition = FormStartPosition.CenterParent;
        BackColor = t.Bg;
        ForeColor = t.Text;
        Font = new Font("Segoe UI", 9.2f);
        DoubleBuffered = true;

        Control bx;
        Panel hdr = ModernChrome.MakeDialogHeader(this, t, "Settings  -  Core Download Manager", out bx);

        Panel nav = new Panel { Left = 0, Top = 42, Width = 166, Height = 352, BackColor = t.Side };
        Panel contentHost = new Panel { Left = 166, Top = 42, Width = 474, Height = 352, BackColor = t.Bg };

        // Page 0: General
        Panel pGen = new Panel { Dock = DockStyle.Fill, BackColor = t.Bg, Padding = new Padding(22) };
        Label lGenTitle = new Label { Text = "General", Left = 22, Top = 18, AutoSize = true, ForeColor = t.Text, Font = new Font("Segoe UI", 12.5f, FontStyle.Bold) };
        Label lDir = new Label { Text = "Default Download Folder", Left = 22, Top = 56, Width = 400, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        TextBox txtDir = new TextBox { Left = 22, Top = 78, Width = 338, Text = saveDir, BackColor = t.Panel, ForeColor = t.Text, BorderStyle = BorderStyle.FixedSingle, Font = new Font("Segoe UI", 9.5f) };
        Button btnBrowse = ModernChrome.MakeFlatBtn("Browse", 368, 76, 80, 28, t.Panel, t.Text, t.Border);
        btnBrowse.Click += delegate { using (FolderBrowserDialog fbd = new FolderBrowserDialog { SelectedPath = txtDir.Text }) { if (fbd.ShowDialog() == DialogResult.OK) txtDir.Text = fbd.SelectedPath; } };

        Label lLang = new Label { Text = "Language", Left = 22, Top = 122, Width = 140, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        ComboBox cmbL = new ComboBox { Left = 22, Top = 144, Width = 220, DropDownStyle = ComboBoxStyle.DropDownList, BackColor = t.Panel, ForeColor = t.Text, FlatStyle = FlatStyle.Flat };
        cmbL.Items.AddRange(new object[] { "English", "Arabic", "Kurdish Sorani", "Kurdish Kurmanji" });
        cmbL.SelectedIndex = (lang == "ar" ? 1 : lang == "ckb" ? 2 : lang == "kmr" ? 3 : 0);

        CheckBox cbWin = new CheckBox { Text = "Run in background on Windows startup", Left = 22, Top = 196, Width = 420, Checked = startWin, ForeColor = t.Text };
        CheckBox cbTray = new CheckBox { Text = "Minimize to system tray when closing window", Left = 22, Top = 230, Width = 420, Checked = minToTray, ForeColor = t.Text };
        CheckBox cbClip = new CheckBox { Text = "Monitor clipboard for download links", Left = 22, Top = 264, Width = 420, Checked = watchClip, ForeColor = t.Text };
        pGen.Controls.AddRange(new Control[] { lGenTitle, lDir, txtDir, btnBrowse, lLang, cmbL, cbWin, cbTray, cbClip });

        // Page 1: Speed & Engine
        Panel pEng = new Panel { Dock = DockStyle.Fill, BackColor = t.Bg, Visible = false };
        Label lEngTitle = new Label { Text = "Speed & Engine", Left = 22, Top = 18, AutoSize = true, ForeColor = t.Text, Font = new Font("Segoe UI", 12.5f, FontStyle.Bold) };
        Label lTh = new Label { Text = "Default Threads per Download (1-64, recommended 8)", Left = 22, Top = 60, Width = 420, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        NumericUpDown numTh = new NumericUpDown { Left = 22, Top = 82, Width = 140, Minimum = 1, Maximum = 64, Value = Math.Min(64, Math.Max(1, threads)), BackColor = t.Panel, ForeColor = t.Text, BorderStyle = BorderStyle.FixedSingle };
        Label lBuf = new Label { Text = "Socket / File Buffer Size", Left = 22, Top = 128, Width = 280, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        ComboBox cmbBuf = new ComboBox { Left = 22, Top = 150, Width = 200, DropDownStyle = ComboBoxStyle.DropDownList, BackColor = t.Panel, ForeColor = t.Text, FlatStyle = FlatStyle.Flat };
        cmbBuf.Items.AddRange(new object[] { "256 KB", "512 KB", "1024 KB (1 MB)", "2048 KB (2 MB)" });
        cmbBuf.SelectedIndex = (bufferKb <= 256 ? 0 : bufferKb <= 512 ? 1 : bufferKb <= 1024 ? 2 : 3);
        NumericUpDown numRet = new NumericUpDown { Left = 22, Top = 260, Width = 100, Minimum = 0, Maximum = 10, Value = Math.Min(10, Math.Max(0, retries)), Visible = false };

        Panel retryCard = new Panel { Left = 22, Top = 204, Width = 426, Height = 64, BackColor = t.Panel };
        retryCard.Paint += delegate(object s, PaintEventArgs e)
        {
            using (Pen p = new Pen(t.Accent, 1)) e.Graphics.DrawRectangle(p, 0, 0, retryCard.Width - 1, retryCard.Height - 1);
        };
        Label lRet1 = new Label { Text = "Auto-Retry on Lost Internet: ALWAYS ON", Left = 14, Top = 12, Width = 380, ForeColor = t.Accent, Font = new Font("Segoe UI", 9.5f, FontStyle.Bold) };
        Label lRet2 = new Label { Text = "Retries indefinitely every 3 seconds and resumes from exact byte offset.", Left = 14, Top = 36, Width = 396, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.4f) };
        retryCard.Controls.AddRange(new Control[] { lRet1, lRet2 });
        pEng.Controls.AddRange(new Control[] { lEngTitle, lTh, numTh, lBuf, cmbBuf, retryCard, numRet });

        // Page 2: Appearance
        Panel pApp = new Panel { Dock = DockStyle.Fill, BackColor = t.Bg, Visible = false };
        Label lAppTitle = new Label { Text = "Appearance", Left = 22, Top = 18, AutoSize = true, ForeColor = t.Text, Font = new Font("Segoe UI", 12.5f, FontStyle.Bold) };
        Panel prevCard = new Panel { Left = 22, Top = 64, Width = 426, Height = 100, BackColor = t.Panel };
        prevCard.Paint += delegate(object s, PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            using (Pen p = new Pen(t.Border, 1)) g.DrawRectangle(p, 0, 0, prevCard.Width - 1, prevCard.Height - 1);
            using (SolidBrush b1 = new SolidBrush(t.Bg)) g.FillEllipse(b1, 18, 22, 24, 24);
            using (SolidBrush b2 = new SolidBrush(t.Side)) g.FillEllipse(b2, 50, 22, 24, 24);
            using (SolidBrush b3 = new SolidBrush(t.Accent)) g.FillEllipse(b3, 82, 22, 24, 24);
            using (Font f = new Font("Segoe UI", 10f, FontStyle.Bold))
            using (SolidBrush tb = new SolidBrush(t.Text)) g.DrawString("Active Theme: " + t.Name, f, tb, 120, 24);
            using (Font fm = new Font("Segoe UI", 8.5f))
            using (SolidBrush mb = new SolidBrush(t.Muted)) g.DrawString("Choose Dark/Light mode, enter any Hex accent code, or browse 60 presets.", fm, mb, 18, 62);
        };
        Button btnOpenTh = ModernChrome.MakeFlatBtn("Open Theme & Custom Hex Picker (60 Presets)", 22, 184, 340, 36, t.Accent, Color.White, Color.Transparent);
        btnOpenTh.Click += delegate { if (openThemesAction != null) openThemesAction(); };
        pApp.Controls.AddRange(new Control[] { lAppTitle, prevCard, btnOpenTh });

        // Page 3: Uninstall
        Panel pUn = new Panel { Dock = DockStyle.Fill, BackColor = t.Bg, Visible = false };
        Label lUnTitle = new Label { Text = "Uninstall", Left = 22, Top = 18, AutoSize = true, ForeColor = t.Text, Font = new Font("Segoe UI", 12.5f, FontStyle.Bold) };
        Panel warnCard = new Panel { Left = 22, Top = 60, Width = 426, Height = 104, BackColor = t.Panel };
        warnCard.Paint += delegate(object s, PaintEventArgs e)
        {
            using (Pen p = new Pen(Color.FromArgb(185, 28, 28), 1)) e.Graphics.DrawRectangle(p, 0, 0, warnCard.Width - 1, warnCard.Height - 1);
        };
        Label lUn = new Label { Text = "This removes Core Download Manager from your PC:\r\n- Desktop, OneDrive & Start Menu shortcuts\r\n- Desktop CoreDownloadManager.exe copy\r\n- Windows Startup entry & local app data", Left = 14, Top = 14, Width = 398, Height = 78, ForeColor = t.Text, Font = new Font("Segoe UI", 8.9f) };
        warnCard.Controls.Add(lUn);
        CheckBox cbDelDl = new CheckBox { Text = "Also delete downloaded files in Downloads\\CoreDM", Left = 22, Top = 182, Width = 410, Checked = false, ForeColor = t.Muted };
        Button btnUninstall = ModernChrome.MakeFlatBtn("Uninstall Core Download Manager", 22, 224, 260, 36, Color.FromArgb(185, 28, 28), Color.White, Color.Transparent);
        btnUninstall.Click += delegate
        {
            if (MessageBox.Show("Uninstall Core Download Manager?", "Confirm Uninstall", MessageBoxButtons.YesNo, MessageBoxIcon.Warning) == DialogResult.Yes)
            {
                UninstallRequested = true; DeleteDownloadsOnUninstall = cbDelDl.Checked;
                DialogResult = DialogResult.Abort; Close();
            }
        };
        pUn.Controls.AddRange(new Control[] { lUnTitle, warnCard, cbDelDl, btnUninstall });

        pages = new Panel[] { pGen, pEng, pApp, pUn };
        contentHost.Controls.AddRange(pages);

        string[] navNames = new string[] { "General", "Speed & Engine", "Appearance", "Uninstall" };
        navBtns = new Button[navNames.Length];
        for (int i = 0; i < navNames.Length; i++)
        {
            int idx = i;
            Button nb = new Button { Text = navNames[i], Left = 12, Top = 18 + i * 38, Width = 142, Height = 32, TextAlign = ContentAlignment.MiddleLeft, Padding = new Padding(12, 0, 0, 0), FlatStyle = FlatStyle.Flat, Font = new Font("Segoe UI", 9.2f, i == 0 ? FontStyle.Bold : FontStyle.Regular), Cursor = Cursors.Hand };
            nb.FlatAppearance.BorderSize = 0;
            nb.Click += delegate { SelectTab(idx); };
            navBtns[i] = nb;
            nav.Controls.Add(nb);
        }
        SelectTab(0);

        Panel footer = new Panel { Dock = DockStyle.Bottom, Height = 54, BackColor = t.Side };
        Button btnCancel = ModernChrome.MakeFlatBtn("Cancel", 424, 11, 94, 32, t.Panel, t.Text, t.Border);
        btnCancel.DialogResult = DialogResult.Cancel;
        Button btnSave = ModernChrome.MakeFlatBtn("Save Changes", 526, 11, 98, 32, t.Accent, Color.White, Color.Transparent);
        btnSave.Click += delegate
        {
            SaveDirValue = string.IsNullOrEmpty(txtDir.Text.Trim()) ? saveDir : txtDir.Text.Trim();
            LangValue = (cmbL.SelectedIndex == 1 ? "ar" : cmbL.SelectedIndex == 2 ? "ckb" : cmbL.SelectedIndex == 3 ? "kmr" : "en");
            ThreadsValue = (int)numTh.Value;
            BufferKbValue = (cmbBuf.SelectedIndex == 0 ? 256 : cmbBuf.SelectedIndex == 1 ? 512 : cmbBuf.SelectedIndex == 2 ? 1024 : 2048);
            MaxRetriesValue = (int)numRet.Value;
            StartWinValue = cbWin.Checked; MinToTrayValue = cbTray.Checked; WatchClipValue = cbClip.Checked;
            DialogResult = DialogResult.OK; Close();
        };
        footer.Controls.AddRange(new Control[] { btnCancel, btnSave });

        Controls.AddRange(new Control[] { contentHost, nav, hdr, footer });
        Paint += delegate(object s, PaintEventArgs e)
        {
            using (Pen p = new Pen(t.Border, 1))
                e.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        };
        Load += delegate { ModernChrome.ApplyDwm(Handle, t); };
        AcceptButton = btnSave; CancelButton = btnCancel;
    }

    private void SelectTab(int idx)
    {
        for (int i = 0; i < pages.Length; i++)
        {
            pages[i].Visible = (i == idx);
            navBtns[i].BackColor = (i == idx) ? Color.FromArgb(40, T.Accent) : T.Side;
            navBtns[i].ForeColor = (i == idx) ? T.Text : T.Muted;
            navBtns[i].Font = new Font("Segoe UI", 9.2f, i == idx ? FontStyle.Bold : FontStyle.Regular);
        }
    }
}

public class AddDownloadDialog : Form
{
    public string UrlValue { get; private set; }
    public string MirrorsValue { get; private set; }
    public string FileNameValue { get; private set; }
    public string SaveDirValue { get; private set; }
    public int ThreadsValue { get; private set; }

    public AddDownloadDialog(CoreTheme t, string defaultDir, int defThreads, string prefillUrl, string lang)
    {
        bool rtl = (lang == "ar" || lang == "ckb");
        RightToLeft = rtl ? RightToLeft.Yes : RightToLeft.No;
        RightToLeftLayout = rtl;
        Text = "Add Download";
        FormBorderStyle = FormBorderStyle.None;
        Size = new Size(540, 412);
        StartPosition = FormStartPosition.CenterParent;
        BackColor = t.Bg; ForeColor = t.Text;
        Font = new Font("Segoe UI", 9.2f);
        DoubleBuffered = true;

        Control bx;
        Panel hdr = ModernChrome.MakeDialogHeader(this, t, "Add Download", out bx);

        Label l1 = new Label { Text = "Download URL (HTTP / HTTPS)", Left = 20, Top = 56, Width = 480, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        TextBox txtUrl = new TextBox { Left = 20, Top = 78, Width = 414, BackColor = t.Panel, ForeColor = t.Text, BorderStyle = BorderStyle.FixedSingle, Text = prefillUrl ?? "", Font = new Font("Segoe UI", 9.5f) };
        Button btnPaste = ModernChrome.MakeFlatBtn("Paste", 442, 76, 78, 28, t.Panel, t.Text, t.Border);
        btnPaste.Click += delegate { try { if (Clipboard.ContainsText()) txtUrl.Text = Clipboard.GetText().Trim(); } catch { } };

        Label l2 = new Label { Text = "Mirror URLs (optional, one per line)", Left = 20, Top = 118, Width = 480, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        TextBox txtMirrors = new TextBox { Left = 20, Top = 140, Width = 500, Height = 64, Multiline = true, ScrollBars = ScrollBars.Vertical, BackColor = t.Panel, ForeColor = t.Text, BorderStyle = BorderStyle.FixedSingle };

        Label l3 = new Label { Text = "File Name (auto if blank)", Left = 20, Top = 216, Width = 330, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        TextBox txtName = new TextBox { Left = 20, Top = 238, Width = 330, BackColor = t.Panel, ForeColor = t.Text, BorderStyle = BorderStyle.FixedSingle };

        Label l4 = new Label { Text = "Threads (1-64)", Left = 366, Top = 216, Width = 154, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        NumericUpDown numThreads = new NumericUpDown { Left = 366, Top = 238, Width = 154, Minimum = 1, Maximum = 64, Value = Math.Min(64, Math.Max(1, defThreads)), BackColor = t.Panel, ForeColor = t.Text };

        Label l5 = new Label { Text = "Save Folder", Left = 20, Top = 278, Width = 480, ForeColor = t.Muted, Font = new Font("Segoe UI", 8.5f, FontStyle.Bold) };
        TextBox txtDir = new TextBox { Left = 20, Top = 300, Width = 414, BackColor = t.Panel, ForeColor = t.Text, BorderStyle = BorderStyle.FixedSingle, Text = defaultDir };
        Button btnBrowse = ModernChrome.MakeFlatBtn("Browse", 442, 298, 78, 28, t.Panel, t.Text, t.Border);
        btnBrowse.Click += delegate { using (FolderBrowserDialog fbd = new FolderBrowserDialog { SelectedPath = txtDir.Text }) { if (fbd.ShowDialog() == DialogResult.OK) txtDir.Text = fbd.SelectedPath; } };

        Panel footer = new Panel { Dock = DockStyle.Bottom, Height = 56, BackColor = t.Side };
        Button btnCancel = ModernChrome.MakeFlatBtn("Cancel", 308, 12, 96, 32, t.Panel, t.Text, t.Border);
        btnCancel.DialogResult = DialogResult.Cancel;
        Button btnStart = ModernChrome.MakeFlatBtn("Start Download", 412, 12, 108, 32, t.Accent, Color.White, Color.Transparent);
        btnStart.Click += delegate
        {
            string u = txtUrl.Text.Trim();
            Uri parsed;
            if (!Uri.TryCreate(u, UriKind.Absolute, out parsed) || (parsed.Scheme != "http" && parsed.Scheme != "https"))
            {
                MessageBox.Show("Enter a valid http:// or https:// URL.", "Core Download Manager", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            UrlValue = u; MirrorsValue = txtMirrors.Text; FileNameValue = txtName.Text.Trim(); SaveDirValue = txtDir.Text.Trim(); ThreadsValue = (int)numThreads.Value;
            DialogResult = DialogResult.OK; Close();
        };
        footer.Controls.AddRange(new Control[] { btnCancel, btnStart });

        Controls.AddRange(new Control[] { l1, txtUrl, btnPaste, l2, txtMirrors, l3, txtName, l4, numThreads, l5, txtDir, btnBrowse, hdr, footer });
        Paint += delegate(object s, PaintEventArgs e)
        {
            using (Pen p = new Pen(t.Border, 1))
                e.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        };
        Load += delegate { ModernChrome.ApplyDwm(Handle, t); };
        AcceptButton = btnStart; CancelButton = btnCancel;
    }
}

public class MainForm : Form
{
    [DllImport("user32.dll")] private static extern bool ReleaseCapture();
    [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr hWnd, int msg, int wParam, int lParam);
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);

    private const int WM_NCLBUTTONDOWN = 0xA1;
    private const int HT_CAPTION = 0x2;
    private const int WM_NCHITTEST = 0x84;

    private int BufferSize { get { return Math.Max(65536, BufferKb * 1024); } }
    private readonly object ItemsLock = new object();
    private readonly List<CoreItem> Items = new List<CoreItem>();
    private int NextId = 1;

    private string AppDir, PartsDir, HistoryPath, SettingsPath, DefaultSaveDir;
    private int CurrentThemeIdx = 0;
    private bool UseCustomHex = false;
    private string CustomBaseMode = "dark";
    private string CustomAccentHex = "#3b82f6";
    private string CurrentLang = "en";
    private int DefaultThreads = 8;
    private int BufferKb = 1024;
    private int MaxRetries = 4;
    private bool StartWithWindows = false;
    private bool MinimizeToTray = true;
    private bool WatchClipboard = true;
    private string LastClipUrl = "";
    private string ActiveFilter = "all";
    private bool ReallyExiting = false;
    private bool IsCustomMax = false;
    private Rectangle RestoreRect;

    private Panel titleBar, topBar, sideBar, bottomBar;
    private Label lblAppName, lblSpeedPill, lblStatus;
    private CaptionButton btnMin, btnMax, btnClose;
    private Button btnAdd, btnResumeAll, btnPauseAll, btnFolder, btnThemes, btnSettings;
    private ModernListPanel listPanel;
    private NotifyIcon trayIcon;
    private System.Windows.Forms.Timer uiTimer;
    private ContextMenuStrip rowMenu, emptyMenu, appMenu;
    private ToolStripMenuItem miStartup, miClipboard;

    private static readonly CoreTheme[] Themes = new CoreTheme[]
    {
            new CoreTheme("Core Dark", "#0b0f14", "#10161f", "#141c27", "#233042", "#e6edf6", "#8ea0b8", "#3b82f6"),
            new CoreTheme("Obsidian", "#090a0d", "#0e1015", "#14171f", "#242a38", "#eaedf3", "#8d96a8", "#60a5fa"),
            new CoreTheme("Midnight Blue", "#070d19", "#0b1426", "#111e38", "#1e335c", "#e6eefb", "#8ba3c9", "#3b82f6"),
            new CoreTheme("OLED Black", "#000000", "#050505", "#0c0c0c", "#242424", "#f5f5f5", "#999999", "#22d3ee"),
            new CoreTheme("Carbon", "#111214", "#16181b", "#1c1f24", "#2d3239", "#e9ecef", "#959ca6", "#10b981"),
            new CoreTheme("Graphite", "#141517", "#1a1b1e", "#202226", "#373a40", "#e9ecef", "#909296", "#4dabf7"),
            new CoreTheme("Nord", "#1e222a", "#242933", "#2e3440", "#434c5e", "#eceff4", "#aeb8c7", "#88c0d0"),
            new CoreTheme("Tokyo Night", "#16161e", "#1a1b26", "#1f2335", "#323854", "#c0caf5", "#7f8cb8", "#7aa2f7"),
            new CoreTheme("Catppuccin Mocha", "#11111b", "#181825", "#1e1e2e", "#313244", "#cdd6f4", "#9399b2", "#89b4fa"),
            new CoreTheme("Catppuccin Macchiato", "#181926", "#1e2030", "#24273a", "#363a4f", "#cad3f5", "#939ab7", "#8aadf4"),
            new CoreTheme("Dracula", "#1b1c26", "#21222c", "#282a36", "#44475a", "#f8f8f2", "#a5acc7", "#bd93f9"),
            new CoreTheme("One Dark", "#1c1f24", "#21252b", "#282c34", "#3e4451", "#d7dae0", "#9198a6", "#61afef"),
            new CoreTheme("Discord Ash", "#1e1f22", "#2b2d31", "#313338", "#3f4147", "#f2f3f5", "#949ba4", "#5865f2"),
            new CoreTheme("GitHub Dark", "#0d1117", "#11161d", "#161b22", "#30363d", "#e6edf3", "#8b949e", "#2f81f7"),
            new CoreTheme("VS Code Dark", "#181818", "#1f1f1f", "#252526", "#3c3c3c", "#d4d4d4", "#9a9a9a", "#007acc"),
            new CoreTheme("Monokai", "#1b1c18", "#22231e", "#272822", "#46473d", "#f8f8f2", "#a6a595", "#a6e22e"),
            new CoreTheme("Gruvbox Dark", "#1d2021", "#242424", "#282828", "#45403d", "#ebdbb2", "#a89984", "#d79921"),
            new CoreTheme("Solarized Dark", "#001f27", "#00252e", "#002b36", "#124654", "#eee8d5", "#93a1a1", "#268bd2"),
            new CoreTheme("Ayu Dark", "#0b0e14", "#0d1017", "#11151c", "#232a36", "#bfbdb6", "#7a818c", "#e6b450"),
            new CoreTheme("Palenight", "#1e212f", "#232738", "#292d3e", "#404661", "#a6accd", "#7e85a8", "#82aaff"),
            new CoreTheme("Rose Pine", "#14121d", "#191724", "#1f1d2e", "#393552", "#e0def4", "#908caa", "#c4a7e7"),
            new CoreTheme("Everforest", "#1e2326", "#232a2e", "#272e33", "#414b50", "#d3c6aa", "#859289", "#a7c080"),
            new CoreTheme("Kanagawa", "#16161d", "#1a1a22", "#1f1f28", "#3a3a4c", "#dcd7ba", "#95927c", "#7e9cd8"),
            new CoreTheme("Night Owl", "#01111d", "#011627", "#061d31", "#1d3b53", "#d6deeb", "#7fdbca", "#82aaff"),
            new CoreTheme("Emerald Night", "#071410", "#0b1e18", "#0f271f", "#1d4738", "#e4f7ef", "#82b09c", "#10b981"),
            new CoreTheme("Forest Pine", "#0b120e", "#101a14", "#15221a", "#294032", "#e5f0e8", "#8ca693", "#22c55e"),
            new CoreTheme("Crimson Dark", "#14090b", "#1c0d10", "#241115", "#472128", "#f7e6e9", "#b88a92", "#ef4444"),
            new CoreTheme("Ruby Noir", "#12080d", "#190c12", "#211018", "#40202f", "#f8e7ee", "#b58b9d", "#e11d48"),
            new CoreTheme("Amber Forge", "#141008", "#1c160c", "#241c10", "#453620", "#f7efe1", "#b5a080", "#f59e0b"),
            new CoreTheme("Bronze", "#14110e", "#1b1713", "#221d18", "#3f352d", "#f0e7df", "#a69586", "#d97706"),
            new CoreTheme("Royal Purple", "#0f0a19", "#150e24", "#1b132e", "#362659", "#efe8fa", "#a38fc4", "#8b5cf6"),
            new CoreTheme("Violet Dusk", "#130f1e", "#191428", "#201933", "#3b2e5e", "#f0eafc", "#a394c4", "#a855f7"),
            new CoreTheme("Cyber Cyan", "#050d12", "#08141b", "#0c1c26", "#19384a", "#e1f6ff", "#7fa8bd", "#06b6d4"),
            new CoreTheme("Matrix", "#020804", "#040f08", "#07170d", "#143820", "#d4f7df", "#6fa882", "#22c55e"),
            new CoreTheme("Ocean Deep", "#04111a", "#071926", "#0a2233", "#184261", "#e0f2fe", "#7fa8c4", "#0ea5e9"),
            new CoreTheme("Teal Pulse", "#061314", "#091b1c", "#0d2426", "#1b474a", "#e0f7f7", "#7ea8ab", "#14b8a6"),
            new CoreTheme("Indigo Storm", "#090b17", "#0e1124", "#141830", "#293261", "#e8ebfc", "#8d96c4", "#6366f1"),
            new CoreTheme("Slate Steel", "#0f172a", "#141f36", "#1e293b", "#334155", "#f1f5f9", "#94a3b8", "#38bdf8"),
            new CoreTheme("Mocha Coffee", "#16110e", "#1e1713", "#261d18", "#45362e", "#f2e8e1", "#a89284", "#c27c4e"),
            new CoreTheme("Sunset Glow", "#180d14", "#21121b", "#2b1824", "#4d2b40", "#fae8f0", "#ba8ea4", "#f97316"),
            new CoreTheme("Copper Wire", "#140e0b", "#1c1410", "#241a15", "#453228", "#f7ebe4", "#b59584", "#ea580c"),
            new CoreTheme("Aurora", "#071316", "#0b1c20", "#10262c", "#214b57", "#e3f8f5", "#81b0ab", "#10b981"),
            new CoreTheme("High Contrast Dark", "#000000", "#080808", "#101010", "#666666", "#ffffff", "#d4d4d4", "#00b4ff"),
            new CoreTheme("Stealth", "#0d0d0d", "#121212", "#171717", "#2b2b2b", "#d9d9d9", "#808080", "#737373"),
            new CoreTheme("Charcoal", "#121212", "#181818", "#1e1e1e", "#323232", "#ededed", "#9c9c9c", "#3b82f6"),
            new CoreTheme("Gunmetal", "#161a1d", "#1c2226", "#22292e", "#343e45", "#e6ecf0", "#95a5b0", "#4ea8de"),
            new CoreTheme("Navy Dusk", "#0a1128", "#0e1736", "#142048", "#233570", "#e9efff", "#95a6d4", "#4895ef"),
            new CoreTheme("Deep Plum", "#150e1c", "#1d1426", "#261b33", "#3e2d52", "#f2ebf7", "#ae9bb8", "#b5179e"),
            new CoreTheme("Clean Light", "#f3f6fa", "#e9eff6", "#ffffff", "#d5deea", "#111827", "#4b5c74", "#2563eb"),
            new CoreTheme("Paper White", "#fafaf9", "#f2f1ee", "#ffffff", "#d6d3d1", "#1c1917", "#57534e", "#2563eb"),
            new CoreTheme("GitHub Light", "#f6f8fa", "#eef1f5", "#ffffff", "#d0d7de", "#1f2328", "#57606a", "#0969da"),
            new CoreTheme("Nord Light", "#eceff4", "#e5e9f0", "#f8fafc", "#cbd5e1", "#2e3440", "#4c566a", "#5e81ac"),
            new CoreTheme("Sky Day", "#eef6fc", "#e1effa", "#ffffff", "#c7dff2", "#0f2942", "#476985", "#0284c7"),
            new CoreTheme("Mint Light", "#eef8f4", "#e0f2ea", "#ffffff", "#c2e3d5", "#0f2e22", "#446e5d", "#059669"),
            new CoreTheme("Sand Warm", "#f7f3eb", "#efe8dc", "#fffdf9", "#dfd5c3", "#2b241a", "#665947", "#b45309"),
            new CoreTheme("Lavender Light", "#f4f2fa", "#eae6f5", "#ffffff", "#d7d0ea", "#23193d", "#5b4e7a", "#7c3aed"),
            new CoreTheme("Rose Light", "#fcf2f4", "#f7e6ea", "#ffffff", "#eacdd4", "#36121c", "#734250", "#e11d48"),
            new CoreTheme("Slate Light", "#f1f5f9", "#e2e8f0", "#ffffff", "#cbd5e1", "#0f172a", "#475569", "#0ea5e9"),
            new CoreTheme("Ivory Classic", "#f9f7f2", "#efece4", "#ffffff", "#d8d2c5", "#24211d", "#5c554c", "#1d4ed8"),
            new CoreTheme("High Contrast Light", "#ffffff", "#f2f2f2", "#ffffff", "#111111", "#000000", "#222222", "#0047ab")
    };

    private const string LicenseText =
        "CORE DOWNLOAD MANAGER - PROPRIETARY LICENSE\r\n" +
        "Copyright (c) 2026 Q_E7. All Rights Reserved.\r\n\r\n" +
        "Exclusive property of Q_E7 (Discord: Q_E7).\r\n" +
        "Unauthorized copying, redistribution, resale, or rebranding is prohibited.";

    private const string PrivacyText =
        "CORE DOWNLOAD MANAGER - PRIVACY POLICY\r\n" +
        "Owner: Q_E7 (Discord: Q_E7)\r\n\r\n" +
        "1. 100% local app - zero analytics, zero telemetry, zero accounts.\r\n" +
        "2. Zero open web ports - connects only to URLs you add.\r\n" +
        "3. Data stays strictly inside %LOCALAPPDATA%\\CoreDownloadManager.";

    public MainForm(bool startMinimized)
    {
        AppDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CoreDownloadManager");
        PartsDir = Path.Combine(AppDir, "parts");
        HistoryPath = Path.Combine(AppDir, "history.dat");
        SettingsPath = Path.Combine(AppDir, "settings.dat");
        DefaultSaveDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @"Downloads\CoreDM");

        if (!Directory.Exists(AppDir)) Directory.CreateDirectory(AppDir);
        if (!Directory.Exists(PartsDir)) Directory.CreateDirectory(PartsDir);
        if (!Directory.Exists(DefaultSaveDir)) Directory.CreateDirectory(DefaultSaveDir);
        try { File.WriteAllText(Path.Combine(AppDir, "LICENSE.txt"), LicenseText, Encoding.UTF8); File.WriteAllText(Path.Combine(AppDir, "PRIVACY.txt"), PrivacyText, Encoding.UTF8); } catch { }

        try { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288; }
        catch { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; }
        ServicePointManager.DefaultConnectionLimit = 1024;
        ServicePointManager.Expect100Continue = false;
        ServicePointManager.UseNagleAlgorithm = false;
        ServicePointManager.MaxServicePointIdleTime = 30000;
        ThreadPool.SetMinThreads(128, 128);
        try { Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.High; } catch { }

        LoadSettings();
        BuildUI();
        ApplyTheme();
        EnsureShortcuts();
        LoadHistory();
        RefreshList();

        uiTimer = new System.Windows.Forms.Timer { Interval = 500 };
        uiTimer.Tick += delegate { SampleAndRefresh(); CheckClipboard(); };
        uiTimer.Start();

        if (startMinimized) { WindowState = FormWindowState.Minimized; ShowInTaskbar = false; Hide(); }
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        // Win11 rounded corners + dark immersive frame (fail-safe on Win10)
        try { int pref = 2; DwmSetWindowAttribute(Handle, 33, ref pref, sizeof(int)); } catch { }
        try { int dark = 1; DwmSetWindowAttribute(Handle, 20, ref dark, sizeof(int)); } catch { }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == WM_NCHITTEST && WindowState == FormWindowState.Normal)
        {
            Point pt = PointToClient(new Point(m.LParam.ToInt32() & 0xFFFF, m.LParam.ToInt32() >> 16));
            int grip = 8;
            if (pt.X >= ClientSize.Width - grip && pt.Y >= ClientSize.Height - grip) { m.Result = (IntPtr)17; return; }
            if (pt.X <= grip && pt.Y >= ClientSize.Height - grip) { m.Result = (IntPtr)16; return; }
            if (pt.X >= ClientSize.Width - grip) { m.Result = (IntPtr)11; return; }
            if (pt.X <= grip) { m.Result = (IntPtr)10; return; }
            if (pt.Y >= ClientSize.Height - grip) { m.Result = (IntPtr)15; return; }
        }
        base.WndProc(ref m);
    }

    private void DragWindow(object sender, MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Left)
        {
            ReleaseCapture();
            SendMessage(Handle, WM_NCLBUTTONDOWN, HT_CAPTION, 0);
        }
    }

    private CoreTheme GetActiveTheme()
    {
        if (UseCustomHex)
        {
            if (CustomBaseMode == "light")
                return new CoreTheme("Custom Light", "#f3f6fa", "#e9eff6", "#ffffff", "#d0d7de", "#111827", "#4b5c74", CustomAccentHex);
            return new CoreTheme("Custom Dark", "#0d1117", "#121720", "#161d28", "#273244", "#e6edf6", "#8ea0b8", CustomAccentHex);
        }
        return Themes[Math.Min(Themes.Length - 1, Math.Max(0, CurrentThemeIdx))];
    }

    private void BuildUI()
    {
        Text = "Core Download Manager";
        FormBorderStyle = FormBorderStyle.None;
        Size = new Size(1120, 680);
        MinimumSize = new Size(820, 500);
        StartPosition = FormStartPosition.CenterScreen;
        Font = new Font("Segoe UI", 9.5f);
        DoubleBuffered = true;

        try { Icon ic = Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location); if (ic != null) Icon = ic; } catch { }

        // Sleek Transparent-feel Custom Titlebar (NO white Windows top bar!)
        titleBar = new Panel { Dock = DockStyle.Top, Height = 40 };
        titleBar.MouseDown += DragWindow;
        titleBar.DoubleClick += delegate { ToggleMax(); };

        lblAppName = new Label { Text = "Core Download Manager", AutoSize = true, Left = 16, Top = 10, Font = new Font("Segoe UI", 11f, FontStyle.Bold), Cursor = Cursors.Default };
        lblAppName.MouseDown += DragWindow;

        Button btnMenu = new Button { Text = "Menu", Left = 212, Top = 8, Width = 54, Height = 24, FlatStyle = FlatStyle.Flat, Font = new Font("Segoe UI", 8.5f) };
        btnMenu.FlatAppearance.BorderSize = 0;
        appMenu = new ContextMenuStrip();
        appMenu.Items.Add("Add Download...", null, delegate { OpenAddDialog(""); });
        appMenu.Items.Add("Open Downloads Folder", null, delegate { OpenFolder(DefaultSaveDir); });
        appMenu.Items.Add("Export History (CSV)...", null, delegate { ExportCsv(); });
        appMenu.Items.Add(new ToolStripSeparator());
        miStartup = new ToolStripMenuItem("Run on Windows Startup") { Checked = StartWithWindows, CheckOnClick = true };
        miStartup.CheckedChanged += delegate { StartWithWindows = miStartup.Checked; ApplyStartupRegistry(); SaveSettings(); };
        miClipboard = new ToolStripMenuItem("Monitor Clipboard Links") { Checked = WatchClipboard, CheckOnClick = true };
        miClipboard.CheckedChanged += delegate { WatchClipboard = miClipboard.Checked; SaveSettings(); };
        appMenu.Items.Add(miStartup);
        appMenu.Items.Add(miClipboard);
        appMenu.Items.Add(new ToolStripSeparator());
        appMenu.Items.Add("Settings & Uninstall...", null, delegate { OpenSettingsDialog(); });
        appMenu.Items.Add("Privacy Policy", null, delegate { using (InfoDialog d = new InfoDialog(GetActiveTheme(), "Privacy Policy", PrivacyText)) d.ShowDialog(this); });
        appMenu.Items.Add("License (Q_E7)", null, delegate { using (InfoDialog d = new InfoDialog(GetActiveTheme(), "License (Q_E7)", LicenseText)) d.ShowDialog(this); });
        appMenu.Items.Add(new ToolStripSeparator());
        appMenu.Items.Add("Exit", null, delegate { ExitApp(); });
        btnMenu.Click += delegate { appMenu.Show(btnMenu, new Point(0, btnMenu.Height)); };

        btnClose = new CaptionButton("close");
        btnClose.Click += delegate { Close(); };

        btnMax = new CaptionButton("max");
        btnMax.Click += delegate { ToggleMax(); };

        btnMin = new CaptionButton("min");
        btnMin.Click += delegate { WindowState = FormWindowState.Minimized; };

        lblSpeedPill = new Label { Text = "0.00 MB/s", Dock = DockStyle.Right, Width = 104, TextAlign = ContentAlignment.MiddleRight, Font = new Font("Consolas", 9.5f, FontStyle.Bold), Padding = new Padding(0, 0, 10, 0) };
        lblSpeedPill.MouseDown += DragWindow;

        titleBar.Controls.AddRange(new Control[] { lblAppName, btnMenu, lblSpeedPill, btnMin, btnMax, btnClose });

        // Modern Action Toolbar
        topBar = new Panel { Dock = DockStyle.Top, Height = 50, Padding = new Padding(14, 8, 14, 8) };
        btnAdd = MakeBtn("+ Add URL", 14, 9, 104);
        btnAdd.Click += delegate { OpenAddDialog(""); };
        btnResumeAll = MakeBtn("Resume All", 126, 9, 94);
        btnResumeAll.Click += delegate { ResumeAll(); };
        btnPauseAll = MakeBtn("Pause All", 228, 9, 86);
        btnPauseAll.Click += delegate { PauseAll(); };
        btnFolder = MakeBtn("Downloads", 322, 9, 90);
        btnFolder.Click += delegate { OpenFolder(DefaultSaveDir); };
        btnThemes = MakeBtn("Themes (60)", 420, 9, 98);
        btnThemes.Click += delegate { OpenThemeDialog(); };
        btnSettings = MakeBtn("Settings", 526, 9, 82);
        btnSettings.Click += delegate { OpenSettingsDialog(); };
        topBar.Controls.AddRange(new Control[] { btnAdd, btnResumeAll, btnPauseAll, btnFolder, btnThemes, btnSettings });

        // Sleek Sidebar
        sideBar = new Panel { Dock = DockStyle.Left, Width = 178 };
        string[] navIds = new string[] { "all", "downloading", "paused", "completed", "error", "program", "archive", "video", "audio", "doc" };
        string[] navLabels = new string[] { "All Downloads", "Downloading", "Paused", "Completed", "Errors", "Programs", "Archives", "Video", "Audio", "Documents" };
        int ny = 12;
        for (int i = 0; i < navIds.Length; i++)
        {
            if (i == 5) ny += 14;
            string fid = navIds[i];
            Button nb = new Button { Text = navLabels[i], Tag = fid, Left = 10, Top = ny, Width = 158, Height = 30, TextAlign = ContentAlignment.MiddleLeft, FlatStyle = FlatStyle.Flat, Padding = new Padding(10, 0, 0, 0), Font = new Font("Segoe UI", 9.2f) };
            nb.FlatAppearance.BorderSize = 0;
            nb.Click += delegate { ActiveFilter = fid; RefreshList(); };
            sideBar.Controls.Add(nb);
            ny += 32;
        }
        Label lblCopy = new Label { Text = "Q_E7  |  v3.0 Native", Dock = DockStyle.Bottom, Height = 32, TextAlign = ContentAlignment.MiddleCenter, Font = new Font("Segoe UI", 8.2f) };
        sideBar.Controls.Add(lblCopy);

        // Modern Owner-Drawn Card List (NO ugly gridlines or white headers!)
        listPanel = new ModernListPanel { Dock = DockStyle.Fill };
        listPanel.ItemRightClick += delegate(CoreItem item, MouseEventArgs ev) { rowMenu.Show(listPanel, ev.Location); };
        listPanel.EmptyRightClick += delegate(MouseEventArgs ev) { emptyMenu.Show(listPanel, ev.Location); };
        listPanel.ItemDoubleClick += delegate(CoreItem item) { OpenSelectedFile(); };

        // Bottom Status Strip
        bottomBar = new Panel { Dock = DockStyle.Bottom, Height = 26 };
        lblStatus = new Label { Text = "Ready  |  Local Only  |  Copyright (c) 2026 Q_E7", Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft, Padding = new Padding(14, 0, 0, 0), Font = new Font("Segoe UI", 8.2f) };
        bottomBar.Controls.Add(lblStatus);

        // Right-Click Menus
        rowMenu = new ContextMenuStrip();
        rowMenu.Items.Add("Open File", null, delegate { OpenSelectedFile(); });
        rowMenu.Items.Add("Show in Folder", null, delegate { ShowSelectedInFolder(); });
        rowMenu.Items.Add(new ToolStripSeparator());
        rowMenu.Items.Add("Pause", null, delegate { PauseSelected(); });
        rowMenu.Items.Add("Resume", null, delegate { ResumeSelected(); });
        rowMenu.Items.Add("Redownload", null, delegate { RedownloadSelected(); });
        rowMenu.Items.Add(new ToolStripSeparator());
        rowMenu.Items.Add("Copy URL", null, delegate { CopySelectedUrl(); });
        rowMenu.Items.Add("Verify SHA-256", null, delegate { VerifySelectedSha(); });
        rowMenu.Items.Add(new ToolStripSeparator());
        rowMenu.Items.Add("Remove from List", null, delegate { DeleteSelected(false); });
        rowMenu.Items.Add("Remove and Delete File", null, delegate { DeleteSelected(true); });

        emptyMenu = new ContextMenuStrip();
        emptyMenu.Items.Add("Add Download...", null, delegate { OpenAddDialog(""); });
        emptyMenu.Items.Add("Paste URL and Download", null, delegate { PasteAndAdd(); });
        emptyMenu.Items.Add(new ToolStripSeparator());
        emptyMenu.Items.Add("Resume All", null, delegate { ResumeAll(); });
        emptyMenu.Items.Add("Pause All", null, delegate { PauseAll(); });
        emptyMenu.Items.Add("Clear Completed", null, delegate { ClearDone(); });
        emptyMenu.Items.Add(new ToolStripSeparator());
        emptyMenu.Items.Add("Open Downloads Folder", null, delegate { OpenFolder(DefaultSaveDir); });

        // System Tray
        trayIcon = new NotifyIcon { Text = "Core Download Manager", Icon = Icon ?? SystemIcons.Application, Visible = true };
        ContextMenuStrip trayMenu = new ContextMenuStrip();
        trayMenu.Items.Add("Open", null, delegate { ShowFromTray(); });
        trayMenu.Items.Add("Add URL...", null, delegate { ShowFromTray(); OpenAddDialog(""); });
        trayMenu.Items.Add("Downloads Folder", null, delegate { OpenFolder(DefaultSaveDir); });
        trayMenu.Items.Add(new ToolStripSeparator());
        trayMenu.Items.Add("Exit", null, delegate { ExitApp(); });
        trayIcon.ContextMenuStrip = trayMenu;
        trayIcon.DoubleClick += delegate { ShowFromTray(); };

        Controls.Add(listPanel);
        Controls.Add(sideBar);
        Controls.Add(topBar);
        Controls.Add(titleBar);
        Controls.Add(bottomBar);

        FormClosing += delegate(object s, FormClosingEventArgs e)
        {
            SaveHistory();
            if (!ReallyExiting && MinimizeToTray && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                Hide(); ShowInTaskbar = false;
                trayIcon.ShowBalloonTip(1400, "Core Download Manager", "Running in background. Right-click tray icon to exit.", ToolTipIcon.None);
            }
            else trayIcon.Visible = false;
        };
    }

    private void ToggleMax()
    {
        if (IsCustomMax)
        {
            IsCustomMax = false;
            WindowState = FormWindowState.Normal;
            if (RestoreRect.Width > 200 && RestoreRect.Height > 200) Bounds = RestoreRect;
        }
        else
        {
            if (WindowState == FormWindowState.Normal) RestoreRect = Bounds;
            WindowState = FormWindowState.Normal;
            Rectangle wa = Screen.FromHandle(Handle).WorkingArea;
            MaximizedBounds = wa;
            Bounds = wa;
            IsCustomMax = true;
        }
    }

    private void ExitApp()
    {
        ReallyExiting = true; SaveHistory();
        trayIcon.Visible = false; Application.Exit();
    }

    private Button MakeBtn(string text, int left, int top, int width)
    {
        Button b = new Button { Text = text, Left = left, Top = top, Width = width, Height = 32, FlatStyle = FlatStyle.Flat, Font = new Font("Segoe UI", 9f, FontStyle.Bold) };
        b.FlatAppearance.BorderSize = 1;
        return b;
    }

    private void ShowFromTray() { Show(); ShowInTaskbar = true; WindowState = FormWindowState.Normal; Activate(); }

    private void ApplyTheme()
    {
        CoreTheme t = GetActiveTheme();
        BackColor = t.Bg;
        ForeColor = t.Text;

        // Translucent-style seamless titlebar blending into app background
        titleBar.BackColor = Color.FromArgb(245, t.Bg);
        topBar.BackColor = t.Side;
        sideBar.BackColor = t.Side;
        bottomBar.BackColor = t.Side;
        lblAppName.ForeColor = t.Text;
        lblSpeedPill.ForeColor = t.Accent;
        lblStatus.ForeColor = t.Muted;

        btnMin.BackColor = titleBar.BackColor; btnMin.IconColor = t.Muted; btnMin.HoverBg = Color.FromArgb(30, t.Text); btnMin.Invalidate();
        btnMax.BackColor = titleBar.BackColor; btnMax.IconColor = t.Muted; btnMax.HoverBg = Color.FromArgb(30, t.Text); btnMax.Invalidate();
        btnClose.BackColor = titleBar.BackColor; btnClose.IconColor = t.Muted; btnClose.Invalidate();

        foreach (Control c in titleBar.Controls)
        {
            if (c is Button && c != btnMin && c != btnMax && c != btnClose)
            { c.BackColor = titleBar.BackColor; c.ForeColor = t.Muted; }
        }

        foreach (Control c in topBar.Controls)
        {
            if (c is Button)
            {
                Button b = (Button)c;
                if (b == btnAdd) { b.BackColor = t.Accent; b.ForeColor = Color.White; b.FlatAppearance.BorderSize = 0; }
                else { b.BackColor = t.Panel; b.ForeColor = t.Text; b.FlatAppearance.BorderColor = t.Border; }
            }
        }
        foreach (Control c in sideBar.Controls)
        {
            if (c is Button)
            {
                Button nb = (Button)c;
                bool active = (nb.Tag as string == ActiveFilter);
                nb.BackColor = active ? Color.FromArgb(35, t.Accent) : t.Side;
                nb.ForeColor = active ? t.Text : t.Muted;
            }
            else if (c is Label) c.ForeColor = t.Muted;
        }
        ModernMenuRenderer mr = new ModernMenuRenderer(t);
        if (appMenu != null) { appMenu.Renderer = mr; appMenu.BackColor = t.Panel; appMenu.ForeColor = t.Text; }
        if (rowMenu != null) { rowMenu.Renderer = mr; rowMenu.BackColor = t.Panel; rowMenu.ForeColor = t.Text; }
        if (emptyMenu != null) { emptyMenu.Renderer = mr; emptyMenu.BackColor = t.Panel; emptyMenu.ForeColor = t.Text; }
        if (trayIcon != null && trayIcon.ContextMenuStrip != null) { trayIcon.ContextMenuStrip.Renderer = mr; trayIcon.ContextMenuStrip.BackColor = t.Panel; trayIcon.ContextMenuStrip.ForeColor = t.Text; }
        listPanel.Theme = t;
        listPanel.Invalidate();
    }

    private void OpenThemeDialog()
    {
        bool origCustom = UseCustomHex;
        string origBase = CustomBaseMode;
        string origHex = CustomAccentHex;
        int origIdx = CurrentThemeIdx;

        Action<bool, string, string, int> preview = delegate(bool uc, string bm, string hx, int pi)
        {
            UseCustomHex = uc; CustomBaseMode = bm; CustomAccentHex = hx; CurrentThemeIdx = pi;
            ApplyTheme();
        };

        using (ThemeDialog dlg = new ThemeDialog(Themes, origIdx, origCustom, origBase, origHex, preview))
        {
            if (dlg.ShowDialog(this) == DialogResult.OK)
            {
                UseCustomHex = dlg.UseCustomHex; CustomBaseMode = dlg.BaseMode;
                CustomAccentHex = dlg.CustomHex; CurrentThemeIdx = dlg.PresetIndex;
                ApplyTheme(); SaveSettings();
            }
            else
            {
                UseCustomHex = origCustom; CustomBaseMode = origBase;
                CustomAccentHex = origHex; CurrentThemeIdx = origIdx;
                ApplyTheme();
            }
        }
    }

    private void OpenSettingsDialog()
    {
        using (SettingsDialog dlg = new SettingsDialog(GetActiveTheme(), DefaultSaveDir, CurrentLang, DefaultThreads, BufferKb, MaxRetries, StartWithWindows, MinimizeToTray, WatchClipboard, delegate { OpenThemeDialog(); }))
        {
            DialogResult res = dlg.ShowDialog(this);
            if (res == DialogResult.Abort && dlg.UninstallRequested) PerformUninstall(dlg.DeleteDownloadsOnUninstall);
            else if (res == DialogResult.OK)
            {
                DefaultSaveDir = dlg.SaveDirValue;
                if (!Directory.Exists(DefaultSaveDir)) Directory.CreateDirectory(DefaultSaveDir);
                CurrentLang = dlg.LangValue;
                DefaultThreads = dlg.ThreadsValue;
                BufferKb = dlg.BufferKbValue;
                MaxRetries = dlg.MaxRetriesValue;
                StartWithWindows = dlg.StartWinValue;
                MinimizeToTray = dlg.MinToTrayValue;
                WatchClipboard = dlg.WatchClipValue;
                miStartup.Checked = StartWithWindows;
                miClipboard.Checked = WatchClipboard;
                ApplyStartupRegistry();
                SaveSettings();
            }
        }
    }

    private void PerformUninstall(bool deleteDownloads)
    {
        try
        {
            lock (ItemsLock) { for (int i = 0; i < Items.Count; i++) if (Items[i].Cts != null) Items[i].Cts.Cancel(); }
            using (RegistryKey rk = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true))
            { if (rk != null) rk.DeleteValue("CoreDownloadManager", false); }
            string desk = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            string sm = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Start Menu\Programs");
            string[] toDel = new string[] { Path.Combine(desk, "Core Download Manager.lnk"), Path.Combine(desk, "CoreDownloadManager.exe"), Path.Combine(sm, "Core Download Manager.lnk") };
            for (int i = 0; i < toDel.Length; i++) { try { if (File.Exists(toDel[i])) File.Delete(toDel[i]); } catch { } }
            string cmd = "/c timeout /t 2 /nobreak >nul & rmdir /s /q \"" + AppDir + "\"";
            if (deleteDownloads && Directory.Exists(DefaultSaveDir)) cmd += " & rmdir /s /q \"" + DefaultSaveDir + "\"";
            Process.Start(new ProcessStartInfo { FileName = "cmd.exe", Arguments = cmd, WindowStyle = ProcessWindowStyle.Hidden, CreateNoWindow = true, UseShellExecute = false });
        }
        catch { }
        ReallyExiting = true; try { trayIcon.Visible = false; } catch { } Application.Exit();
    }

    private void CheckClipboard()
    {
        if (!WatchClipboard) return;
        try
        {
            if (!Clipboard.ContainsText()) return;
            string t = Clipboard.GetText().Trim();
            if (t == LastClipUrl) return;
            if (!t.StartsWith("http://", StringComparison.OrdinalIgnoreCase) && !t.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return;
            string l = t.ToLowerInvariant();
            if (l.EndsWith(".zip") || l.EndsWith(".rar") || l.EndsWith(".7z") || l.EndsWith(".exe") || l.EndsWith(".msi") || l.EndsWith(".iso") || l.EndsWith(".mp4") || l.EndsWith(".mkv"))
            {
                LastClipUrl = t;
                trayIcon.ShowBalloonTip(2000, "Download link detected", "Click + Add URL in Core Download Manager.", ToolTipIcon.None);
            }
        }
        catch { }
    }

    private void ApplyStartupRegistry()
    {
        try
        {
            using (RegistryKey rk = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true))
            {
                if (rk == null) return;
                if (StartWithWindows) rk.SetValue("CoreDownloadManager", "\"" + Assembly.GetExecutingAssembly().Location + "\" --minimized");
                else rk.DeleteValue("CoreDownloadManager", false);
            }
        }
        catch { }
    }

    private void ExportCsv()
    {
        try
        {
            using (SaveFileDialog sfd = new SaveFileDialog { Filter = "CSV File|*.csv", FileName = "CoreDM-History.csv" })
            {
                if (sfd.ShowDialog() != DialogResult.OK) return;
                List<string> lines = new List<string> { "Name,Status,DownloadedBytes,TotalBytes,Threads,SavePath,URL" };
                lock (ItemsLock)
                {
                    for (int i = 0; i < Items.Count; i++)
                    {
                        CoreItem it = Items[i];
                        lines.Add("\"" + (it.Name ?? "").Replace("\"", "\"\"") + "\"," + it.Status + "," + Interlocked.Read(ref it.DownloadedBytes) + "," + it.TotalBytes + "," + it.Threads + ",\"" + (it.SavePath ?? "").Replace("\"", "\"\"") + "\",\"" + (it.Url ?? "").Replace("\"", "\"\"") + "\"");
                    }
                }
                File.WriteAllLines(sfd.FileName, lines.ToArray(), Encoding.UTF8);
            }
        }
        catch { }
    }

    private CoreItem SelectedItem()
    {
        lock (ItemsLock) { for (int i = 0; i < Items.Count; i++) if (Items[i].Id == listPanel.SelectedId) return Items[i]; }
        return null;
    }

    private void PasteAndAdd()
    {
        try
        {
            if (Clipboard.ContainsText())
            {
                string t = Clipboard.GetText().Trim();
                if (t.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || t.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
                { AddNewDownload(t, "", "", DefaultSaveDir, DefaultThreads); return; }
            }
        }
        catch { }
        OpenAddDialog("");
    }

    private void OpenAddDialog(string prefill)
    {
        using (AddDownloadDialog dlg = new AddDownloadDialog(GetActiveTheme(), DefaultSaveDir, DefaultThreads, prefill, CurrentLang))
        {
            if (dlg.ShowDialog(this) == DialogResult.OK)
                AddNewDownload(dlg.UrlValue, dlg.MirrorsValue, dlg.FileNameValue, dlg.SaveDirValue, dlg.ThreadsValue);
        }
    }

    private void AddNewDownload(string url, string mirrorsRaw, string fileName, string saveDir, int threads)
    {
        if (string.IsNullOrEmpty(saveDir)) saveDir = DefaultSaveDir;
        string fullDir = Path.GetFullPath(saveDir);
        string safeName = string.IsNullOrEmpty(fileName) ? GuessFileName(url) : SanitizeFileName(fileName);
        CoreItem it = new CoreItem
        {
            Id = Interlocked.Increment(ref NextId) - 1, Url = url, Name = safeName, Category = GuessCategory(safeName),
            SaveDir = fullDir, SavePath = SafeJoinPath(fullDir, safeName),
            Threads = Math.Min(64, Math.Max(1, threads)), Status = "downloading", Error = "", LastSampleTime = DateTime.UtcNow
        };
        it.Mirrors.Add(new CoreMirror { Url = url, PingMs = -1, Active = true });
        if (!string.IsNullOrEmpty(mirrorsRaw))
        {
            string[] lines = mirrorsRaw.Replace("\r", "").Split('\n');
            for (int i = 0; i < lines.Length; i++)
            {
                string mu = lines[i].Trim();
                Uri parsed;
                if (Uri.TryCreate(mu, UriKind.Absolute, out parsed) && (parsed.Scheme == "http" || parsed.Scheme == "https"))
                    it.Mirrors.Add(new CoreMirror { Url = mu, PingMs = -1, Active = false });
            }
        }
        lock (ItemsLock) { Items.Insert(0, it); }
        listPanel.SelectedId = it.Id;
        SaveHistory(); StartItem(it); RefreshList();
    }

    private void OpenSelectedFile()
    {
        CoreItem it = SelectedItem(); if (it == null) return;
        try { if (File.Exists(it.SavePath)) Process.Start(new ProcessStartInfo { FileName = it.SavePath, UseShellExecute = true }); else OpenFolder(it.SaveDir); } catch { }
    }

    private void ShowSelectedInFolder()
    {
        CoreItem it = SelectedItem(); if (it == null) return;
        try
        {
            string fp = Path.GetFullPath(it.SavePath);
            if (File.Exists(fp)) Process.Start(new ProcessStartInfo { FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), Arguments = "/select,\"" + fp + "\"", UseShellExecute = true });
            else OpenFolder(it.SaveDir);
        }
        catch { }
    }

    private void OpenFolder(string dir)
    {
        try { string fd = Path.GetFullPath(dir); if (!Directory.Exists(fd)) Directory.CreateDirectory(fd); Process.Start(new ProcessStartInfo { FileName = fd, UseShellExecute = true }); } catch { }
    }

    private void PauseSelected()
    {
        CoreItem it = SelectedItem();
        if (it != null && (it.Status == "downloading" || it.Status == "retrying")) { it.Status = "paused"; if (it.Cts != null) it.Cts.Cancel(); SaveHistory(); RefreshList(); }
    }

    private void ResumeSelected()
    {
        CoreItem it = SelectedItem();
        if (it != null && (it.Status == "paused" || it.Status == "error" || it.Status == "retrying")) { it.Status = "downloading"; it.Error = ""; SaveHistory(); StartItem(it); RefreshList(); }
    }

    private void RedownloadSelected()
    {
        CoreItem it = SelectedItem(); if (it == null) return;
        if (it.Cts != null) it.Cts.Cancel();
        CleanupParts(it); it.SegDone = null; it.DownloadedBytes = 0; it.Error = ""; it.Status = "downloading";
        SaveHistory(); StartItem(it); RefreshList();
    }

    private void CopySelectedUrl() { CoreItem it = SelectedItem(); if (it != null) { try { Clipboard.SetText(it.Url); } catch { } } }

    private void VerifySelectedSha()
    {
        CoreItem it = SelectedItem();
        if (it == null || !File.Exists(it.SavePath)) { MessageBox.Show("File not found on disk yet.", "SHA-256", MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
        try
        {
            using (SHA256 sha = SHA256.Create())
            using (FileStream fs = File.OpenRead(it.SavePath))
            {
                byte[] h = sha.ComputeHash(fs);
                StringBuilder sb = new StringBuilder(64);
                for (int i = 0; i < h.Length; i++) sb.Append(h[i].ToString("x2"));
                string hex = sb.ToString();
                try { Clipboard.SetText(hex); } catch { }
                MessageBox.Show("File: " + it.Name + "\r\n\r\nSHA-256 (copied):\r\n" + hex, "SHA-256", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "SHA-256", MessageBoxButtons.OK, MessageBoxIcon.Error); }
    }

    private void DeleteSelected(bool deleteFile)
    {
        CoreItem it = SelectedItem(); if (it == null) return;
        if (it.Cts != null) it.Cts.Cancel();
        lock (ItemsLock) { Items.Remove(it); }
        SaveHistory();
        ThreadPool.QueueUserWorkItem(delegate { Thread.Sleep(250); CleanupParts(it); if (deleteFile) { try { if (File.Exists(it.SavePath)) File.Delete(it.SavePath); } catch { } } });
        RefreshList();
    }

    private void PauseAll()
    {
        lock (ItemsLock) { for (int i = 0; i < Items.Count; i++) if (Items[i].Status == "downloading" || Items[i].Status == "retrying") { Items[i].Status = "paused"; if (Items[i].Cts != null) Items[i].Cts.Cancel(); } }
        SaveHistory(); RefreshList();
    }

    private void ResumeAll()
    {
        lock (ItemsLock) { for (int i = 0; i < Items.Count; i++) if (Items[i].Status == "paused" || Items[i].Status == "error" || Items[i].Status == "retrying") { Items[i].Status = "downloading"; Items[i].Error = ""; StartItem(Items[i]); } }
        SaveHistory(); RefreshList();
    }

    private void ClearDone()
    {
        lock (ItemsLock) { Items.RemoveAll(delegate(CoreItem x) { return x.Status == "completed"; }); }
        SaveHistory(); RefreshList();
    }

    private void SampleAndRefresh()
    {
        DateTime now = DateTime.UtcNow;
        double totalSpeed = 0; int activeCount = 0;
        lock (ItemsLock)
        {
            for (int i = 0; i < Items.Count; i++)
            {
                CoreItem it = Items[i];
                if (it.Status == "downloading")
                {
                    double dt = (now - it.LastSampleTime).TotalSeconds;
                    if (dt >= 0.25)
                    {
                        long cur = Interlocked.Read(ref it.DownloadedBytes);
                        long diff = Math.Max(0, cur - it.LastSampleBytes);
                        double inst = diff / dt;
                        it.SpeedBps = it.SpeedBps <= 0 ? inst : (it.SpeedBps * 0.4 + inst * 0.6);
                        it.LastSampleBytes = cur; it.LastSampleTime = now;
                    }
                    totalSpeed += it.SpeedBps; activeCount++;
                }
                else it.SpeedBps = 0;
            }
        }
        double mbps = totalSpeed / 1048576.0;
        lblSpeedPill.Text = mbps.ToString("0.00") + " MB/s";
        lblStatus.Text = mbps.ToString("0.00") + " MB/s  |  Active: " + activeCount + "  |  Auto-Retry: On  |  Copyright (c) 2026 Q_E7";
        RefreshList();
    }

    private void RefreshList()
    {
        List<CoreItem> snap = new List<CoreItem>();
        lock (ItemsLock)
        {
            for (int i = 0; i < Items.Count; i++)
                if (ActiveFilter == "all" || Items[i].Status == ActiveFilter || Items[i].Category == ActiveFilter)
                    snap.Add(Items[i]);
        }
        listPanel.DisplayItems = snap;
        listPanel.UpdateScrollSize();
        CoreTheme t = GetActiveTheme();
        foreach (Control c in sideBar.Controls)
        {
            if (c is Button)
            {
                Button nb = (Button)c;
                bool active = (nb.Tag as string == ActiveFilter);
                nb.BackColor = active ? Color.FromArgb(35, t.Accent) : t.Side;
                nb.ForeColor = active ? t.Text : t.Muted;
            }
        }
    }

    private HttpWebRequest CreateReq(string url, string method, string groupName)
    {
        HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
        req.Method = method; req.AllowAutoRedirect = true;
        req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) CoreDM/3.0 (Q_E7)";
        req.AutomaticDecompression = DecompressionMethods.None;
        req.Timeout = 15000; req.ReadWriteTimeout = 30000;
        req.KeepAlive = true; req.ConnectionGroupName = groupName;
        req.ServicePoint.Expect100Continue = false;
        req.ServicePoint.UseNagleAlgorithm = false;
        req.ServicePoint.ConnectionLimit = 128;
        return req;
    }

    private void TryUpdateFileName(CoreItem item, HttpWebResponse resp, object gate)
    {
        try
        {
            string cd = resp.Headers["Content-Disposition"];
            if (string.IsNullOrEmpty(cd)) return;
            int fi = cd.IndexOf("filename=", StringComparison.OrdinalIgnoreCase);
            if (fi < 0) return;
            string fn = cd.Substring(fi + 9).Trim().Trim('"');
            int semi = fn.IndexOf(';'); if (semi >= 0) fn = fn.Substring(0, semi).Trim().Trim('"');
            if (fn.Length > 0) { lock (gate) { item.Name = SanitizeFileName(Uri.UnescapeDataString(fn)); item.Category = GuessCategory(item.Name); item.SavePath = SafeJoinPath(item.SaveDir, item.Name); } }
        }
        catch { }
    }

    private void StartItem(CoreItem item)
    {
        item.Cts = new CancellationTokenSource();
        CancellationToken token = item.Cts.Token;

        Task.Factory.StartNew(delegate
        {
            try
            {
                if (!Directory.Exists(item.SaveDir)) Directory.CreateDirectory(item.SaveDir);
                string bestUrl = item.Url; long bestMs = long.MaxValue; long totalSize = -1; bool rangeOk = false;
                object gate = new object();

                Parallel.For(0, item.Mirrors.Count, delegate(int i)
                {
                    CoreMirror m = item.Mirrors[i];
                    try
                    {
                        DateTime t0 = DateTime.UtcNow;
                        HttpWebRequest req = CreateReq(m.Url, "HEAD", "probe_" + item.Id + "_" + i);
                        using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                        {
                            long ms = (long)(DateTime.UtcNow - t0).TotalMilliseconds;
                            long len = resp.ContentLength;
                            string ar = resp.Headers["Accept-Ranges"];
                            bool rOk = (ar != null && ar.ToLowerInvariant().Contains("bytes"));
                            TryUpdateFileName(item, resp, gate);
                            lock (gate) { m.PingMs = ms; if (ms < bestMs) { bestMs = ms; bestUrl = resp.ResponseUri.ToString(); if (len > 0) totalSize = len; rangeOk = rOk; } }
                        }
                    }
                    catch
                    {
                        try
                        {
                            DateTime t0 = DateTime.UtcNow;
                            HttpWebRequest req = CreateReq(m.Url, "GET", "probe2_" + item.Id + "_" + i);
                            req.AddRange(0, 0);
                            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                            {
                                long ms = (long)(DateTime.UtcNow - t0).TotalMilliseconds;
                                bool rOk = (resp.StatusCode == HttpStatusCode.PartialContent);
                                long len = -1; string cr = resp.Headers["Content-Range"];
                                if (cr != null && cr.Contains("/")) { long parsed; if (long.TryParse(cr.Substring(cr.LastIndexOf('/') + 1), out parsed)) len = parsed; }
                                else if (resp.ContentLength > 0) len = resp.ContentLength;
                                TryUpdateFileName(item, resp, gate);
                                lock (gate) { m.PingMs = ms; if (ms < bestMs) { bestMs = ms; bestUrl = resp.ResponseUri.ToString(); if (len > 0) totalSize = len; rangeOk = rOk; } }
                            }
                        }
                        catch { m.PingMs = -1; }
                    }
                });

                if (token.IsCancellationRequested) return;
                item.Url = bestUrl; if (totalSize > 0) item.TotalBytes = totalSize; item.SupportsRange = rangeOk; SaveHistory();

                if (!rangeOk || totalSize <= 524288 || item.Threads <= 1)
                {
                    while (!token.IsCancellationRequested)
                    {
                        try
                        {
                            item.Status = "downloading"; item.Error = "";
                            Interlocked.Exchange(ref item.DownloadedBytes, 0);
                            item.LastSampleBytes = 0; item.LastSampleTime = DateTime.UtcNow;
                            HttpWebRequest req = CreateReq(bestUrl, "GET", "dl_" + item.Id + "_0");
                            using (CancellationTokenRegistration ctr = token.Register(delegate { try { req.Abort(); } catch { } }))
                            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                            using (Stream s = resp.GetResponseStream())
                            using (FileStream fs = new FileStream(item.SavePath, FileMode.Create, FileAccess.Write, FileShare.None, BufferSize))
                            {
                                if (resp.ContentLength > 0 && item.TotalBytes <= 0) item.TotalBytes = resp.ContentLength;
                                byte[] buf = new byte[BufferSize]; int read;
                                while ((read = s.Read(buf, 0, buf.Length)) > 0)
                                {
                                    if (token.IsCancellationRequested) return;
                                    fs.Write(buf, 0, read); Interlocked.Add(ref item.DownloadedBytes, read);
                                }
                            }
                            item.Status = "completed"; item.SpeedBps = 0; item.Error = "";
                            if (item.TotalBytes <= 0) item.TotalBytes = Interlocked.Read(ref item.DownloadedBytes);
                            SaveHistory(); return;
                        }
                        catch
                        {
                            if (token.IsCancellationRequested) return;
                            item.Status = "retrying"; item.SpeedBps = 0; item.Error = "Waiting for internet...";
                            if (token.WaitHandle.WaitOne(3000)) return;
                        }
                    }
                    return;
                }

                int n = item.Threads; long chunk = totalSize / n;
                if (item.SegDone == null || item.SegDone.Length != n)
                {
                    item.SegStart = new long[n]; item.SegEnd = new long[n]; item.SegTotal = new long[n]; item.SegDone = new long[n];
                    for (int i = 0; i < n; i++)
                    {
                        long st = i * chunk; long en = (i == n - 1) ? (totalSize - 1) : (st + chunk - 1);
                        item.SegStart[i] = st; item.SegEnd[i] = en; item.SegTotal[i] = en - st + 1;
                        string p = PartPath(item, i);
                        if (File.Exists(p)) { long ex = new FileInfo(p).Length; if (ex > item.SegTotal[i]) ex = 0; item.SegDone[i] = ex; }
                    }
                }
                long sumEx = 0; for (int i = 0; i < n; i++) sumEx += item.SegDone[i];
                Interlocked.Exchange(ref item.DownloadedBytes, sumEx);
                item.LastSampleBytes = sumEx; item.LastSampleTime = DateTime.UtcNow;

                Task[] tasks = new Task[n];
                for (int i = 0; i < n; i++)
                {
                    int idx = i;
                    tasks[idx] = Task.Factory.StartNew(delegate
                    {
                        while (!token.IsCancellationRequested)
                        {
                            long already = item.SegDone[idx]; long segTot = item.SegTotal[idx];
                            if (already >= segTot) return;
                            string p = PartPath(item, idx);
                            try
                            {
                                HttpWebRequest req = CreateReq(bestUrl, "GET", "dl_" + item.Id + "_" + idx);
                                req.AddRange(item.SegStart[idx] + already, item.SegEnd[idx]);
                                using (CancellationTokenRegistration ctr = token.Register(delegate { try { req.Abort(); } catch { } }))
                                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                                using (Stream s = resp.GetResponseStream())
                                using (FileStream fs = new FileStream(p, already > 0 ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.None, BufferSize))
                                {
                                    item.Status = "downloading"; item.Error = "";
                                    byte[] buf = new byte[BufferSize]; int read;
                                    while ((read = s.Read(buf, 0, buf.Length)) > 0)
                                    {
                                        if (token.IsCancellationRequested) return;
                                        fs.Write(buf, 0, read); item.SegDone[idx] += read; Interlocked.Add(ref item.DownloadedBytes, read);
                                    }
                                }
                                if (item.SegDone[idx] >= segTot) return;
                            }
                            catch
                            {
                                if (token.IsCancellationRequested) return;
                                item.Status = "retrying"; item.Error = "Waiting for internet...";
                                if (token.WaitHandle.WaitOne(3000)) return;
                            }
                        }
                    }, TaskCreationOptions.LongRunning);
                }

                Task.WaitAll(tasks);
                if (token.IsCancellationRequested) return;

                using (FileStream outFs = new FileStream(item.SavePath, FileMode.Create, FileAccess.Write, FileShare.None, 2097152))
                {
                    byte[] mergeBuf = new byte[2097152];
                    for (int i = 0; i < n; i++)
                    {
                        string p = PartPath(item, i);
                        using (FileStream inFs = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.Read, 2097152))
                        { int read; while ((read = inFs.Read(mergeBuf, 0, mergeBuf.Length)) > 0) outFs.Write(mergeBuf, 0, read); }
                        try { File.Delete(p); } catch { }
                    }
                }
                Interlocked.Exchange(ref item.DownloadedBytes, item.TotalBytes);
                item.Status = "completed"; item.SpeedBps = 0; item.Error = ""; SaveHistory();
            }
            catch (Exception ex)
            {
                if (token.IsCancellationRequested || item.Status == "paused") return;
                item.Status = "error"; item.SpeedBps = 0;
                item.Error = ex.InnerException != null ? ex.InnerException.Message : ex.Message; SaveHistory();
            }
        }, TaskCreationOptions.LongRunning);
    }

    private string PartPath(CoreItem item, int idx) { if (!Directory.Exists(PartsDir)) Directory.CreateDirectory(PartsDir); return Path.Combine(PartsDir, item.Id + "_" + SanitizeFileName(item.Name) + ".part" + idx); }
    private void CleanupParts(CoreItem item) { if (item == null || item.SegDone == null) return; for (int i = 0; i < item.SegDone.Length; i++) { try { string p = PartPath(item, i); if (File.Exists(p)) File.Delete(p); } catch { } } }

    private void EnsureShortcuts()
    {
        try
        {
            string exe = Assembly.GetExecutingAssembly().Location; if (string.IsNullOrEmpty(exe) || !File.Exists(exe)) return;
            string work = Path.GetDirectoryName(exe);
            string iconFile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "imageres.dll");
            string iconLoc = File.Exists(iconFile) ? (iconFile + ",184") : (exe + ",0");
            List<string> dirs = new List<string> { Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Start Menu\Programs") };
            Type st = Type.GetTypeFromProgID("WScript.Shell"); if (st == null) return;
            object sh = Activator.CreateInstance(st);
            for (int i = 0; i < dirs.Count; i++)
            {
                string d = dirs[i]; if (!Directory.Exists(d)) continue;
                string lnk = Path.Combine(d, "Core Download Manager.lnk"); if (File.Exists(lnk)) continue;
                try
                {
                    object sc = st.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, sh, new object[] { lnk });
                    sc.GetType().InvokeMember("TargetPath", BindingFlags.SetProperty, null, sc, new object[] { exe });
                    sc.GetType().InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, sc, new object[] { work });
                    sc.GetType().InvokeMember("IconLocation", BindingFlags.SetProperty, null, sc, new object[] { iconLoc });
                    sc.GetType().InvokeMember("Description", BindingFlags.SetProperty, null, sc, new object[] { "Core Download Manager - Q_E7" });
                    sc.GetType().InvokeMember("Save", BindingFlags.InvokeMethod, null, sc, null);
                }
                catch { }
            }
        }
        catch { }
    }

    private void SaveSettings() { try { File.WriteAllText(SettingsPath, CurrentThemeIdx + "\t" + CurrentLang + "\t" + DefaultThreads + "\t" + (UseCustomHex ? "1" : "0") + "\t" + CustomBaseMode + "\t" + CustomAccentHex + "\t" + (StartWithWindows ? "1" : "0") + "\t" + (WatchClipboard ? "1" : "0") + "\t" + (MinimizeToTray ? "1" : "0") + "\t" + BufferKb + "\t" + MaxRetries + "\t" + B64E(DefaultSaveDir), Encoding.UTF8); } catch { } }
    private void LoadSettings()
    {
        try
        {
            if (!File.Exists(SettingsPath)) return;
            string[] p = File.ReadAllText(SettingsPath, Encoding.UTF8).Split('\t');
            if (p.Length >= 3) { int.TryParse(p[0], out CurrentThemeIdx); CurrentLang = p[1]; int dt; if (int.TryParse(p[2], out dt) && dt >= 1 && dt <= 64) DefaultThreads = dt; }
            if (p.Length >= 6) { UseCustomHex = (p[3] == "1"); CustomBaseMode = p[4]; CustomAccentHex = p[5]; }
            if (p.Length >= 8) { StartWithWindows = (p[6] == "1"); WatchClipboard = (p[7] == "1"); }
            if (p.Length >= 12) { MinimizeToTray = (p[8] == "1"); int bk; if (int.TryParse(p[9], out bk)) BufferKb = bk; int mr; if (int.TryParse(p[10], out mr)) MaxRetries = mr; string sd = B64D(p[11]); if (!string.IsNullOrEmpty(sd)) DefaultSaveDir = sd; }
        }
        catch { }
    }

    private static string B64E(string s) { return Convert.ToBase64String(Encoding.UTF8.GetBytes(s ?? "")); }
    private static string B64D(string s) { try { return Encoding.UTF8.GetString(Convert.FromBase64String(s)); } catch { return ""; } }

    private void SaveHistory()
    {
        try
        {
            List<string> lines = new List<string>();
            lock (ItemsLock)
            {
                for (int i = 0; i < Items.Count; i++)
                {
                    CoreItem it = Items[i];
                    lines.Add(it.Id + "\t" + (it.Status ?? "paused") + "\t" + B64E(it.Name) + "\t" + B64E(it.Url) + "\t" + (it.Category ?? "other") + "\t" + B64E(it.SaveDir) + "\t" + B64E(it.SavePath) + "\t" + it.TotalBytes + "\t" + Interlocked.Read(ref it.DownloadedBytes) + "\t" + it.Threads);
                }
            }
            File.WriteAllLines(HistoryPath, lines.ToArray(), Encoding.UTF8);
        }
        catch { }
    }

    private void LoadHistory()
    {
        int maxId = 0; HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            if (File.Exists(HistoryPath))
            {
                string[] lines = File.ReadAllLines(HistoryPath, Encoding.UTF8);
                lock (ItemsLock)
                {
                    for (int i = 0; i < lines.Length; i++)
                    {
                        string[] p = lines[i].Split('\t'); if (p.Length < 10) continue;
                        int id; if (!int.TryParse(p[0], out id)) continue; if (id > maxId) maxId = id;
                        CoreItem it = new CoreItem(); it.Id = id;
                        it.Status = (p[1] == "downloading" || p[1] == "retrying") ? "paused" : p[1];
                        it.Name = B64D(p[2]); it.Url = B64D(p[3]); it.Category = p[4];
                        it.SaveDir = B64D(p[5]); it.SavePath = B64D(p[6]);
                        long.TryParse(p[7], out it.TotalBytes);
                        long dl; long.TryParse(p[8], out dl); it.DownloadedBytes = dl;
                        int th; if (!int.TryParse(p[9], out th) || th < 1) th = 8; it.Threads = th;
                        it.Error = ""; it.LastSampleBytes = dl; it.LastSampleTime = DateTime.UtcNow;
                        it.Mirrors.Add(new CoreMirror { Url = it.Url, PingMs = -1, Active = true });
                        Items.Add(it); if (!string.IsNullOrEmpty(it.Name)) seen.Add(it.Name);
                    }
                }
            }
            if (Directory.Exists(DefaultSaveDir))
            {
                string[] onDisk = Directory.GetFiles(DefaultSaveDir);
                lock (ItemsLock)
                {
                    for (int i = 0; i < onDisk.Length; i++)
                    {
                        string fp = onDisk[i]; string fn = Path.GetFileName(fp);
                        if (fn.IndexOf(".coredm.part", StringComparison.OrdinalIgnoreCase) >= 0 || seen.Contains(fn)) continue;
                        FileInfo fi = new FileInfo(fp); maxId++;
                        CoreItem it = new CoreItem { Id = maxId, Name = fn, Url = "local://" + fn, Category = GuessCategory(fn), SaveDir = DefaultSaveDir, SavePath = fp, Status = "completed", TotalBytes = fi.Length, DownloadedBytes = fi.Length, Threads = 8, Error = "", LastSampleBytes = fi.Length, LastSampleTime = DateTime.UtcNow };
                        it.Mirrors.Add(new CoreMirror { Url = it.Url, PingMs = -1, Active = true });
                        Items.Add(it); seen.Add(fn);
                    }
                }
            }
            if (maxId >= NextId) NextId = maxId + 1; SaveHistory();
        }
        catch { }
    }

    private static string SafeJoinPath(string dir, string name)
    {
        string fullDir = Path.GetFullPath(dir);
        string candidate = Path.GetFullPath(Path.Combine(fullDir, SanitizeFileName(name)));
        return candidate.StartsWith(fullDir, StringComparison.OrdinalIgnoreCase) ? candidate : Path.Combine(fullDir, "download.bin");
    }
    private static string SanitizeFileName(string name)
    {
        if (string.IsNullOrEmpty(name)) return "download.bin";
        name = Path.GetFileName(name);
        foreach (char c in Path.GetInvalidFileNameChars()) name = name.Replace(c, '_');
        name = name.Replace("..", "_").Trim().Trim('.');
        return string.IsNullOrEmpty(name) ? "download.bin" : name;
    }
    private static string GuessFileName(string url) { try { string n = Path.GetFileName(new Uri(url).LocalPath); if (!string.IsNullOrEmpty(n)) return SanitizeFileName(Uri.UnescapeDataString(n)); } catch { } return "download_" + DateTime.Now.ToString("HHmmss") + ".bin"; }
    private static string GuessCategory(string name)
    {
        string l = (name ?? "").ToLowerInvariant();
        if (l.EndsWith(".exe") || l.EndsWith(".msi") || l.EndsWith(".iso") || l.EndsWith(".dmg") || l.EndsWith(".apk")) return "program";
        if (l.EndsWith(".zip") || l.EndsWith(".rar") || l.EndsWith(".7z") || l.EndsWith(".tar") || l.EndsWith(".gz")) return "archive";
        if (l.EndsWith(".mp4") || l.EndsWith(".mkv") || l.EndsWith(".avi") || l.EndsWith(".mov") || l.EndsWith(".webm")) return "video";
        if (l.EndsWith(".mp3") || l.EndsWith(".flac") || l.EndsWith(".wav") || l.EndsWith(".ogg") || l.EndsWith(".m4a")) return "audio";
        if (l.EndsWith(".pdf") || l.EndsWith(".doc") || l.EndsWith(".docx") || l.EndsWith(".txt") || l.EndsWith(".csv") || l.EndsWith(".xlsx")) return "doc";
        return "other";
    }
}

public static class CoreDMNativeApp
{
    private static Mutex appMutex;
    [STAThread]
    [DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr dpiContext);

    public static void Main(string[] args)
    {
        // Enable native Per-Monitor V2 DPI sharpness (prevents blurry Windows scaling!)
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); }
        catch { try { SetProcessDPIAware(); } catch { } }

        bool created;
        appMutex = new Mutex(true, @"Local\CoreDownloadManager_Q_E7", out created);
        if (!created) { MessageBox.Show("Core Download Manager is already running in the system tray.", "Core Download Manager", MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
        bool min = false;
        if (args != null) for (int i = 0; i < args.Length; i++) if (args[i] == "--minimized") min = true;
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new MainForm(min));
    }
}

'@
Set-Content -Path $csFile -Value $code -Encoding UTF8

& $csc /nologo /target:winexe /optimize+ /r:System.Windows.Forms.dll /r:System.Drawing.dll /out:$exeFile $csFile
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $exeFile)) {
    Write-Host "[ERROR] Compilation failed." -ForegroundColor Red
    exit 1
}
Remove-Item $csFile -Force -ErrorAction SilentlyContinue

try {
    $cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert -ErrorAction SilentlyContinue |
            Where-Object { $_.Subject -like "*Core Download Manager (Q_E7)*" } | Select-Object -First 1
    if (-not $cert) {
        $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject "CN=Core Download Manager (Q_E7)" -CertStoreLocation "Cert:\CurrentUser\My" -NotAfter (Get-Date).AddYears(5)
    }
    if ($cert) { Set-AuthenticodeSignature -FilePath $exeFile -Certificate $cert | Out-Null }
} catch {}

Copy-Item -Path $exeFile -Destination $deskExe -Force

$ws = New-Object -ComObject WScript.Shell
$iconFile = Join-Path $env:SystemRoot "System32\imageres.dll"
$iconLoc  = if (Test-Path $iconFile) { "$iconFile,184" } else { "$exeFile,0" }
foreach ($d in @($DesktopDir, (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"))) {
    if ($d -and (Test-Path $d)) {
        try {
            $sc = $ws.CreateShortcut((Join-Path $d "Core Download Manager.lnk"))
            $sc.TargetPath = $exeFile
            $sc.WorkingDirectory = $InstallDir
            $sc.IconLocation = $iconLoc
            $sc.Description = "Core Download Manager - Copyright 2026 Q_E7"
            $sc.Save()
        } catch {}
    }
}

$kb = [Math]::Round((Get-Item $exeFile).Length / 1KB, 1)
Write-Host "[OK] Built modern native EXE: $exeFile ($kb KB)" -ForegroundColor Green
Write-Host "[OK] Desktop EXE            : $deskExe" -ForegroundColor Green
Start-Process $exeFile
