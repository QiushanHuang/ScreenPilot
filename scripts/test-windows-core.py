"""Exercise the Windows production core without Win32 hardware or any remote endpoint."""
from pathlib import Path
import os
import shutil
import subprocess

root = Path(__file__).resolve().parents[1]
main = (root / 'WindowsBridge/ScreenPilotBridge.cs').read_text(encoding='utf-8')
local = (root / 'WindowsBridge/LocalControlPanel.cs').read_text(encoding='utf-8')
language = (root / 'WindowsBridge/Localization.cs').read_text(encoding='utf-8')
work = root / '.build/windows-core-tests'
work.mkdir(parents=True, exist_ok=True)


def section(source, first, last):
    return source[source.index(first):source.index(last, source.index(first))]


parts = [
    language.split('public static partial class ScreenPilotBridge {', 1)[1].rsplit('}', 1)[0],
    section(local, '    sealed class Translations : IDisposable', '        public ToolStripItem Menu') + '    }',
    section(local, '    sealed class StatusLabel:Label', '    // App-owned action buttons'),
    section(main, '    sealed class Settings', '    [StructLayout'),
    section(main, '    static string Hex', '    static void LoadNonces'),
    section(main, '    sealed class AdapterWait', '    static volatile string ActiveListenIP'),
    section(local, '    static void ResetArrival()', '    [StructLayout'),
    section(local, '    static void TestArrivalRules', '    static Icon BrandIcon'),
    section(main, '    static void SelfTest()', '    [STAThread]'),
]

prefix = """using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
class CoreTests {
    static readonly Dictionary<string,long> Nonces=new Dictionary<string,long>();
    static readonly object ArrivalLock=new object();
    static string ArrivalID=Guid.NewGuid().ToString("N");
    static long ArrivalTime;
"""
tests = r"""
    // Only the text and accessible name setters are needed to exercise the live
    // bindings. No WinForms window, registry, real config or monitor is opened.
    class Control { public string Text,AccessibleName; }
    class Label:Control { }
    static void TestLanguage() {
        foreach(string system in new string[] { "zh-CN","zh-Hans","zh-TW","zh-Hant-HK","ZH","zh-SG" })
            if(!AppLanguage.UsesChinese("system",system)) throw new Exception("Chinese locale not matched");
        foreach(string system in new string[] { "en-US","fr-FR","ja-JP","zhx","",null })
            if(AppLanguage.UsesChinese("system",system)) throw new Exception("Non-Chinese locale not in English");
        if(AppLanguage.UsesChinese("en","zh-CN") || !AppLanguage.UsesChinese("zh-Hans","en-US"))
            throw new Exception("Explicit language lost to system locale");
        var scratch=Directory.CreateTempSubdirectory("ScreenPilot-language-");
        try {
            string dir=scratch.FullName,config=Path.Combine(dir,"settings.ini"),preference=Path.Combine(dir,"language.txt");
            const string original="legacy configuration fixture\r\nauto=True\r\ntrigger=both\r\n";
            File.WriteAllText(config,original);
            AppLanguage.Load(dir);
            if(AppLanguage.Mode!="system" || File.Exists(preference))
                throw new Exception("Reading legacy settings changed user data");
            var address=new Control { Text="192.168.1.2" };
            var caption=new Label();
            var status=new StatusLabel { Message=Words.DeviceStatus.With(Words.Connected,Words.Unselected) };
            using(var main=new Translations())
            using(var dialog=new Translations()) {
                main.Caption(caption,Words.PairTitle);
                main.Bind(status.RefreshLanguage);
                dialog.Name(address,Words.MacAddress);
                address.Text="192.168.1."; // an unfinished edit in a modal pairing dialog
                if(!AppLanguage.TryChange(dir,"zh-Hans") || caption.Text!=Words.PairTitle.Chinese ||
                    address.AccessibleName!=Words.MacAddress.Chinese || address.Text!="192.168.1." ||
                    status.Text!="键盘：已连接   鼠标：未选择")
                    throw new Exception("Chinese refresh lost the draft or status");
                Func<string,bool> ours=path=>File.ReadAllText(path)=="existing";
                string shortcut=AppLanguage.ShortcutPath(dir,ours);
                if(Path.GetFileName(shortcut)!="屏幕管家.lnk") throw new Exception("Chinese shortcut label");
                if(!AppLanguage.TryChange(dir,"en") || File.ReadAllText(preference)!="en" ||
                    caption.Text!=Words.PairTitle.English || address.AccessibleName!=Words.MacAddress.English ||
                    address.Text!="192.168.1." || status.Text!="Keyboard: Connected    Mouse: Not selected")
                    throw new Exception("English refresh lost the draft or status");
                string english=AppLanguage.ShortcutPath(dir,ours);
                if(Path.GetFileName(english)!="ScreenPilot.lnk") throw new Exception("English shortcut label");
                File.WriteAllText(shortcut,"other app");
                if(AppLanguage.ShortcutPath(dir,ours)!=english) throw new Exception("An unrelated Chinese shortcut was selected");
                File.WriteAllText(english,"other app");
                try {
                    AppLanguage.ShortcutPath(dir,ours);
                    throw new Exception("An unrelated English shortcut would be overwritten");
                } catch(UserMessage) {}
                File.WriteAllText(shortcut,"existing");
                if(AppLanguage.ShortcutPath(dir,ours)!=shortcut) throw new Exception("Legacy shortcut would be duplicated");
                // A file in place of the settings directory forces a write error
                // even under elevated test runners.
                if(AppLanguage.TryChange(config,"zh-Hans") || AppLanguage.TryChange(dir,"unknown") ||
                    AppLanguage.Mode!="en" || File.ReadAllText(preference)!="en" || caption.Text!=Words.PairTitle.English)
                    throw new Exception("A failed language update modified an active preference");
            }
            File.WriteAllText(preference,"zh-Hans");
            AppLanguage.Load(dir);
            if(!AppLanguage.Chinese || caption.Text!=Words.PairTitle.English)
                throw new Exception("Restart failed or a disposed binding was still subscribed");
            if(!AppLanguage.TryChange(dir,"system") || File.ReadAllText(preference)!="system")
                throw new Exception("System preference did not persist");
            File.WriteAllText(preference,"unknown");
            AppLanguage.Load(dir);
            if(AppLanguage.Mode!="system" || File.ReadAllText(config)!=original || File.ReadAllText(preference)!="unknown")
                throw new Exception("Unknown preference did not fall back safely");
        } finally { scratch.Delete(true); }
        Console.WriteLine("Language selection, live bindings, draft retention, restart and save failure passed.");
    }
    static InputDevice Device(string suffix,bool keyboard) {
        return new InputDevice { ID="VID_0001&PID_0002#"+suffix,Keyboard=keyboard };
    }
    static void TestPicker() {
        var baseline=InputDevice.ForPicker(new List<InputDevice> { Device("B",false),Device("A",true) },null);
        if(baseline[0].Label!="VID_0001 PID_0002 · 4ddcfd2e" || baseline[1].Label!="VID_0001 PID_0002 · b59037af")
            throw new Exception("Input labels changed");
        for(int n=0;n<120;n++) {
            var same=new List<InputDevice> { Device("A",true),Device("B",false) };
            if(n%2==1) same.Reverse();
            if(InputDevice.ForPicker(same,baseline)!=baseline || same[0].Label!=null || same[1].Label!=null)
                throw new Exception("Identical interfaces rebuilt picker labels");
        }
        var role=new List<InputDevice> { Device("A",false),Device("B",false) };
        var path=new List<InputDevice> { Device("A",true),Device("C",false) };
        if(InputDevice.ForPicker(role,baseline)==baseline || InputDevice.ForPicker(path,baseline)==baseline ||
            InputDevice.ForPicker(new List<InputDevice>(),baseline).Count!=0)
            throw new Exception("Removed or changed interface reused stale picker data");
        Console.WriteLine("USB picker reused 120 unchanged snapshots and detected role/path/removal changes.");
    }
    static void TestExport() {
        var scratch=Directory.CreateTempSubdirectory("ScreenPilot-test-");
        try {
            var output=Path.Combine(scratch.FullName,"report.txt");
            Action<TextWriter> header=w=>w.WriteLine("Test");
            ExportReport(scratch.FullName,output,header);
            try {
                ExportReport(scratch.FullName,output,w=> { w.WriteLine("partial"); throw new IOException("test failure"); });
                throw new Exception("Export swallowed a failed write");
            } catch(IOException) {}
            if(File.ReadAllText(output)!="Test"+Environment.NewLine || scratch.GetFiles().Length!=1)
                throw new Exception("Failed export left a partial file or changed the previous report");
            File.WriteAllText(Path.Combine(scratch.FullName,"settings.ini"),"must not be exported");
            var log=Path.Combine(scratch.FullName,"events-2026-01-01.log");
            var content=new string('x',8191)+"屏幕"+new string('y',4*1024*1024);
            File.WriteAllText(log,content);
            using(var active=new FileStream(log,FileMode.Append,FileAccess.Write,FileShare.Read)) {
                long start=GC.GetAllocatedBytesForCurrentThread();
                ExportReport(scratch.FullName,output,header);
                long allocated=GC.GetAllocatedBytesForCurrentThread()-start;
                if(allocated>1024*1024) throw new Exception("Export allocated too much memory for a large log");
                Console.WriteLine("Export streamed {0} bytes with {1} managed bytes allocated on this thread.",active.Length,allocated);
            }
            var expected="Test"+Environment.NewLine+"--- "+Path.GetFileName(log)+Environment.NewLine+content+Environment.NewLine;
            if(File.ReadAllText(output)!=expected) throw new Exception("Unexpected or incomplete report");
        } finally { scratch.Delete(true); }
    }
    // Local loopback only. No protocol service, credentials or DDC commands.
    static void TestListener() {
        using(var activity=new AdapterWait()) {
            for(int iteration=0;iteration<3;iteration++) {
                var listener=new TcpListener(IPAddress.Loopback,0);
                listener.Start(1);
                try {
                    activity.AddressChanged(null,EventArgs.Empty);
                    if(activity.Next(listener)!=null) throw new Exception("Address change treated as a client");
                    using(var peer=new TcpClient()) {
                        peer.Connect(IPAddress.Loopback,((IPEndPoint)listener.LocalEndpoint).Port);
                        using(var accepted=activity.Next(listener)) {
                            if(accepted==null) throw new Exception("Missed local arrival after NIC change");
                        }
                    }
                    activity.AddressChanged(null,EventArgs.Empty);
                    if(activity.Next(listener)!=null) throw new Exception("Stale client after rebind");
                } finally {
                    activity.Stop(listener);
                }
            }
        }
        Console.WriteLine("Listener change, pending accept and rebind passed on loopback.");
    }
    static void Main() { SelfTest();TestLanguage();TestPicker();TestExport();TestListener(); }
}
"""
(work / 'Program.cs').write_text(prefix + '\n'.join(parts) + tests, encoding='utf-8')
(work / 'Tests.csproj').write_text('<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net8.0</TargetFramework><OutputType>Exe</OutputType><NoWarn>0649</NoWarn></PropertyGroup></Project>', encoding='utf-8')
dotnet = os.environ.get('DOTNET_HOST_PATH') or shutil.which('dotnet') or str(root / '.build/windows-tools/dotnet/dotnet')
subprocess.run([dotnet, 'run', '--project', str(work / 'Tests.csproj'), '-c', 'Release'], check=True, timeout=120)
