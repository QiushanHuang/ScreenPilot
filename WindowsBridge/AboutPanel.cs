using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

public static partial class ScreenPilotBridge {
    static string ProductVersion {
        get { var version=Assembly.GetExecutingAssembly().GetName().Version;return version.Major+"."+version.Minor+"."+version.Build; }
    }
    static string ThirdPartyNotices() {
        using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("ScreenPilot.ThirdPartyNotices.txt")) {
            if(stream==null) return "许可信息未包含在此构建中。";
            using(var reader=new StreamReader(stream)) return reader.ReadToEnd();
        }
    }
    static void PopulateAbout(FlowLayoutPanel panel) {
        panel.Controls.Add(new Label { Text="屏幕管家 · ScreenPilot",AutoSize=true,Font=new Font("Segoe UI",18,FontStyle.Bold),Margin=new Padding(0,0,0,12) });
        panel.Controls.Add(new Label { Text="Windows 伴侣  "+ProductVersion,AutoSize=true });
        panel.Controls.Add(new Label { Text="本机切换共享显示器的输入源，配对 Mac 后可使用 USB 联动。",AutoSize=true,MaximumSize=new Size(580,0),Margin=new Padding(0,4,0,12) });
        panel.Controls.Add(new Label { Text="开发与版权：QiushanHuang\n© 2026 QiushanHuang",AutoSize=true,Margin=new Padding(0,0,0,8) });
        const string project="https://github.com/QiushanHuang/ScreenPilot";
        var link=new LinkLabel { Text="在 GitHub 查看使用说明和更新",AccessibleName="在浏览器打开 ScreenPilot 项目",AutoSize=true,LinkColor=Color.FromArgb(13,110,87),Margin=new Padding(0,0,0,18) };
        link.LinkClicked+=delegate {
            try { using(Process.Start(new ProcessStartInfo(project) { UseShellExecute=true })) { } }
            catch { MessageBox.Show("无法打开浏览器。请访问 "+project, "屏幕管家",MessageBoxButtons.OK,MessageBoxIcon.Information); }
        };
        panel.Controls.Add(link);
        panel.Controls.Add(new Label { Text="第三方说明与许可",AutoSize=true,Font=new Font("Segoe UI",11,FontStyle.Bold) });
        panel.Controls.Add(new TextBox { Text=ThirdPartyNotices(),AccessibleName="第三方说明与许可",Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Vertical,Width=580,Height=180,BorderStyle=BorderStyle.FixedSingle,BackColor=Color.White,WordWrap=true });
    }
}
