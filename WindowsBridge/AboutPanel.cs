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
    static Phrase ThirdPartyNotices() {
        using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("ScreenPilot.ThirdPartyNotices.txt")) {
            if(stream==null) return Words.NoticesMissing;
            using(var reader=new StreamReader(stream)) {
                var all=reader.ReadToEnd().Replace("\r\n","\n");
                int english=all.IndexOf("ScreenPilot third-party notices",StringComparison.Ordinal);
                int license=all.IndexOf("MIT License\n",StringComparison.Ordinal);
                // Retain the original license in both languages. On an unexpected
                // resource format show the entire file instead of omitting it.
                if(english<=0 || license<english) return new Phrase(all,all);
                return new Phrase((all.Substring(0,english)+all.Substring(license)).Replace("\n","\r\n"),
                    all.Substring(english).Replace("\n","\r\n"));
            }
        }
    }
    static void PopulateAbout(FlowLayoutPanel panel,Translations ui) {
        panel.Controls.Add(ui.Caption(new Label { AutoSize=true,Font=new Font("Segoe UI",18,FontStyle.Bold),Margin=new Padding(0,0,0,12) },Words.Brand));
        panel.Controls.Add(ui.Caption(new Label { AutoSize=true },Words.Version.With(ProductVersion)));
        panel.Controls.Add(ui.Caption(new Label { AutoSize=true,MaximumSize=new Size(580,0),Margin=new Padding(0,4,0,12) },Words.Summary));
        panel.Controls.Add(ui.Caption(new Label { AutoSize=true,Margin=new Padding(0,0,0,8) },Words.Copyright));
        const string project="https://github.com/QiushanHuang/ScreenPilot";
        var link=ui.Caption(new LinkLabel { AutoSize=true,LinkColor=Color.FromArgb(13,110,87),Margin=new Padding(0,0,0,18) },Words.Project);
        link.LinkClicked+=delegate {
            try { using(Process.Start(new ProcessStartInfo(project) { UseShellExecute=true })) { } }
            catch { MessageBox.Show(Words.BrowserFailure.With(project),Words.App,MessageBoxButtons.OK,MessageBoxIcon.Information); }
        };
        panel.Controls.Add(ui.Name(link,Words.OpenProject));
        panel.Controls.Add(ui.Caption(new Label { AutoSize=true,Font=new Font("Segoe UI",11,FontStyle.Bold) },Words.Notices));
        var notices=new TextBox { Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Vertical,Width=580,Height=180,BorderStyle=BorderStyle.FixedSingle,BackColor=Color.White,WordWrap=true };
        panel.Controls.Add(ui.Name(ui.Caption(notices,ThirdPartyNotices()),Words.Notices));
    }
}
