"""Exercise the Windows production core without Win32 hardware or any remote endpoint."""
from pathlib import Path
import os
import shutil
import subprocess

root = Path(__file__).resolve().parents[1]
main = (root / 'WindowsBridge/ScreenPilotBridge.cs').read_text(encoding='utf-8')
local = (root / 'WindowsBridge/LocalControlPanel.cs').read_text(encoding='utf-8')
work = root / '.build/windows-core-tests'
work.mkdir(parents=True, exist_ok=True)


def section(source, first, last):
    return source[source.index(first):source.index(last, source.index(first))]


parts = [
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
    static void Main() { SelfTest();TestPicker();TestExport();TestListener(); }
}
"""
(work / 'Program.cs').write_text(prefix + '\n'.join(parts) + tests, encoding='utf-8')
(work / 'Tests.csproj').write_text('<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net8.0</TargetFramework><OutputType>Exe</OutputType><NoWarn>0649</NoWarn></PropertyGroup></Project>', encoding='utf-8')
dotnet = os.environ.get('DOTNET_HOST_PATH') or shutil.which('dotnet') or str(root / '.build/windows-tools/dotnet/dotnet')
subprocess.run([dotnet, 'run', '--project', str(work / 'Tests.csproj'), '-c', 'Release'], check=True, timeout=120)
