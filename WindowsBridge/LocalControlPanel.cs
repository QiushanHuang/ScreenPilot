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
    static volatile Phrase networkStatus=Words.NetworkOff;
    static Phrase NetworkStatus {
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
    // Each open view owns its bindings. Refresh captions only, never reconstruct
    // a dialog, issue a network request or repopulate an editable address.
    sealed class Translations : IDisposable {
        readonly List<Action> refresh=new List<Action>();
        public Translations() { AppLanguage.Changed+=Refresh; }
        public void Dispose() { AppLanguage.Changed-=Refresh; }
        void Refresh() { foreach(var action in refresh) action(); }
        public void Bind(Action action) { refresh.Add(action);action(); }
        public T Caption<T>(T control,Phrase text) where T:Control {
            Bind(delegate { control.Text=text; });
            return control;
        }
        public T Name<T>(T control,Phrase name) where T:Control {
            Bind(delegate { control.AccessibleName=name; });
            return control;
        }
        public ToolStripItem Menu(ContextMenuStrip menu,Phrase caption,EventHandler click) {
            var item=menu.Items.Add(caption,null,click);
            Bind(delegate { item.Text=caption; });
            return item;
        }
        public FlowLayoutPanel LanguageRow(Form parent) {
            var row=new FlowLayoutPanel { AutoSize=true,WrapContents=false,Margin=new Padding(0,0,0,14) };
            var label=Caption(new Label { AutoSize=true,Margin=new Padding(0,5,14,0) },Words.Language);
            var picker=Name(new ComboBox { Width=200,DropDownStyle=ComboBoxStyle.DropDownList },Words.Language);
            Bind(delegate {
                picker.BeginUpdate();
                try {
                    picker.Items.Clear();
                    picker.Items.AddRange(new object[] { Words.SystemMode.ToString(),"简体中文","English" });
                    picker.SelectedIndex=Array.IndexOf(AppLanguage.Modes,AppLanguage.Mode);
                } finally { picker.EndUpdate(); }
            });
            // Programmatic rebinding must never write settings.
            picker.SelectionChangeCommitted+=delegate {
                int index=picker.SelectedIndex;
                if(index<0) return;
                if(!AppLanguage.TryChange(ConfigDir,AppLanguage.Modes[index])) {
                    picker.SelectedIndex=Array.IndexOf(AppLanguage.Modes,AppLanguage.Mode);
                    MessageBox.Show(parent,Words.LanguageError,Words.App,MessageBoxButtons.OK,MessageBoxIcon.Warning);
                }
            };
            row.Controls.Add(label);row.Controls.Add(picker);
            return row;
        }
    }
    sealed class StatusLabel:Label {
        Phrase message;
        public Phrase Message {
            set { message=value;RefreshLanguage(); }
        }
        public void RefreshLanguage() { if(message!=null) Text=message; }
    }
    // App-owned action buttons follow the app language even if the Windows
    // display language differs. Cancellation is always the default.
    static bool Confirm(Form parent,Phrase title,Phrase prompt) {
        using(var icon=BrandIcon())
        using(var form=new Form { Icon=icon,Text=title,ClientSize=new Size(540,190),StartPosition=FormStartPosition.CenterParent,
            Font=parent.Font,FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=false,ShowInTaskbar=false }) {
            var body=new Label { Text=prompt,Left=20,Top=20,Width=500,Height=104,UseMnemonic=false };
            var cancel=new Button { Text=Words.Cancel,Left=265,Top=135,Width=120,Height=35,DialogResult=DialogResult.Cancel };
            var ok=new Button { Text=Words.Continue,Left=400,Top=135,Width=120,Height=35,DialogResult=DialogResult.OK };
            form.Controls.AddRange(new Control[] { body,cancel,ok });form.CancelButton=cancel;form.AcceptButton=cancel;
            form.ActiveControl=cancel;
            return form.ShowDialog(parent)==DialogResult.OK;
        }
    }
    static Settings SetupLocal() {
        var screens=Screens();
        try {
            using(var icon=BrandIcon())
            using(var form=new Form { Icon=icon,ClientSize=new Size(620,288),StartPosition=FormStartPosition.CenterScreen,
                Font=new Font("Segoe UI",10),FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=false })
            using(var ui=new Translations()) {
                ui.Caption(form,Words.Welcome);
                var language=ui.LanguageRow(form);language.Location=new Point(20,16);
                var text=ui.Caption(new Label { Left=20,Top=63,Width=580,Height=46 },screens.Count==0?Words.NoDisplay:Words.PickDisplay);
                var choice=ui.Name(new ComboBox { Left=20,Top=112,Width=580,DropDownStyle=ComboBoxStyle.DropDownList },Words.SharedDisplay);
                foreach(var screen in screens) choice.Items.Add(screen.Physical.Description+" · "+screen.Device);
                if(screens.Count==1) choice.SelectedIndex=0;
                var note=ui.Caption(new Label { Left=20,Top=158,Width=580,Height=57,ForeColor=Color.DimGray },Words.EnableDDC);
                var cancel=ui.Caption(new Button { Left=330,Top=234,Width=120,Height=34,DialogResult=DialogResult.Cancel },Words.Cancel);
                var ok=ui.Caption(new Button { Left=466,Top=234,Width=134,Height=34,DialogResult=DialogResult.OK,Enabled=choice.SelectedIndex>=0 },Words.Start);
                choice.SelectedIndexChanged+=delegate { ok.Enabled=choice.SelectedIndex>=0; };
                form.Controls.AddRange(new Control[]{language,text,choice,note,cancel,ok});form.AcceptButton=ok;form.CancelButton=cancel;
                if(form.ShowDialog()!=DialogResult.OK) return null;
                var selected=screens[choice.SelectedIndex];
                int matches=0;foreach(var item in screens) if(item.ID==selected.ID && item.Physical.Description==selected.Physical.Description) matches++;
                if(matches!=1) throw new UserMessage(Words.AmbiguousDisplay);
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
        readonly TabControl tabs=new TabControl { Dock=DockStyle.Fill,Padding=new Point(16,10) };
        readonly TabPage usbPage,pairPage,aboutPage;
        readonly Button mac=new Button(),win=new Button(),copy=new Button();
        readonly ToolStripItem trayMac,trayWin;
        readonly StatusLabel state=new StatusLabel(),deviceState=new StatusLabel();
        readonly Label netState=new Label();
        readonly Label switchHint=new Label(),linkState=new Label();
        readonly LinkLabel pairHint=new LinkLabel();
        readonly ComboBox keyboard=new ComboBox(),mouse=new ComboBox(),mode=new ComboBox();
        readonly CheckBox automatic=new CheckBox(); readonly ArrivalGate gate=new ArrivalGate(); readonly Stopwatch clock=Stopwatch.StartNew();
        List<InputDevice> pickerDevices;
        long quietUntil=3000,armedAt;
        bool updating,exitRequested,networkRestartRequired,panelReady,localRequest;
        bool monitoring,editingInputs,scanFailed;
        readonly Translations ui=new Translations();
        FlowLayoutPanel Page(Phrase title) {
            var page=ui.Caption(new TabPage { Padding=new Padding(8),BackColor=Color.White },title);
            var flow=new FlowLayoutPanel { Dock=DockStyle.Fill,FlowDirection=FlowDirection.TopDown,WrapContents=false,AutoScroll=true,Padding=new Padding(18) };
            page.Controls.Add(flow);tabs.TabPages.Add(page);return flow;
        }
        Label Heading(Phrase title,int size=12,int before=0) {
            return ui.Caption(new Label { AutoSize=true,MaximumSize=new Size(600,0),Font=new Font("Segoe UI",size,FontStyle.Bold),Margin=new Padding(0,before,8,8) },title);
        }
        Button ActionButton(Phrase text,EventHandler handler) {
            var button=ui.Caption(new Button { AutoSize=true },text);
            button.Click+=handler;return button;
        }
        static FlowLayoutPanel Row(int margin=0) {
            return new FlowLayoutPanel { AutoSize=true,MaximumSize=new Size(610,0),WrapContents=true,Margin=new Padding(0,0,0,margin) };
        }
        public ControlPanel(Settings s,bool hidden,Icon icon,Bitmap image) {
            settings=s;
            Icon=icon;
            ui.Caption(this,Words.App);
            Size=new Size(776,654);MinimumSize=new Size(720,580);Font=new Font("Segoe UI",10);StartPosition=FormStartPosition.CenterScreen;
            Controls.Add(tabs);
            state.Dock=DockStyle.Bottom;state.Height=64;state.Padding=new Padding(20,8,20,8);state.TextAlign=ContentAlignment.MiddleLeft;
            state.BackColor=Color.FromArgb(237,243,241);state.AutoEllipsis=true;state.UseMnemonic=false;
            ui.Name(state,Words.Status);Controls.Add(state);
            var layout=Page(Words.Display);
            var brand=Row(18);
            brand.Controls.Add(ui.Name(new PictureBox { Image=image,SizeMode=PictureBoxSizeMode.Zoom,Width=44,Height=44 },Words.App));
            var displayName=new Label { UseMnemonic=false,AutoSize=true,MaximumSize=new Size(540,0),Font=new Font("Segoe UI",18,FontStyle.Bold),Margin=new Padding(12,6,0,0) };
            if(String.IsNullOrWhiteSpace(s.Description)) ui.Caption(displayName,Words.SharedDisplay);
            else displayName.Text=s.Description;
            brand.Controls.Add(displayName);layout.Controls.Add(brand);
            layout.Controls.Add(Heading(Words.LocalInput));
            var buttons=Row(6);
            ui.Caption(mac,Words.ToMac);ui.Caption(win,Words.ToWindows);
            mac.AutoSize=win.AutoSize=true;mac.MinimumSize=win.MinimumSize=new Size(242,50);
            mac.Click+=delegate { Request(17,"local-button"); };
            win.Click+=delegate { Request(18,"local-button"); };
            buttons.Controls.Add(mac);buttons.Controls.Add(win);layout.Controls.Add(buttons);
            switchHint.AutoSize=true;switchHint.MaximumSize=new Size(600,0);switchHint.ForeColor=Color.DimGray;
            switchHint.Margin=new Padding(3,0,0,28);layout.Controls.Add(switchHint);
            layout.Controls.Add(Heading(Words.Link));
            linkState.AutoSize=true;linkState.MaximumSize=new Size(600,0);layout.Controls.Add(linkState);
            var shortcuts=Row();shortcuts.Margin=new Padding(0,8,0,0);
            shortcuts.Controls.Add(ActionButton(Words.PairSettings,delegate { tabs.SelectedTab=pairPage; }));
            shortcuts.Controls.Add(ActionButton(Words.UsbSetup,delegate { tabs.SelectedTab=usbPage; }));
            layout.Controls.Add(shortcuts);
            state.Message=Words.Ready;ui.Bind(state.RefreshLanguage);

            layout=Page(Words.Usb);
            usbPage=(TabPage)layout.Parent;
            var usbHeading=Row(12);
            usbHeading.Controls.Add(Heading(Words.UsbAuto,15,4));
            var usbInfo=ActionButton(Words.UsbHelp,delegate {
                MessageBox.Show(this,Words.UsbDetails,Words.UsbAuto,MessageBoxButtons.OK,MessageBoxIcon.Information);
            });
            usbHeading.Controls.Add(ui.Name(usbInfo,Words.UsbHelpName));
            usbHeading.Controls.Add(ActionButton(Words.Refresh,delegate { ConfigureInputs(true); }));
            layout.Controls.Add(usbHeading);
            pairHint.AutoSize=true;pairHint.MaximumSize=new Size(600,0);pairHint.Margin=new Padding(3,0,0,12);
            pairHint.LinkClicked+=delegate { tabs.SelectedTab=pairPage; };layout.Controls.Add(pairHint);
            keyboard.DropDownStyle=mouse.DropDownStyle=mode.DropDownStyle=ComboBoxStyle.DropDownList;
            keyboard.Width=mouse.Width=600;mode.Width=280;
            layout.Controls.Add(ui.Caption(new Label { AutoSize=true },Words.Keyboard));
            layout.Controls.Add(ui.Name(keyboard,Words.Keyboard));
            layout.Controls.Add(ui.Caption(new Label { AutoSize=true },Words.Mouse));
            layout.Controls.Add(ui.Name(mouse,Words.Mouse));
            layout.Controls.Add(ui.Caption(new Label { AutoSize=true },Words.Trigger));
            layout.Controls.Add(ui.Name(mode,Words.Trigger));
            automatic.AutoSize=true;automatic.Checked=s.AutoEnabled;automatic.Margin=new Padding(0,12,0,8);
            layout.Controls.Add(ui.Caption(automatic,Words.EnableAuto));
            deviceState.Message=Words.Searching;deviceState.AutoSize=true;deviceState.MaximumSize=new Size(600,0);
            layout.Controls.Add(deviceState);
            ui.Bind(RefreshInputLabels);

            layout=Page(Words.PairSettings);
            pairPage=(TabPage)layout.Parent;
            layout.Controls.Add(ui.LanguageRow(this));
            layout.Controls.Add(Heading(Words.PairTitle,15));
            var tools=Row(8);
            tools.Controls.Add(ActionButton(Words.PairButton,delegate {
                try {
                    if(!SetupNetworkWindow(settings)) return;
                    networkRestartRequired=true;ResetArrival();
                    UpdatePanel();
                    state.Message=Words.PairSaved;
                } catch(Exception ex) { state.Message=Words.PairOpenError.With(ex.GetType().Name); }
            }));
            ui.Caption(copy,Words.Copy);copy.AutoSize=true;copy.Enabled=false;
            copy.Click+=delegate {
                if(!CanCopyPairingCode()) { UpdatePanel();return; }
                try {
                    Clipboard.SetText("SP1|"+(ActiveListenIP??s.ListenIP)+"|"+Port+"|"+Convert.ToBase64String(s.Key));
                    state.Message=Words.Copied;
                } catch(ExternalException) { state.Message=Words.ClipboardBusy; }
            };
            tools.Controls.Add(copy);layout.Controls.Add(tools);
            netState.AutoSize=true;netState.MaximumSize=new Size(600,0);netState.Margin=new Padding(0,0,0,16);
            layout.Controls.Add(netState);
            layout.Controls.Add(Heading(Words.Application));
            var manage=Row();
            manage.Controls.Add(ActionButton(Words.Startup,delegate {
                if(!Confirm(this,Words.ConfirmStartup,Words.StartupDetails)) return;
                try { SetStartup(true);state.Message=Words.StartupOn; }
                catch(UserMessage ex) { state.Message=ex.Text; }
                catch(Exception ex) { state.Message=Words.StartupFailure.With(ex.GetType().Name);Log("startup_error",ex.GetType().Name); }
            }));
            manage.Controls.Add(ActionButton(Words.StopStartup,delegate {
                try { SetStartup(false);state.Message=Words.StartupOff; }
                catch(Exception ex) { state.Message=Words.StartupFailure.With(ex.GetType().Name); }
            }));
            manage.Controls.Add(ActionButton(Words.Install,delegate {
                try {
                    string shortcut=DesktopShortcut();
                    if((File.Exists(InstalledApp)||File.Exists(shortcut)) && !Confirm(this,Words.InstallTitle,Words.InstallDetails)) return;
                    InstallLocal();state.Message=Words.Installed.With(Path.GetFileNameWithoutExtension(shortcut));
                } catch(UserMessage ex) { state.Message=ex.Text; }
                catch(Exception ex) { state.Message=Words.InstallFailure.With(ex.GetType().Name); }
            }));
            layout.Controls.Add(manage);
            layout.Controls.Add(Heading(Words.Diagnostics,12,16));
            var diagnosticActions=Row();
            var logs=ui.Caption(new Button { AutoSize=true },Words.Export);
            logs.Click+=async delegate { await Export(logs); };diagnosticActions.Controls.Add(logs);
            diagnosticActions.Controls.Add(ActionButton(Words.NetworkReport,delegate {
                try {
                    var path=Path.Combine(Path.GetDirectoryName(System.Reflection.Assembly.GetExecutingAssembly().Location),"Network-Diagnostics.cmd");
                    if(!File.Exists(path)) { state.Message=Words.NoDiagnosticTool;return; }
                    using(Process.Start(new ProcessStartInfo(path) { UseShellExecute=true })) { }
                } catch(Exception ex) { state.Message=Words.DiagnosticFailure.With(ex.GetType().Name); }
            }));
            layout.Controls.Add(diagnosticActions);
            layout.Controls.Add(ui.Caption(new Label { AutoSize=true,MaximumSize=new Size(600,0),ForeColor=Color.DimGray,Margin=new Padding(3,6,0,0) },Words.ReportHelp));
            layout=Page(Words.About);
            aboutPage=(TabPage)layout.Parent;
            PopulateAbout(layout,ui);
            // A picker refresh, including a language change, is not a settings edit.
            keyboard.SelectionChangeCommitted+=Changed;mouse.SelectionChangeCommitted+=Changed;
            mode.SelectionChangeCommitted+=Changed;automatic.CheckedChanged+=Changed;
            keyboard.Enabled=mouse.Enabled=mode.Enabled=false;
            automatic.Enabled=s.AutoEnabled;
            tray.Icon=Icon;ui.Bind(delegate { tray.Text=Words.App; });tray.Visible=true;
            var menu=new ContextMenuStrip();
            ui.Menu(menu,Words.Open,delegate { ShowPanel(); });
            menu.Items.Add(new ToolStripSeparator());
            trayMac=ui.Menu(menu,Words.ToMac,delegate { Request(17,"tray"); });
            trayWin=ui.Menu(menu,Words.ToWindows,delegate { Request(18,"tray"); });
            menu.Items.Add(new ToolStripSeparator());
            ui.Menu(menu,Words.TrayUsb,delegate { ShowPanel(usbPage); });
            ui.Menu(menu,Words.TrayPairing,delegate { ShowPanel(pairPage); });
            ui.Menu(menu,Words.TrayAbout,delegate { ShowPanel(aboutPage); });
            menu.Items.Add(new ToolStripSeparator());
            ui.Menu(menu,Words.Exit,delegate { exitRequested=true;Close(); });
            ui.Bind(UpdatePanel);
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
                PanelChanged-=QueuePanelUpdate;ui.Dispose();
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
            Phrase issue=networkRestartRequired ? Words.Restart
                : ForceLocalOnly ? Words.LocalOnly
                : !settings.NetworkEnabled ? Words.Unpaired
                : ActiveListenIP==null ? NetworkStatus : null;
            netState.Text=issue??NetworkStatus;
            pairHint.Visible=issue!=null;
            pairHint.Text=issue==null?"":Words.ViewPairing.With(issue).ToString();
            linkState.Text=(issue??Words.NetworkReady).ToString()+"  ·  "+
                (!settings.AutoEnabled?Words.UsbOff:issue!=null?Words.UsbPaused:Words.UsbOn).ToString();
            if(monitoring!=CanAutomate || editingInputs!=ShowingInputs) ConfigureInputs(false);
            UpdateSwitchActions();
        }
        void UpdateSwitchActions() {
            if(!panelReady) return;
            int remaining;
            bool busy=switches.IsRunning(switchClock.ElapsedMilliseconds,out remaining) || localRequest;
            mac.Enabled=win.Enabled=trayMac.Enabled=trayWin.Enabled=!busy && remaining<=0;
            switchHint.Text=busy ? Words.Busy : remaining>0 ? Words.Cooldown : Words.Recover;
            cooldownTimer.Stop();
            if(!busy && remaining>0) {
                cooldownTimer.Interval=remaining;
                cooldownTimer.Start();
            }
        }
        void Request(int value,string source) {
            if(source=="usb-local") {
                if(networkRestartRequired) { state.Message=Words.UsbNeedsRestart;return; }
                if(!CanAutomate) { state.Message=Words.UsbNoPair;return; }
                lock(ArrivalLock) { ArrivalID=Guid.NewGuid().ToString("N");ArrivalTime=Now(); }
                state.Message=Words.UsbArrival;
                Log("usb_lan_arrival","input=18; waiting for paired Mac");return;
            }
            if(localRequest) return;
            localRequest=true;UpdateSwitchActions();
            string host=value==17?"Mac · HDMI 1":"Windows · HDMI 2";
            state.Message=Words.Sending.With(host);
            System.Threading.ThreadPool.QueueUserWorkItem(delegate {
                Phrase result;
                bool ok=ExecuteWorker(value,source,out result);
                Phrase message=ok?Words.Sent.With(host):result;
                try {
                    BeginInvoke((Action)delegate {
                        if(!panelReady) return;
                        localRequest=false;UpdateSwitchActions();state.Message=message;
                        if(!ok && source=="tray" && (!Visible || WindowState==FormWindowState.Minimized))
                            tray.ShowBalloonTip(4000,Words.App,message,ToolTipIcon.Warning);
                    });
                } catch(InvalidOperationException) { /* Window already closed. */ }
            });
        }
        void RefreshInputLabels() {
            bool prior=updating;
            updating=true;
            mode.BeginUpdate();
            try {
                int selected=mode.SelectedIndex;
                mode.Items.Clear();
                mode.Items.AddRange(new object[] { Words.KeyboardArrives.ToString(),Words.MouseArrives.ToString(),
                    Words.EitherArrives.ToString(),Words.BothArrive.ToString() });
                mode.SelectedIndex=selected>=0?selected:TriggerIndex(settings.TriggerMode);
                if(pickerDevices!=null) {
                    SetItems(keyboard,pickerDevices,true,settings.KeyboardID);
                    SetItems(mouse,pickerDevices,false,settings.MouseID);
                }
                deviceState.RefreshLanguage();
            } finally { mode.EndUpdate();updating=prior; }
        }
        void SetItems(ComboBox box,List<InputDevice> devices,bool isKeyboard,string selected) {
            var pairs=new List<KeyValuePair<string,string>>();pairs.Add(new KeyValuePair<string,string>("",Words.NoMonitoring));
            bool found=String.IsNullOrEmpty(selected);
            foreach(var d in devices) if(d.Keyboard==isKeyboard) { pairs.Add(new KeyValuePair<string,string>(d.ID,d.Label)); if(d.ID==selected) found=true; }
            if(!found) pairs.Add(new KeyValuePair<string,string>(selected,Words.MissingInterface));
            box.BeginUpdate();
            try { box.DisplayMember="Value";box.ValueMember="Key";box.DataSource=pairs;box.SelectedValue=selected; }
            finally { box.EndUpdate(); }
        }
        static int TriggerIndex(string trigger) {
            return trigger=="keyboard"?0:trigger=="mouse"?1:trigger=="both"?3:2;
        }
        static Phrase Presence(string id,bool present) {
            return String.IsNullOrEmpty(id)?Words.Unselected:present?Words.Connected:Words.Disconnected;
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
            deviceState.Message=Words.DeviceStatus.With(Presence(settings.KeyboardID,k),Presence(settings.MouseID,m));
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
                state.Message=Words.UsbSaveError;
                return;
            } finally { updating=false; }
            gate.Reset();ResetArrival();ConfigureInputs(true);UpdatePanel();
            state.Message=missing?Words.UsbNeedsDevice
                : !settings.AutoEnabled?Words.UsbSavedOff
                : pairHint.Visible?Words.UsbNeedsNetwork:Words.UsbReady;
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
                deviceState.Message=retry?Words.RetryScan:Words.ScanFailure.With(ex.GetType().Name);
            } finally {
                scanPlan.Finish(clock.ElapsedMilliseconds,gate.Pending || retry,baselineAt);
                if(panelReady) ArmInputTimer();
            }
        }
        static void DiagnosticHeader(TextWriter writer,bool chinese) {
            writer.WriteLine(Words.Header.With(ScreenPilotBridge.ProductVersion).In(chinese));
            using(var key=Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run"))
                writer.WriteLine(Words.StartRegistered.In(chinese)+"="+(key!=null && key.GetValue("ScreenPilotBridge")!=null?Words.Yes:Words.No).In(chinese));
            var processes=Process.GetProcessesByName("ScreenPilotBridge");
            try {
                foreach(var p in processes) writer.WriteLine(Words.Process.With(p.Id).In(chinese));
            } finally { foreach(var p in processes) p.Dispose(); }
        }
        async Task Export(Button button) {
            string destination;
            using(var dialog=new SaveFileDialog { FileName="ScreenPilot-diagnostics.txt",Title=Words.Export,Filter=Words.TextFile.ToString()+"|*.txt" }) {
                if(dialog.ShowDialog(this)!=DialogResult.OK) return;
                destination=dialog.FileName;
            }
            button.Enabled=false;
            state.Message=Words.Exporting;
            try {
                bool chinese=AppLanguage.Chinese;
                await Task.Run(() => ExportReport(ConfigDir,destination,w=>DiagnosticHeader(w,chinese)));
                if(panelReady) state.Message=Words.Exported;
            } catch(Exception ex) {
                if(panelReady) state.Message=Words.ExportFailure.With(ex.GetType().Name);
            } finally {
                if(panelReady) button.Enabled=true;
            }
        }
    }
}
