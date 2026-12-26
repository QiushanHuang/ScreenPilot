using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

public static partial class ScreenPilotBridge {
    static readonly object LogLock=new object();
    static readonly int LogProcessID=CurrentProcessID();
    static int CurrentProcessID() {
        using(var process=Process.GetCurrentProcess()) return process.Id;
    }
    static readonly SwitchGate switches=new SwitchGate();
    static readonly Stopwatch switchClock=Stopwatch.StartNew();
    static event Action PanelChanged;
    static volatile string networkStatus="网络未启用";
    static string NetworkStatus {
        get { return networkStatus; }
        set {
            if(networkStatus==value) return;
            networkStatus=value;
            NotifyPanel();
        }
    }
    static void NotifyPanel() {
        var handler=PanelChanged;
        if(handler!=null) handler();
    }
    static void Log(string kind,string detail) {
        lock(LogLock) try {
            Directory.CreateDirectory(ConfigDir);
            string clean=(detail??"").Replace("\r"," ").Replace("\n"," ").Replace("\t"," ");
            var now=DateTime.UtcNow;
            File.AppendAllText(Path.Combine(ConfigDir,"events-"+now.ToString("yyyy-MM-dd")+".log"),now.ToString("o")+"\tpid="+LogProcessID+"\t"+kind+"\t"+clean+Environment.NewLine);
        } catch {}
    }
    static void Save(Settings s) {
        Directory.CreateDirectory(ConfigDir);
        if(String.IsNullOrEmpty(s.ProtectedKey) && s.Key.Length==32) s.ProtectedKey=Convert.ToBase64String(System.Security.Cryptography.ProtectedData.Protect(s.Key,null,System.Security.Cryptography.DataProtectionScope.CurrentUser));
        string temp=ConfigFile+".tmp";
        File.WriteAllLines(temp,new string[] { "listen="+(s.ListenIP??""),"mac="+(s.MacIP??""),"device="+Convert.ToBase64String(Encoding.UTF8.GetBytes(s.DeviceID)),"description="+Convert.ToBase64String(Encoding.UTF8.GetBytes(s.Description)),"protectedKey="+s.ProtectedKey,"network="+s.NetworkEnabled,"auto="+s.AutoEnabled,"trigger="+s.TriggerMode,"keyboard="+Convert.ToBase64String(Encoding.UTF8.GetBytes(s.KeyboardID)),"mouse="+Convert.ToBase64String(Encoding.UTF8.GetBytes(s.MouseID)) });
        if(File.Exists(ConfigFile)) File.Replace(temp,ConfigFile,null);else File.Move(temp,ConfigFile);
    }
    static Settings SetupLocal() {
        var screens=Screens();
        try {
            using(var icon=BrandIcon())
            using(var form=new Form { Icon=icon, Text="欢迎使用屏幕管家",ClientSize=new Size(580,220),StartPosition=FormStartPosition.CenterScreen,Font=new Font("Segoe UI",10),FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=false }) {
                var text=new Label { Text="选择同时连接 Mac HDMI 1 和 Windows HDMI 2 的显示器",Left=20,Top=25,Width=540,Height=42 };
                var choice=new ComboBox { Left=20,Top=70,Width=540,DropDownStyle=ComboBoxStyle.DropDownList,AccessibleName="共享显示器" };
                foreach(var screen in screens) choice.Items.Add(screen.Physical.Description+" · "+screen.Device);
                if(screens.Count==1) choice.SelectedIndex=0;
                var note=new Label { Text="请先在显示器菜单中开启 DDC/CI。保存选择不会切换输入源。",Left=20,Top=110,Width=540,Height=42,ForeColor=Color.DimGray };
                var cancel=new Button { Text="取消",Left=310,Top=160,Width=105,Height=32,DialogResult=DialogResult.Cancel };
                var ok=new Button { Text="开始使用",Left=430,Top=160,Width=130,Height=32,DialogResult=DialogResult.OK,Enabled=choice.SelectedIndex>=0 };
                choice.SelectedIndexChanged+=delegate { ok.Enabled=choice.SelectedIndex>=0; };
                if(screens.Count==0) text.Text="未找到可控制的显示器。请接好视频线、唤醒显示器后重新打开软件。";
                form.Controls.AddRange(new Control[]{text,choice,note,cancel,ok});form.AcceptButton=ok;form.CancelButton=cancel;
                if(form.ShowDialog()!=DialogResult.OK) return null;
                var selected=screens[choice.SelectedIndex];
                int matches=0;foreach(var item in screens) if(item.ID==selected.ID && item.Physical.Description==selected.Physical.Description) matches++;
                if(matches!=1) throw new Exception("显示器身份不唯一，请检查连接后重试。");
                var settings=new Settings { ListenIP="",MacIP="",DeviceID=selected.ID,Description=selected.Physical.Description,Key=new byte[0],NetworkEnabled=false };
                Save(settings);return settings;
            }
        } finally { Close(screens); }
    }
    static void ResetArrival() {
        // A new ID with a zero timestamp establishes a baseline. A recent
        // arrival from the previous selection must never cross a settings change.
        lock(ArrivalLock) { ArrivalID=Guid.NewGuid().ToString("N");ArrivalTime=0; }
    }
    sealed class ArrivalGate {
        bool initialized;
        int previous,pending;
        double changed,lastFire=-100;
        public bool Pending { get { return pending!=0; } }
        public void Reset() { initialized=false; pending=0; }
        public bool Observe(bool keyboard,bool mouse,string mode,bool enabled,double now) {
            // Only changes to eligible interfaces participate in settling. A receiver
            // can expose its keyboard and mouse a few hundred milliseconds apart.
            int present=(keyboard?1:0)|(mouse?2:0);
            if(mode=="keyboard") present &= 1;
            if(mode=="mouse") present &= 2;
            if(mode=="both" && present!=3) present=0;
            int added=present & ~previous;
            previous=present;
            if(!initialized || !enabled) {
                initialized=true;pending=0;return false;
            }
            pending &= present;
            if(added!=0) { pending |= added;changed=now; }
            if(!Pending || now-changed<1) return false;
            pending=0;
            if(now-lastFire<5) return false;
            lastFire=now;return true;
        }
    }
    // Both network and local requests use one monotonic cooldown. The UI reads
    // the same deadline as the worker without holding a lock during file I/O.
    sealed class SwitchGate {
        readonly object sync=new object();
        bool running;
        long next;
        public bool Begin(long now) {
            lock(sync) {
                if(running || now<next) return false;
                running=true;return true;
            }
        }
        public void Finish(long now) {
            lock(sync) { running=false;next=now+5000; }
        }
        public bool IsRunning(long now,out int remaining) {
            lock(sync) {
                remaining=(int)Math.Max(0,next-now);
                return running;
            }
        }
    }
    // One-shot UI timer. Windows device broadcasts take the fast path. A sparse
    // safety scan covers drivers that update the Raw Input list without a broadcast.
    sealed class InputScanPlan {
        const int FallbackMs=5000;
        long next=long.MaxValue,settle=long.MaxValue;
        int revision,scanningRevision;
        bool active,running;
        public static bool CanSwitch(bool automatic,bool serviceReady,bool localOnly,bool restart) {
            return automatic && serviceReady && !localOnly && !restart;
        }
        public void Configure(bool needed,long now,bool refresh) {
            if(active==needed && !refresh) return;
            active=needed;
            revision++;
            next=active ? now : long.MaxValue;
            settle=long.MaxValue;
        }
        public void DeviceChanged(long now) {
            if(!active) return;
            revision++;
            next=Math.Min(next,now+125);
            // Re-read after PnP settles even if the first list did not change.
            settle=now+1200;
        }
        public int Delay(long now) {
            if(!active || running) return 0;
            return (int)Math.Max(1,Math.Min(next,settle)-now);
        }
        public bool Begin(long now,out int ticket) {
            ticket=revision;
            if(!active || running || now<Math.Min(next,settle)) return false;
            running=true;scanningRevision=ticket;
            if(next<=now) next=long.MaxValue;
            if(settle<=now) settle=long.MaxValue;
            return true;
        }
        public bool Current(int ticket) { return active && ticket==revision; }
        public void Finish(long now,bool pending,long baselineAt=0) {
            running=false;
            if(!active || scanningRevision!=revision) return;
            if(!pending) next=long.MaxValue;
            if(baselineAt>0) next=Math.Min(next,baselineAt);
            // A late-device check just after one second can also confirm an arrival.
            bool canShare=settle>=now+1000 && settle<=now+1200;
            next=Math.Min(next,now+(pending && !canShare?1020:FallbackMs));
        }
    }
    sealed class InputDevice {
        public string ID,Label;
        public bool Keyboard;
        static int Compare(InputDevice a,InputDevice b) {
            int order=String.CompareOrdinal(a.ID,b.ID);
            return order==0?a.Keyboard.CompareTo(b.Keyboard):order;
        }
        // The picker keeps its last complete list. Matching uses the full Raw Input
        // path and role, never the short label. Driver enumeration order can vary.
        public static List<InputDevice> ForPicker(List<InputDevice> fresh,List<InputDevice> previous) {
            fresh.Sort(Compare);
            if(previous!=null && previous.Count==fresh.Count) {
                int i=0;
                while(i<fresh.Count && Compare(previous[i],fresh[i])==0) i++;
                if(i==fresh.Count) return previous;
            }
            if(fresh.Count==0) return fresh;
            using(var hash=System.Security.Cryptography.SHA256.Create()) {
                foreach(var d in fresh) {
                    string path=d.ID;
                    string shortID=Hex(hash.ComputeHash(Encoding.UTF8.GetBytes(path))).Substring(0,8);
                    d.Label=path.Substring(path.IndexOf("VID_",StringComparison.Ordinal),8)+" "+
                        path.Substring(path.IndexOf("PID_",StringComparison.Ordinal),8)+" · "+shortID;
                }
            }
            return fresh;
        }
    }
    // Write a complete report beside its destination before replacing anything.
    // The UI and the log writer must remain available during a large export.
    static void ExportReport(string folder,string destination,Action<TextWriter> writeHeader) {
        string temp=Path.Combine(Path.GetDirectoryName(Path.GetFullPath(destination)),Path.GetRandomFileName());
        bool created=false;
        try {
            using(var stream=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None)) {
                created=true;
                using(var writer=new StreamWriter(stream)) {
                    writeHeader(writer);
                    var buffer=new char[8192];
                    foreach(string path in Directory.EnumerateFiles(folder,"events-*.log")) {
                        if(!String.Equals(Path.GetExtension(path),".log",StringComparison.OrdinalIgnoreCase)) continue;
                        writer.WriteLine("--- "+Path.GetFileName(path));
                        using(var log=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete))
                        using(var reader=new StreamReader(log)) {
                            int count;
                            bool newline=true;
                            while((count=reader.Read(buffer,0,buffer.Length))>0) {
                                writer.Write(buffer,0,count);
                                newline=buffer[count-1]=='\n';
                            }
                            if(!newline) writer.WriteLine();
                        }
                    }
                }
            }
            if(File.Exists(destination)) File.Replace(temp,destination,null);
            else File.Move(temp,destination);
            created=false;
        } finally {
            if(created) File.Delete(temp);
        }
    }
    [StructLayout(LayoutKind.Sequential)] struct RawDevice { public IntPtr Handle; public uint Type; }
    [DllImport("user32.dll",SetLastError=true)] static extern uint GetRawInputDeviceList([Out] RawDevice[] list,ref uint count,uint size);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="GetRawInputDeviceInfoW",SetLastError=true)] static extern uint GetRawInputDeviceInfo(IntPtr device,uint command,IntPtr buffer,ref uint size);
    static List<InputDevice> Inputs() {
        var result=new List<InputDevice>(); uint count=0,size=(uint)Marshal.SizeOf(typeof(RawDevice));
        if(GetRawInputDeviceList(null,ref count,size)==uint.MaxValue || count>256) throw new Exception("Device list unavailable");
        if(count==0) return result;
        var list=new RawDevice[count];
        uint actual=GetRawInputDeviceList(list,ref count,size);
        if(actual>list.Length) throw new Exception("Device list changed; observe again");
        for(int i=0;i<actual;i++) {
            if(list[i].Type>1 || list[i].Handle==IntPtr.Zero) continue;
            uint chars=0;
            if(GetRawInputDeviceInfo(list[i].Handle,0x20000007,IntPtr.Zero,ref chars)==uint.MaxValue)
                throw new Exception("Device changed while reading its name");
            if(chars==0 || chars>4096) continue;
            IntPtr buffer=Marshal.AllocHGlobal(((int)chars+1)*2);
            try {
                Marshal.WriteInt16(buffer,(int)chars*2,0);
                if(GetRawInputDeviceInfo(list[i].Handle,0x20000007,buffer,ref chars)==uint.MaxValue)
                    throw new Exception("Device changed while reading its name");
                string path=Marshal.PtrToStringUni(buffer).ToUpperInvariant();
                int vid=path.IndexOf("VID_",StringComparison.Ordinal),pid=path.IndexOf("PID_",StringComparison.Ordinal);
                if(vid<0||pid<0||vid+8>path.Length||pid+8>path.Length) continue;
                result.Add(new InputDevice { ID=path,Keyboard=list[i].Type==1 });
            } finally { Marshal.FreeHGlobal(buffer); }
        }
        return result;
    }
    static void TestArrivalRules() {
        var gate=new ArrivalGate();
        if(gate.Observe(true,true,"either",true,0)||gate.Observe(false,false,"either",true,2)||gate.Observe(false,false,"either",true,4)) throw new Exception("Startup/removal triggered a switch");
        if(gate.Observe(true,false,"keyboard",true,5)||!gate.Observe(true,false,"keyboard",true,6.1)||gate.Observe(true,false,"keyboard",true,10)) throw new Exception("Arrival debounce failed");
        gate.Reset();gate.Observe(false,false,"both",true,20);gate.Observe(true,false,"both",true,21);
        if(gate.Observe(true,false,"both",true,23)) throw new Exception("Both-input rule failed");
        gate.Observe(true,true,"both",true,24);if(!gate.Observe(true,true,"both",true,25.1)) throw new Exception("Both-input arrival missed");

        gate.Reset();gate.Observe(false,false,"keyboard",true,30);
        gate.Observe(true,false,"keyboard",true,31);
        if(gate.Observe(true,true,"keyboard",true,31.5) || !gate.Observe(true,true,"keyboard",true,32.1))
            throw new Exception("The mouse cancelled a pending keyboard arrival");
        gate.Observe(false,false,"either",true,33);gate.Observe(false,true,"either",true,34);
        if(gate.Observe(false,true,"either",true,35.1) || gate.Observe(false,true,"either",true,42))
            throw new Exception("A repeated arrival escaped cooldown");
        gate.Observe(true,true,"either",true,43);gate.Observe(false,true,"either",true,43.2);
        if(gate.Observe(false,true,"either",true,44.1)) throw new Exception("An unplugged device triggered a switch");
        gate.Reset();gate.Observe(false,false,"mouse",true,50);gate.Observe(false,true,"mouse",true,51);
        if(gate.Observe(false,true,"mouse",false,52.1) || gate.Observe(false,true,"mouse",true,55))
            throw new Exception("Disabling did not cancel a pending switch");
        var worker=new SwitchGate();
        int remaining;
        if(!worker.Begin(0) || worker.Begin(9000) || !worker.IsRunning(9000,out remaining))
            throw new Exception("Concurrent switch accepted");
        worker.Finish(9000);
        if(worker.IsRunning(13000,out remaining) || remaining!=1000 || worker.Begin(13999) || !worker.Begin(14000))
            throw new Exception("The UI and worker disagree about the cooldown");
        TestInputScanPlan();
        ArrivalTime=900;var oldArrival=ArrivalID;ResetArrival();
        if(ArrivalID==oldArrival || ArrivalTime!=0) throw new Exception("Stale USB arrival survived a settings change");
    }
    static void TestInputScanPlan() {
        if(InputScanPlan.CanSwitch(false,true,false,false) || InputScanPlan.CanSwitch(true,false,false,false)
            || InputScanPlan.CanSwitch(true,true,true,false) || InputScanPlan.CanSwitch(true,true,false,true)
            || !InputScanPlan.CanSwitch(true,true,false,false))
            throw new Exception("Unexpected USB monitoring outside setup or automation");
        var plan=new InputScanPlan();
        int ticket;
        plan.DeviceChanged(10);
        if(plan.Delay(20)!=0 || plan.Begin(20,out ticket)) throw new Exception("Idle watcher armed");
        plan.Configure(true,0,false);
        int samples=0;
        for(long time=0;time<600000;time+=plan.Delay(time)) {
            if(samples>120 || !plan.Begin(time,out ticket)) throw new Exception("Unexpected fallback schedule");
            samples++;
            plan.Finish(time,false);
        }
        if(samples!=120) throw new Exception("Unexpected steady USB scan frequency");
        if(!plan.Begin(600000,out ticket)) throw new Exception("Fallback stopped");
        plan.Finish(600000,false);
        plan.DeviceChanged(601000);plan.DeviceChanged(601035);plan.DeviceChanged(601090);
        if(plan.Begin(601100,out ticket) || !plan.Begin(601125,out ticket) || plan.Delay(601126)!=0)
            throw new Exception("Device notifications were not coalesced");
        plan.DeviceChanged(601140);
        if(plan.Current(ticket)) throw new Exception("Old hardware snapshot accepted");
        plan.Finish(601150,false);
        if(!plan.Begin(601265,out ticket)) throw new Exception("Device change lost during enumeration");
        plan.Finish(601280,false);
        if(!plan.Begin(602340,out ticket)) throw new Exception("Late interface did not get a settling scan");
        plan.Finish(602350,true);
        if(plan.Begin(603300,out ticket) || !plan.Begin(603370,out ticket)) throw new Exception("Arrival confirmation not scheduled");
        plan.Configure(false,603380,false);
        if(plan.Current(ticket)) throw new Exception("Disabled watcher accepted old snapshot");
        plan.Finish(603390,true);
        if(plan.Delay(603390)!=0) throw new Exception("Disabled watcher re-armed");
        plan.Configure(true,604000,false);
        if(!plan.Begin(604000,out ticket)) throw new Exception("Resume scan missed");
        plan.Finish(604010,false,607000);
        if(plan.Delay(604010)!=2990 || !plan.Begin(607000,out ticket)) throw new Exception("Quiet-period baseline skipped");
        plan.Finish(607000,false);
        plan.DeviceChanged(608000);
        if(!plan.Begin(608125,out ticket)) throw new Exception("Arrival missed");
        plan.Finish(608130,true);
        if(plan.Delay(608130)!=1070 || !plan.Begin(609200,out ticket)) throw new Exception("Overlapping checks did not merge");
        plan.Finish(609205,false);
        if(plan.Delay(609205)!=5000) throw new Exception("Redundant confirmation remained scheduled");
    }
    static Icon BrandIcon() {
        using(var stream=System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream("ScreenPilot.ico")) {
            if(stream==null) return (Icon)SystemIcons.Application.Clone();
            using(var icon=new Icon(stream)) return (Icon)icon.Clone();
        }
    }
    static void RunPanel(Settings settings,bool startHidden) {
        Application.EnableVisualStyles();
        ShowWindow(GetConsoleWindow(),0);
        using(var icon=BrandIcon())
        using(var image=icon.ToBitmap())
        using(var panel=new ControlPanel(settings,startHidden,icon,image)) Application.Run(panel);
    }
    sealed class ControlPanel:Form {
        readonly Settings settings;
        readonly NotifyIcon tray=new NotifyIcon();
        readonly Timer inputTimer=new Timer(),cooldownTimer=new Timer();
        readonly InputScanPlan scanPlan=new InputScanPlan();
        readonly TabControl tabs=new TabControl { Dock=DockStyle.Fill,Padding=new Point(22,10) };
        readonly TabPage usbPage,pairPage,aboutPage;
        readonly Button mac=new Button(),win=new Button(),copy=new Button();
        readonly ToolStripItem trayMac,trayWin;
        readonly Label state=new Label(),netState=new Label(),deviceState=new Label();
        readonly Label switchHint=new Label(),linkState=new Label();
        readonly LinkLabel pairHint=new LinkLabel();
        readonly ComboBox keyboard=new ComboBox(),mouse=new ComboBox(),mode=new ComboBox();
        readonly CheckBox automatic=new CheckBox(); readonly ArrivalGate gate=new ArrivalGate(); readonly Stopwatch clock=Stopwatch.StartNew();
        List<InputDevice> pickerDevices;
        long quietUntil=3000,armedAt;
        bool updating,exitRequested,networkRestartRequired,panelReady,localRequest;
        bool monitoring,editingInputs,scanFailed;
        static FlowLayoutPanel Page(TabControl tabs,string title) {
            var page=new TabPage(title) { Padding=new Padding(8),BackColor=Color.White };
            var flow=new FlowLayoutPanel { Dock=DockStyle.Fill,FlowDirection=FlowDirection.TopDown,WrapContents=false,AutoScroll=true,Padding=new Padding(18) };
            page.Controls.Add(flow);tabs.TabPages.Add(page);return flow;
        }
        public ControlPanel(Settings s,bool hidden,Icon icon,Bitmap image) {
            settings=s;
            Icon=icon;
            Text="屏幕管家"; Size=new Size(750,620); MinimumSize=new Size(710,560); Font=new Font("Segoe UI",10); StartPosition=FormStartPosition.CenterScreen;
            Controls.Add(tabs);
            state.Dock=DockStyle.Bottom;state.Height=54;state.Padding=new Padding(20,8,20,8);state.TextAlign=ContentAlignment.MiddleLeft;
            state.BackColor=Color.FromArgb(237,243,241);state.AutoEllipsis=true;state.AccessibleName="操作状态";Controls.Add(state);
            var layout=Page(tabs,"显示器");
            var brand=new FlowLayoutPanel { AutoSize=true,WrapContents=false,Margin=new Padding(0,0,0,18) };
            brand.Controls.Add(new PictureBox { Image=image,SizeMode=PictureBoxSizeMode.Zoom,Width=44,Height=44,AccessibleName="屏幕管家" });
            brand.Controls.Add(new Label { Text=String.IsNullOrWhiteSpace(s.Description)?"共享显示器":s.Description,UseMnemonic=false,
                AutoSize=true,MaximumSize=new Size(540,0),Font=new Font("Segoe UI",18,FontStyle.Bold),Margin=new Padding(12,6,0,0) });
            layout.Controls.Add(brand);
            layout.Controls.Add(new Label { Text="本机切换输入源",AutoSize=true,Font=new Font("Segoe UI",12,FontStyle.Bold),Margin=new Padding(0,0,0,8) });
            var buttons=new FlowLayoutPanel { AutoSize=true,WrapContents=false,Margin=new Padding(0,0,0,6) };
            mac.Text="切到 Mac · HDMI 1";win.Text="切到 Windows · HDMI 2";
            mac.AutoSize=win.AutoSize=true;mac.MinimumSize=win.MinimumSize=new Size(218,50);
            mac.Click+=delegate { Request(17,"local-button"); };
            win.Click+=delegate { Request(18,"local-button"); };
            buttons.Controls.Add(mac);buttons.Controls.Add(win);layout.Controls.Add(buttons);
            switchHint.AutoSize=true;switchHint.MaximumSize=new Size(600,0);switchHint.ForeColor=Color.DimGray;
            switchHint.Margin=new Padding(3,0,0,28);layout.Controls.Add(switchHint);
            layout.Controls.Add(new Label { Text="跨主机联动",AutoSize=true,Font=new Font("Segoe UI",12,FontStyle.Bold),Margin=new Padding(0,0,0,8) });
            linkState.AutoSize=true;linkState.MaximumSize=new Size(600,0);layout.Controls.Add(linkState);
            var shortcuts=new FlowLayoutPanel { AutoSize=true,WrapContents=false,Margin=new Padding(0,8,0,0) };
            var toPair=new Button { Text="配对与设置",AutoSize=true };
            var toUSB=new Button { Text="设置 USB 联动",AutoSize=true };
            toPair.Click+=delegate { tabs.SelectedTab=pairPage; };
            toUSB.Click+=delegate { tabs.SelectedTab=usbPage; };
            shortcuts.Controls.Add(toPair);shortcuts.Controls.Add(toUSB);layout.Controls.Add(shortcuts);
            state.Text="本机可直接切换输入源。关闭窗口后，可从系统托盘重新打开。";
            layout=Page(tabs,"USB 联动");
            usbPage=(TabPage)layout.Parent;
            var usbHeading=new FlowLayoutPanel { AutoSize=true,WrapContents=false,Margin=new Padding(0,0,0,12) };
            usbHeading.Controls.Add(new Label { Text="USB 自动切换",AutoSize=true,Font=new Font("Segoe UI",15,FontStyle.Bold),Margin=new Padding(0,4,8,0) });
            var usbInfo=new Button { Text="联动说明",AutoSize=true,AccessibleName="USB 自动切换说明" };
            usbInfo.Click+=delegate { MessageBox.Show(this,"两台电脑需要完成局域网配对并启用自动切换。接入 Windows 后由 Mac 请求切到 HDMI 2。启动或拔出不会切屏；只检测设备连接，不读取按键内容。","USB 自动切换",MessageBoxButtons.OK,MessageBoxIcon.Information); };
            var refresh=new Button { Text="刷新接口",AutoSize=true };
            refresh.Click+=delegate { ConfigureInputs(true); };
            usbHeading.Controls.Add(usbInfo);usbHeading.Controls.Add(refresh);layout.Controls.Add(usbHeading);
            pairHint.AutoSize=true;pairHint.MaximumSize=new Size(600,0);pairHint.Margin=new Padding(3,0,0,12);
            pairHint.LinkClicked+=delegate { tabs.SelectedTab=pairPage; };layout.Controls.Add(pairHint);
            keyboard.DropDownStyle=mouse.DropDownStyle=mode.DropDownStyle=ComboBoxStyle.DropDownList; keyboard.Width=mouse.Width=600; mode.Width=240;
            keyboard.AccessibleName="共享键盘接口";mouse.AccessibleName="共享鼠标接口";mode.AccessibleName="触发条件";
            layout.Controls.Add(new Label { Text="共享键盘接口",AutoSize=true });layout.Controls.Add(keyboard);
            layout.Controls.Add(new Label { Text="共享鼠标接口",AutoSize=true });layout.Controls.Add(mouse);
            mode.Items.AddRange(new object[]{"键盘接入","鼠标接入","任一接入","两者都接入"});
            mode.SelectedIndex=TriggerIndex(s.TriggerMode);
            layout.Controls.Add(new Label { Text="触发条件",AutoSize=true });layout.Controls.Add(mode);
            automatic.Text="启用自动切换";automatic.AutoSize=true;automatic.Checked=s.AutoEnabled;automatic.Margin=new Padding(0,12,0,8);layout.Controls.Add(automatic);
            deviceState.Text="正在查找接口…";deviceState.AutoSize=true;deviceState.MaximumSize=new Size(620,0);layout.Controls.Add(deviceState);
            layout=Page(tabs,"配对与设置");
            pairPage=(TabPage)layout.Parent;
            layout.Controls.Add(new Label { Text="Windows 与 Mac 配对",AutoSize=true,Font=new Font("Segoe UI",15,FontStyle.Bold),Margin=new Padding(0,0,0,12) });
            var tools=new FlowLayoutPanel { AutoSize=true,WrapContents=false,Margin=new Padding(0,0,0,12) };
            var networkSetup=new Button { Text="配置网络配对…",AutoSize=true };
            networkSetup.Click+=delegate {
                try {
                    if(!SetupNetworkWindow(settings)) return;
                    networkRestartRequired=true;ResetArrival();
                    UpdatePanel();
                    state.Text="配对已保存。请从托盘退出并重新打开程序，再复制配对码。";
                } catch(Exception ex) { state.Text=ex.Message; }
            };
            tools.Controls.Add(networkSetup);
            copy.Text="复制网络配对码";copy.AutoSize=true;copy.Enabled=false;
            copy.Click+=delegate {
                if(!CanCopyPairingCode()) { UpdatePanel();return; }
                try {
                    Clipboard.SetText("SP1|"+(ActiveListenIP??s.ListenIP)+"|"+Port+"|"+Convert.ToBase64String(s.Key));
                    state.Text="配对码已复制，仅粘贴到你自己的 Mac 软件。";
                } catch(ExternalException) { state.Text="剪贴板正忙，请稍后重试。"; }
            };
            tools.Controls.Add(copy);
            layout.Controls.Add(tools);
            netState.AutoSize=true;netState.MaximumSize=new Size(620,0);netState.Margin=new Padding(0,0,0,20);layout.Controls.Add(netState);
            layout.Controls.Add(new Label { Text="应用",AutoSize=true,Font=new Font("Segoe UI",12,FontStyle.Bold),Margin=new Padding(0,0,0,8) });
            var manage=new FlowLayoutPanel { AutoSize=true,MaximumSize=new Size(610,0) };
            var startup=new Button { Text="设置开机启动…",AutoSize=true };startup.Click+=delegate { try {
                if(MessageBox.Show(this,"将安装程序、创建桌面入口并为当前用户启用开机启动。已有程序文件或同名入口可能被覆盖；设置与日志会保留。","设置开机启动？",MessageBoxButtons.YesNo,MessageBoxIcon.Information,MessageBoxDefaultButton.Button2)!=DialogResult.Yes) return;
                SetStartup(true);state.Text="已设置开机启动。";
            } catch(Exception ex) { state.Text=ex.Message;Log("startup_error",ex.GetType().Name); } };manage.Controls.Add(startup);
            var stopStartup=new Button { Text="取消开机启动",AutoSize=true };stopStartup.Click+=delegate { try { SetStartup(false);state.Text="已取消开机启动。"; } catch(Exception ex) { state.Text=ex.Message; } };manage.Controls.Add(stopStartup);
            var install=new Button { Text="安装到本机并创建桌面入口…",AutoSize=true };install.Click+=delegate { try {
                string installed=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"ScreenPilotBridge","ScreenPilotBridge.exe");
                string shortcut=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),"屏幕管家.lnk");
                if((File.Exists(installed)||File.Exists(shortcut)) && MessageBox.Show(this,"安装可能覆盖已有程序文件和桌面入口；设置与日志会保留。","安装屏幕管家？",MessageBoxButtons.YesNo,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2)!=DialogResult.Yes) return;
                InstallLocal();state.Text="安装完成。请从系统托盘退出，再从桌面的“屏幕管家”打开。";
            } catch(Exception ex) { state.Text=ex.Message; } };manage.Controls.Add(install);layout.Controls.Add(manage);
            layout.Controls.Add(new Label { Text="诊断",AutoSize=true,Font=new Font("Segoe UI",12,FontStyle.Bold),Margin=new Padding(0,20,0,8) });
            var diagnosticActions=new FlowLayoutPanel { AutoSize=true,WrapContents=false };
            var logs=new Button { Text="导出本机日志…",AutoSize=true };
            logs.Click+=async delegate { await Export(logs); };diagnosticActions.Controls.Add(logs);
            var diagnostics=new Button { Text="网络诊断并保存报告…",AutoSize=true };
            diagnostics.Click+=delegate {
                try {
                    var path=Path.Combine(Path.GetDirectoryName(System.Reflection.Assembly.GetExecutingAssembly().Location),"Network-Diagnostics.cmd");
                    if(!File.Exists(path)) { state.Text="请从新版完整压缩包运行 Network-Diagnostics.cmd，报告保存在桌面。";return; }
                    using(Process.Start(new ProcessStartInfo(path) { UseShellExecute=true })) { }
                } catch(Exception ex) { state.Text=ex.Message; }
            };
            diagnosticActions.Controls.Add(diagnostics);layout.Controls.Add(diagnosticActions);
            layout.Controls.Add(new Label { Text="网络诊断会测试与 Microsoft 的连接，报告保存在桌面。\n日志和报告可能包含网络地址，分享前请检查。",
                AutoSize=true,MaximumSize=new Size(600,0),ForeColor=Color.DimGray,Margin=new Padding(3,6,0,0) });
            layout=Page(tabs,"关于");
            aboutPage=(TabPage)layout.Parent;
            PopulateAbout(layout);
            // Rebinding after discovery must not count as an edit.
            keyboard.SelectedIndexChanged+=Changed;mouse.SelectedIndexChanged+=Changed;
            mode.SelectedIndexChanged+=Changed;automatic.CheckedChanged+=Changed;
            keyboard.Enabled=mouse.Enabled=mode.Enabled=false;
            automatic.Enabled=s.AutoEnabled;
            tray.Icon=Icon;tray.Text="屏幕管家";tray.Visible=true;
            var menu=new ContextMenuStrip();
            menu.Items.Add("打开屏幕管家",null,delegate { ShowPanel(); });
            menu.Items.Add(new ToolStripSeparator());
            trayMac=menu.Items.Add(mac.Text,null,delegate { Request(17,"tray"); });
            trayWin=menu.Items.Add(win.Text,null,delegate { Request(18,"tray"); });
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("USB 联动…",null,delegate { ShowPanel(usbPage); });
            menu.Items.Add("配对与设置…",null,delegate { ShowPanel(pairPage); });
            menu.Items.Add("关于屏幕管家",null,delegate { ShowPanel(aboutPage); });
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("退出",null,delegate { exitRequested=true;Close(); });
            menu.Opening+=delegate { UpdateSwitchActions(); };
            tray.ContextMenuStrip=menu;tray.DoubleClick+=delegate { ShowPanel(); };
            inputTimer.Tick+=delegate { ScanInputs(); };
            cooldownTimer.Tick+=delegate { UpdateSwitchActions(); };
            tabs.SelectedIndexChanged+=delegate { ConfigureInputs(tabs.SelectedTab==usbPage); };
            VisibleChanged+=delegate { ConfigureInputs(Visible && tabs.SelectedTab==usbPage); };
            Resize+=delegate { ConfigureInputs(false); };
            Shown+=delegate {
                if(hidden) Hide();
                panelReady=true;
                PanelChanged+=QueuePanelUpdate;
                UpdatePanel();
            };
            FormClosing+=delegate(object sender,FormClosingEventArgs e) { if(!exitRequested && e.CloseReason==CloseReason.UserClosing) { e.Cancel=true;Hide(); } };
            FormClosed+=delegate {
                panelReady=false;
                PanelChanged-=QueuePanelUpdate;
                inputTimer.Dispose();cooldownTimer.Dispose();tray.Dispose();menu.Dispose();
            };
        }
        void ShowPanel(TabPage page=null) {
            if(page!=null) tabs.SelectedTab=page;
            Show();
            if(WindowState==FormWindowState.Minimized) WindowState=FormWindowState.Normal;
            Activate();
        }
        bool CanCopyPairingCode() {
            return !networkRestartRequired && !ForceLocalOnly && settings.NetworkEnabled && settings.Key.Length==32
                && PrivateIP(settings.ListenIP) && PrivateIP(settings.MacIP);
        }
        void QueuePanelUpdate() {
            // The network listener and worker completion can run on different threads.
            try { BeginInvoke(new Action(UpdatePanel)); }
            catch(InvalidOperationException) { /* Window already closed. */ }
        }
        void UpdatePanel() {
            if(!panelReady) return;
            copy.Enabled=CanCopyPairingCode();
            string issue=networkRestartRequired ? "配对已更改，请从托盘退出并重新打开程序"
                : ForceLocalOnly ? "本次仅本机控制，正常启动后可使用配对"
                : !settings.NetworkEnabled ? "尚未配置网络配对"
                : ActiveListenIP==null ? NetworkStatus : null;
            netState.Text=issue??NetworkStatus;
            pairHint.Visible=issue!=null;
            pairHint.Text=issue==null?"":issue+" · 查看配对设置";
            linkState.Text=(issue??"Windows 网络服务已开启")+"  ·  USB 联动"+
                (!settings.AutoEnabled?"已关闭":issue!=null?"已暂停":"已开启");
            if(monitoring!=CanAutomate || editingInputs!=ShowingInputs) ConfigureInputs(false);
            UpdateSwitchActions();
        }
        void UpdateSwitchActions() {
            if(!panelReady) return;
            int remaining;
            bool busy=switches.IsRunning(switchClock.ElapsedMilliseconds,out remaining) || localRequest;
            mac.Enabled=win.Enabled=trayMac.Enabled=trayWin.Enabled=!busy && remaining<=0;
            switchHint.Text=busy ? "正在发送输入源命令…" : remaining>0 ? "两次切换需间隔 5 秒" : "切换后若无信号，请用显示器按键切回。";
            cooldownTimer.Stop();
            if(!busy && remaining>0) {
                cooldownTimer.Interval=remaining;
                cooldownTimer.Start();
            }
        }
        void Request(int value,string source) {
            if(source=="usb-local") {
                if(networkRestartRequired) { state.Text="配对已更改；重新打开程序后才能自动切换。";return; }
                if(!CanAutomate) { state.Text="USB 联动需要启用网络配对，未发送切屏命令。";return; }
                lock(ArrivalLock) { ArrivalID=Guid.NewGuid().ToString("N");ArrivalTime=Now(); }
                state.Text="已记录接入，等待配对 Mac 通过局域网切到 HDMI 2。";
                Log("usb_lan_arrival","input=18; waiting for paired Mac");return;
            }
            if(localRequest) return;
            localRequest=true;UpdateSwitchActions();
            string host=value==17?"Mac · HDMI 1":"Windows · HDMI 2";
            state.Text="正在请求切到 "+host+"…";
            System.Threading.ThreadPool.QueueUserWorkItem(delegate {
                string result;
                bool ok=ExecuteWorker(value,source,out result);
                string message=ok?"已发送切到 "+host+" 的命令，请确认画面。":result;
                try {
                    BeginInvoke((Action)delegate {
                        if(!panelReady) return;
                        localRequest=false;UpdateSwitchActions();state.Text=message;
                        if(!ok && source=="tray" && (!Visible || WindowState==FormWindowState.Minimized))
                            tray.ShowBalloonTip(4000,"屏幕管家",message,ToolTipIcon.Warning);
                    });
                } catch(InvalidOperationException) { /* Window already closed. */ }
            });
        }
        void SetItems(ComboBox box,List<InputDevice> devices,bool isKeyboard,string selected) {
            var pairs=new List<KeyValuePair<string,string>>();pairs.Add(new KeyValuePair<string,string>("","不监控"));
            bool found=String.IsNullOrEmpty(selected);
            foreach(var d in devices) if(d.Keyboard==isKeyboard) { pairs.Add(new KeyValuePair<string,string>(d.ID,d.Label)); if(d.ID==selected) found=true; }
            if(!found) pairs.Add(new KeyValuePair<string,string>(selected,"已选接口当前未连接"));
            box.BeginUpdate();
            try { box.DisplayMember="Value";box.ValueMember="Key";box.DataSource=pairs;box.SelectedValue=selected; }
            finally { box.EndUpdate(); }
        }
        static int TriggerIndex(string trigger) {
            return trigger=="keyboard"?0:trigger=="mouse"?1:trigger=="both"?3:2;
        }
        static string Presence(string id,bool present) {
            return String.IsNullOrEmpty(id)?"未选择":present?"已连接":"未连接";
        }
        void DisplayInputs(List<InputDevice> devices,bool k,bool m) {
            if(devices!=pickerDevices) {
                updating=true;
                try {
                    SetItems(keyboard,devices,true,settings.KeyboardID);
                    SetItems(mouse,devices,false,settings.MouseID);
                } finally { updating=false; }
                pickerDevices=devices;
                Log("usb_inventory","interfaces="+devices.Count);
            }
            keyboard.Enabled=mouse.Enabled=mode.Enabled=automatic.Enabled=true;
            deviceState.Text="键盘："+Presence(settings.KeyboardID,k)+"   鼠标："+Presence(settings.MouseID,m);
        }
        void Changed(object sender,EventArgs e) {
            if(updating) return;
            string previousKeyboard=settings.KeyboardID,previousMouse=settings.MouseID,previousMode=settings.TriggerMode;
            bool previousAuto=settings.AutoEnabled;
            if(sender==keyboard) settings.KeyboardID=keyboard.SelectedValue as string ?? "";
            if(sender==mouse) settings.MouseID=mouse.SelectedValue as string ?? "";
            if(sender==mode) settings.TriggerMode=mode.SelectedIndex==0?"keyboard":mode.SelectedIndex==1?"mouse":mode.SelectedIndex==3?"both":"either";
            bool valid=settings.TriggerMode=="keyboard"?settings.KeyboardID!="":settings.TriggerMode=="mouse"?settings.MouseID!="":settings.TriggerMode=="both"?(settings.KeyboardID!=""&&settings.MouseID!=""):(settings.KeyboardID!=""||settings.MouseID!="");
            bool missing=automatic.Checked&&!valid;
            settings.AutoEnabled=automatic.Checked && valid;
            updating=true;
            try {
                automatic.Checked=settings.AutoEnabled;
                Save(settings);
            } catch(Exception) {
                settings.KeyboardID=previousKeyboard;settings.MouseID=previousMouse;
                settings.TriggerMode=previousMode;settings.AutoEnabled=previousAuto;
                if(keyboard.DataSource!=null) keyboard.SelectedValue=previousKeyboard;
                if(mouse.DataSource!=null) mouse.SelectedValue=previousMouse;
                mode.SelectedIndex=TriggerIndex(previousMode);automatic.Checked=previousAuto;
                state.Text="USB 设置保存失败，已保留原设置。请检查配置文件的写入权限。";
                return;
            } finally { updating=false; }
            gate.Reset();ResetArrival();ConfigureInputs(true);UpdatePanel();
            state.Text=missing?"请先选择符合触发条件的共享接口，自动切换已关闭。"
                : !settings.AutoEnabled?"USB 设置已保存，自动切换已关闭。"
                : pairHint.Visible?"USB 设置已保存，网络配对可用后才能自动切换。":"USB 设置已保存，等待下次接入。";
            Log("usb_settings","enabled="+settings.AutoEnabled+" mode="+settings.TriggerMode);
        }
        bool ShowingInputs {
            get { return Visible && WindowState!=FormWindowState.Minimized && tabs.SelectedTab==usbPage; }
        }
        bool CanAutomate {
            get {
                return InputScanPlan.CanSwitch(settings.AutoEnabled,settings.NetworkEnabled && ActiveListenIP!=null,
                    ForceLocalOnly,networkRestartRequired);
            }
        }
        void ConfigureInputs(bool refresh) {
            if(!panelReady) return;
            bool ready=CanAutomate;
            if(monitoring!=ready) {
                gate.Reset();ResetArrival();monitoring=ready;refresh=true;
            }
            bool showing=ShowingInputs;
            if(showing && !editingInputs) refresh=true;
            editingInputs=showing;
            scanPlan.Configure(showing || monitoring,clock.ElapsedMilliseconds,refresh);
            ArmInputTimer();
        }
        void ArmInputTimer() {
            long now=clock.ElapsedMilliseconds;
            int delay=scanPlan.Delay(now);
            if(delay==0) { inputTimer.Stop();return; }
            if(inputTimer.Enabled && armedAt<=now+delay) return;
            inputTimer.Stop();
            armedAt=now+delay;
            inputTimer.Interval=delay;
            inputTimer.Start();
        }
        protected override void WndProc(ref Message message) {
            const int WM_DEVICECHANGE=0x219,DBT_DEVNODES_CHANGED=7,DBT_DEVICEARRIVAL=0x8000,DBT_DEVICEREMOVECOMPLETE=0x8004;
            const int WM_POWERBROADCAST=0x218,PBT_APMRESUMEAUTOMATIC=18;
            long reason=message.WParam.ToInt64();
            if(panelReady && message.Msg==WM_DEVICECHANGE &&
                (reason==DBT_DEVNODES_CHANGED || reason==DBT_DEVICEARRIVAL || reason==DBT_DEVICEREMOVECOMPLETE)) {
                if(clock.ElapsedMilliseconds<quietUntil) gate.Reset();
                scanPlan.DeviceChanged(clock.ElapsedMilliseconds);
                ArmInputTimer();
            }
            if(panelReady && message.Msg==WM_POWERBROADCAST && reason==PBT_APMRESUMEAUTOMATIC) {
                // Re-enumeration on wake is a new baseline, not a physical USB switch.
                quietUntil=clock.ElapsedMilliseconds+3000;
                gate.Reset();ResetArrival();ConfigureInputs(true);
            }
            base.WndProc(ref message);
        }
        async void ScanInputs() {
            inputTimer.Stop();
            int ticket;
            if(!scanPlan.Begin(clock.ElapsedMilliseconds,out ticket)) { ArmInputTimer();return; }
            bool retry=false;
            long baselineAt=0;
            try {
                bool labels=ShowingInputs;
                var previous=pickerDevices;
                var devices=await Task.Run(() => labels?InputDevice.ForPicker(Inputs(),previous):Inputs());
                if(!panelReady || !scanPlan.Current(ticket)) return;
                scanFailed=false;
                bool k=false,m=false;
                foreach(var device in devices) {
                    if(device.Keyboard && device.ID==settings.KeyboardID) k=true;
                    if(!device.Keyboard && device.ID==settings.MouseID) m=true;
                }
                if(labels && ShowingInputs) DisplayInputs(devices,k,m);
                if(clock.ElapsedMilliseconds<quietUntil) { gate.Reset();baselineAt=quietUntil;return; }
                if(gate.Observe(k,m,settings.TriggerMode,monitoring && CanAutomate,clock.Elapsed.TotalSeconds)) Request(18,"usb-local");
            } catch(Exception ex) {
                if(!panelReady || !scanPlan.Current(ticket)) return;
                // An incomplete list is not evidence of unplugging. Retry once
                // before discarding the old baseline and backing off.
                retry=!scanFailed;scanFailed=true;
                if(!retry) gate.Reset();
                deviceState.Text=retry?"接口正在变化，正在重试…":"检测失败，请刷新接口。("+ex.GetType().Name+")";
            } finally {
                scanPlan.Finish(clock.ElapsedMilliseconds,gate.Pending || retry,baselineAt);
                if(panelReady) ArmInputTimer();
            }
        }
        static void DiagnosticHeader(TextWriter writer) {
            writer.WriteLine("ScreenPilot "+ScreenPilotBridge.ProductVersion+"; startup registration never sends a display command.");
            using(var key=Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run"))
                writer.WriteLine("StartupRegistered="+(key!=null && key.GetValue("ScreenPilotBridge")!=null));
            var processes=Process.GetProcessesByName("ScreenPilotBridge");
            try {
                foreach(var p in processes) writer.WriteLine("Process PID="+p.Id+" (workers can temporarily add a second process)");
            } finally { foreach(var p in processes) p.Dispose(); }
        }
        async Task Export(Button button) {
            string destination;
            using(var dialog=new SaveFileDialog { FileName="ScreenPilot-diagnostics.txt",Filter="文本文件|*.txt" }) {
                if(dialog.ShowDialog(this)!=DialogResult.OK) return;
                destination=dialog.FileName;
            }
            button.Enabled=false;
            state.Text="正在导出本机日志…";
            try {
                await Task.Run(() => ExportReport(ConfigDir,destination,DiagnosticHeader));
                if(panelReady) state.Text="本机日志已导出。分享前请检查网络地址和设备信息。";
            } catch(Exception ex) {
                if(panelReady) state.Text="日志导出失败，请检查保存位置和可用空间。("+ex.GetType().Name+")";
            } finally {
                if(panelReady) button.Enabled=true;
            }
        }
    }
}
