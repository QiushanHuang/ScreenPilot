using System;
using System.Globalization;
using System.IO;
using System.Text;

public static partial class ScreenPilotBridge {
    // The app's language is independent of the monitor configuration and pairing
    // credentials. It is safe to choose a language before the first display setup.
    static class AppLanguage {
        public const string SystemMode="system",ChineseMode="zh-Hans",EnglishMode="en";
        public static readonly string[] Modes={SystemMode,ChineseMode,EnglishMode};
        static string mode=SystemMode;
        static volatile bool chinese;
        public static string Mode { get { return mode; } }
        public static bool Chinese { get { return chinese; } }
        public static event Action Changed;

        public static bool UsesChinese(string preference,string systemCulture) {
            return preference==ChineseMode || (preference!=EnglishMode && systemCulture!=null &&
                (systemCulture.Equals("zh",StringComparison.OrdinalIgnoreCase) ||
                 systemCulture.StartsWith("zh-",StringComparison.OrdinalIgnoreCase)));
        }
        public static string ShortcutPath(string desktop,Func<string,bool> pointsToApp) {
            string preferred=Path.Combine(desktop,Words.App.In(chinese)+".lnk");
            string existing=Path.Combine(desktop,Words.App.In(!chinese)+".lnk");
            bool occupied=File.Exists(preferred);
            if(occupied && pointsToApp(preferred)) return preferred;
            if(File.Exists(existing) && pointsToApp(existing)) return existing;
            if(occupied) throw new UserMessage(Words.ShortcutConflict);
            return preferred;
        }
        static void Apply(string preference) {
            mode=preference;
            chinese=UsesChinese(mode,CultureInfo.CurrentUICulture.Name);
            var changed=Changed;
            if(changed!=null) changed();
        }
        public static void Load(string folder) {
            string saved=null;
            try {
                string path=Path.Combine(folder,"language.txt");
                if(File.Exists(path) && new FileInfo(path).Length<=64) saved=File.ReadAllText(path).Trim();
            } catch(IOException) { }
            catch(UnauthorizedAccessException) { }
            catch(System.Security.SecurityException) { }
            Apply(Array.IndexOf(Modes,saved)>=0?saved:SystemMode);
        }
        public static bool TryChange(string folder,string preference) {
            if(Array.IndexOf(Modes,preference)<0) return false;
            if(preference==mode) return true;
            try {
                Directory.CreateDirectory(folder);
                string path=Path.Combine(folder,"language.txt");
                string temp=Path.Combine(folder,Path.GetRandomFileName());
                bool created=false;
                try {
                    using(var file=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None)) {
                        created=true;
                        byte[] bytes=Encoding.ASCII.GetBytes(preference);
                        file.Write(bytes,0,bytes.Length);
                    }
                    if(File.Exists(path)) File.Replace(temp,path,null);else File.Move(temp,path);
                    created=false;
                } finally { if(created) File.Delete(temp); }
            } catch(IOException) { return false; }
            catch(UnauthorizedAccessException) { return false; }
            catch(System.Security.SecurityException) { return false; }
            Apply(preference);
            return true;
        }
    }

    // Keep the source phrases, including status and worker results, until display.
    // A language change can then redraw messages without rerunning the operation.
    sealed class Phrase {
        public readonly string Chinese,English;
        public Phrase(string zh,string en) { Chinese=zh;English=en; }
        public string In(bool chinese) { return chinese?Chinese:English; }
        public override string ToString() { return In(AppLanguage.Chinese); }
        public static implicit operator string(Phrase text) { return text==null?null:text.ToString(); }
        static string Format(string template,object[] args,bool chinese) {
            var values=new object[args.Length];
            for(int i=0;i<args.Length;i++) {
                var phrase=args[i] as Phrase;
                values[i]=phrase==null?args[i]:phrase.In(chinese);
            }
            return String.Format(CultureInfo.InvariantCulture,template,values);
        }
        public Phrase With(params object[] args) {
            return new Phrase(Format(Chinese,args,true),Format(English,args,false));
        }
    }

    sealed class UserMessage:Exception {
        public readonly Phrase Text;
        public UserMessage(Phrase text):base(text) { Text=text; }
    }

    static class Words {
        // Shared controls and first launch
        public static readonly Phrase App=new Phrase("屏幕管家","ScreenPilot");
        public static readonly Phrase Language=new Phrase("语言","Language");
        public static readonly Phrase SystemMode=new Phrase("跟随系统","System");
        public static readonly Phrase LanguageError=new Phrase("无法保存语言设置。请检查当前账户的写入权限。","Could not save the language. Check write access for this account.");
        public static readonly Phrase Cancel=new Phrase("取消","Cancel");
        public static readonly Phrase Continue=new Phrase("继续","Continue");
        public static readonly Phrase Welcome=new Phrase("欢迎使用屏幕管家","Welcome to ScreenPilot");
        public static readonly Phrase PickDisplay=new Phrase("选择同时连接 Mac HDMI 1 和 Windows HDMI 2 的显示器。","Select the display connected to Mac on HDMI 1 and Windows on HDMI 2.");
        public static readonly Phrase SharedDisplay=new Phrase("共享显示器","Shared display");
        public static readonly Phrase NoDisplay=new Phrase("未找到可控制的显示器。请检查视频线，唤醒显示器后重新打开。","No controllable display found. Check the cable, wake the display and reopen ScreenPilot.");
        public static readonly Phrase EnableDDC=new Phrase("请先在显示器菜单中开启 DDC/CI。保存选择不会切换输入源。","Enable DDC/CI in the display menu. Saving this selection will not switch inputs.");
        public static readonly Phrase Start=new Phrase("开始使用","Get started");
        public static readonly Phrase AmbiguousDisplay=new Phrase("无法唯一识别显示器。请检查连接后重试。","Cannot identify a unique display. Check the connection and try again.");
        // Dashboard and tray
        public static readonly Phrase Display=new Phrase("显示器","Display");
        public static readonly Phrase Status=new Phrase("操作状态","Action status");
        public static readonly Phrase LocalInput=new Phrase("本机切换输入源","Switch input on this PC");
        public static readonly Phrase ToMac=new Phrase("切到 Mac · HDMI 1","Switch to Mac · HDMI 1");
        public static readonly Phrase ToWindows=new Phrase("切到 Windows · HDMI 2","Switch to Windows · HDMI 2");
        public static readonly Phrase Link=new Phrase("跨主机联动","Mac and Windows");
        public static readonly Phrase PairSettings=new Phrase("配对与设置","Pairing and settings");
        public static readonly Phrase UsbSetup=new Phrase("设置 USB 联动","Set up USB switching");
        public static readonly Phrase Ready=new Phrase("本机可直接切换输入源。关闭窗口后，可从系统托盘重新打开。","Switch inputs here. Closing this window keeps ScreenPilot in the system tray.");
        public static readonly Phrase Open=new Phrase("打开屏幕管家","Open ScreenPilot");
        public static readonly Phrase TrayPairing=new Phrase("配对与设置…","Pairing and settings…");
        public static readonly Phrase TrayUsb=new Phrase("USB 联动…","USB switching…");
        public static readonly Phrase TrayAbout=new Phrase("关于屏幕管家","About ScreenPilot");
        public static readonly Phrase Exit=new Phrase("退出","Quit");
        public static readonly Phrase Busy=new Phrase("正在发送输入源命令…","Sending the input command…");
        public static readonly Phrase Cooldown=new Phrase("两次切换需间隔 5 秒。","Wait 5 seconds between switches.");
        public static readonly Phrase Recover=new Phrase("切换后若无信号，请用显示器按键切回。","If there is no signal, use the display buttons to switch back.");
        public static readonly Phrase Sending=new Phrase("正在请求切到 {0}…","Switching to {0}…");
        public static readonly Phrase Sent=new Phrase("已发送切到 {0} 的命令，请确认画面。","Command sent to switch to {0}. Check the display.");
        public static readonly Phrase BusyError=new Phrase("正在切换或等待冷却，请稍后再试。","Switching or cooling down. Try again shortly.");
        public static readonly Phrase Timeout=new Phrase("显示器控制超时，结果未确认。","The display did not respond in time. Check the current input.");
        public static readonly Phrase CheckResult=new Phrase("命令已发送，请确认画面。","Command sent. Check the display.");
        public static readonly Phrase CannotIdentify=new Phrase("未能唯一识别共享显示器，请检查连接。","Could not identify the shared display. Check the connection.");
        public static readonly Phrase DdcError=new Phrase("DDC/CI 命令发送失败，请检查连接或用显示器按键切回。","DDC/CI command failed. Check the cable or use the display buttons to switch back.");
        public static readonly Phrase LocalFailure=new Phrase("本机命令失败，请导出本机日志。","Local command failed. Export the local logs for details.");
        // USB controls
        public static readonly Phrase Usb=new Phrase("USB 联动","USB switching");
        public static readonly Phrase UsbAuto=new Phrase("USB 自动切换","Automatic USB switching");
        public static readonly Phrase UsbHelp=new Phrase("联动说明","How it works");
        public static readonly Phrase UsbHelpName=new Phrase("USB 自动切换说明","About automatic USB switching");
        public static readonly Phrase UsbDetails=new Phrase("两台电脑都需要完成局域网配对并启用自动切换。键鼠接入 Windows 后，Mac 会请求切到 HDMI 2。启动和拔出不触发切换。只检测设备连接，不读取按键内容。","Pair both computers on the same local network and enable automatic switching on both. When the selected devices connect to Windows, the Mac requests HDMI 2. Startup and disconnection do not trigger a switch. ScreenPilot checks connections and never reads keystrokes.");
        public static readonly Phrase Refresh=new Phrase("刷新接口","Refresh devices");
        public static readonly Phrase Keyboard=new Phrase("共享键盘接口","Shared keyboard interface");
        public static readonly Phrase Mouse=new Phrase("共享鼠标接口","Shared mouse interface");
        public static readonly Phrase Trigger=new Phrase("触发条件","Switch when");
        public static readonly Phrase KeyboardArrives=new Phrase("键盘接入","Keyboard connects");
        public static readonly Phrase MouseArrives=new Phrase("鼠标接入","Mouse connects");
        public static readonly Phrase EitherArrives=new Phrase("任一接入","Either device connects");
        public static readonly Phrase BothArrive=new Phrase("两者都接入","Both devices connect");
        public static readonly Phrase EnableAuto=new Phrase("启用自动切换","Enable automatic switching");
        public static readonly Phrase Searching=new Phrase("正在查找接口…","Looking for devices…");
        public static readonly Phrase ViewPairing=new Phrase("{0} · 查看配对设置","{0} · View pairing settings");
        public static readonly Phrase NoMonitoring=new Phrase("不监控","Do not monitor");
        public static readonly Phrase MissingInterface=new Phrase("已选接口当前未连接","Selected interface disconnected");
        public static readonly Phrase Unselected=new Phrase("未选择","Not selected");
        public static readonly Phrase Connected=new Phrase("已连接","Connected");
        public static readonly Phrase Disconnected=new Phrase("未连接","Disconnected");
        public static readonly Phrase DeviceStatus=new Phrase("键盘：{0}   鼠标：{1}","Keyboard: {0}    Mouse: {1}");
        public static readonly Phrase RetryScan=new Phrase("接口正在变化，正在重试…","Devices are changing. Checking again…");
        public static readonly Phrase ScanFailure=new Phrase("检测失败，请刷新接口。({0})","Could not detect devices. Refresh the list. ({0})");
        public static readonly Phrase UsbSaveError=new Phrase("USB 设置保存失败，已保留原设置。请检查写入权限。","Could not save USB settings. Previous settings retained. Check write access.");
        public static readonly Phrase UsbNeedsDevice=new Phrase("请选择符合触发条件的共享接口。自动切换已关闭。","Select shared devices that match the trigger. Automatic switching is off.");
        public static readonly Phrase UsbSavedOff=new Phrase("USB 设置已保存，自动切换已关闭。","USB settings saved. Automatic switching is off.");
        public static readonly Phrase UsbNeedsNetwork=new Phrase("USB 设置已保存。网络配对可用后才能自动切换。","USB settings saved. Automatic switching needs an active pairing.");
        public static readonly Phrase UsbReady=new Phrase("USB 设置已保存，等待下次接入。","USB settings saved. Waiting for the next connection.");
        public static readonly Phrase UsbNeedsRestart=new Phrase("配对已更改。重新打开程序后才能自动切换。","Pairing changed. Restart ScreenPilot to resume automatic switching.");
        public static readonly Phrase UsbNoPair=new Phrase("USB 联动需要网络配对，未发送切换命令。","USB switching needs network pairing. No command was sent.");
        public static readonly Phrase UsbArrival=new Phrase("已记录接入，等待配对 Mac 通过局域网切到 HDMI 2。","Device connected. Waiting for the paired Mac to request HDMI 2.");
        public static readonly Phrase UsbOff=new Phrase("USB 联动已关闭","USB switching off");
        public static readonly Phrase UsbPaused=new Phrase("USB 联动已暂停","USB switching paused");
        public static readonly Phrase UsbOn=new Phrase("USB 联动已开启","USB switching on");
        // Pairing and connection status
        public static readonly Phrase PairTitle=new Phrase("Windows 与 Mac 配对","Pair Windows with a Mac");
        public static readonly Phrase PairButton=new Phrase("配置网络配对…","Set up pairing…");
        public static readonly Phrase PairSaved=new Phrase("配对已保存。请从托盘退出并重新打开程序，再复制配对码。","Pairing saved. Quit from the tray and reopen ScreenPilot before copying the code.");
        public static readonly Phrase Copy=new Phrase("复制网络配对码","Copy pairing code");
        public static readonly Phrase Copied=new Phrase("配对码已复制，仅粘贴到你自己的 Mac。","Pairing code copied. Paste it only on your own Mac.");
        public static readonly Phrase ClipboardBusy=new Phrase("剪贴板正忙，请稍后重试。","Clipboard busy. Try again shortly.");
        public static readonly Phrase WindowsAddress=new Phrase("Windows 局域网地址","Windows LAN address");
        public static readonly Phrase NetworkAdapter=new Phrase("Windows 局域网地址与网卡","Windows LAN address and adapter");
        public static readonly Phrase MacAddress=new Phrase("允许连接的 Mac 局域网 IPv4 地址","LAN IPv4 address of the allowed Mac");
        public static readonly Phrase NoAddress=new Phrase("未找到局域网地址。请连接到与 Mac 相同的网络，再重新打开配对设置。","No LAN address found. Join the same network as your Mac, then reopen pairing.");
        public static readonly Phrase ChooseAdapter=new Phrase("请选择与 Mac 通信的网卡。保存后从系统托盘退出并重新打开程序。","Select the adapter used to reach your Mac. After saving, quit from the tray and reopen ScreenPilot.");
        public static readonly Phrase SelectAdapter=new Phrase("请选择 Windows 连接 Mac 使用的网卡。","Choose the network adapter used to reach your Mac.");
        public static readonly Phrase SavePairing=new Phrase("保存配对","Save pairing");
        public static readonly Phrase InvalidMac=new Phrase("请填写有效的 Mac 局域网 IPv4 地址。","Enter a valid private IPv4 address for the Mac.");
        public static readonly Phrase NewKey=new Phrase("更改允许连接的 Mac 将生成新密钥。继续并重新配对？","Changing the allowed Mac generates a new key. Continue and pair again?");
        public static readonly Phrase ChangePair=new Phrase("更改配对","Change pairing");
        public static readonly Phrase PairSaveError=new Phrase("配对保存失败，已保留原设置。请检查账户和文件权限。","Could not save pairing. Previous settings retained. Check account permissions.");
        public static readonly Phrase PairOpenError=new Phrase("无法打开配对设置。请检查网络和账户权限。({0})","Could not open pairing. Check network and account permissions. ({0})");
        public static readonly Phrase Restart=new Phrase("配对已更改，请从托盘退出并重新打开程序","Pairing changed. Quit from the tray and reopen ScreenPilot");
        public static readonly Phrase LocalOnly=new Phrase("本次仅本机控制，正常启动后可使用配对","Local controls only. Launch normally to use pairing");
        public static readonly Phrase Unpaired=new Phrase("尚未配置网络配对","Not paired");
        public static readonly Phrase NetworkOff=new Phrase("网络服务关闭","Network service off");
        public static readonly Phrase NetworkWaiting=new Phrase("等待配对网卡上线","Waiting for the paired network adapter");
        public static readonly Phrase NetworkUnavailable=new Phrase("网络服务不可用","Network service unavailable");
        public static readonly Phrase NetworkReady=new Phrase("Windows 网络服务已开启","Windows network service active");
        public static readonly Phrase NetworkAddress=new Phrase("网络服务：{0}:{1}","Listening on {0}:{1}");
        public static readonly Phrase NetworkRetry=new Phrase("等待局域网恢复","Waiting for the local network");
        // Installation and reports
        public static readonly Phrase Application=new Phrase("应用","Application");
        public static readonly Phrase Startup=new Phrase("设置开机启动…","Start at sign-in…");
        public static readonly Phrase ConfirmStartup=new Phrase("设置开机启动？","Start at sign-in?");
        public static readonly Phrase StartupDetails=new Phrase("将为当前账户安装程序、创建桌面快捷方式并启用登录启动。可能覆盖已有程序或同名入口。设置和日志会保留。","Install ScreenPilot for this account, create a desktop shortcut and launch at sign-in. Existing app files or a shortcut with the same name may be replaced. Settings and logs are retained.");
        public static readonly Phrase StartupOn=new Phrase("已设置开机启动。","ScreenPilot will start at sign-in.");
        public static readonly Phrase StartupOff=new Phrase("已取消开机启动。","ScreenPilot will no longer start at sign-in.");
        public static readonly Phrase StopStartup=new Phrase("取消开机启动","Disable startup");
        public static readonly Phrase StartupFailure=new Phrase("无法更新登录启动设置。请检查账户权限。({0})","Could not change startup. Check account permissions. ({0})");
        public static readonly Phrase Install=new Phrase("安装到本机并创建桌面入口…","Install and add shortcut…");
        public static readonly Phrase InstallTitle=new Phrase("安装屏幕管家？","Install ScreenPilot?");
        public static readonly Phrase InstallDetails=new Phrase("安装可能覆盖已有程序文件和桌面快捷方式。设置和日志会保留。","Installation may replace existing app files and the desktop shortcut. Settings and logs are retained.");
        public static readonly Phrase Installed=new Phrase("安装完成。请从托盘退出，再从桌面上的“{0}”打开。","Installed. Quit from the tray and open “{0}” on the desktop.");
        public static readonly Phrase InstallFailure=new Phrase("安装失败，请检查账户权限和安装目录。({0})","Installation failed. Check account access and the install folder. ({0})");
        public static readonly Phrase ShortcutConflict=new Phrase("桌面上有同名快捷方式指向其他程序。请先改名再安装。","A desktop shortcut with this name points to another app. Rename it before installing.");
        public static readonly Phrase Diagnostics=new Phrase("诊断","Diagnostics");
        public static readonly Phrase Export=new Phrase("导出本机日志…","Export local logs…");
        public static readonly Phrase NetworkReport=new Phrase("网络诊断并保存报告…","Run network diagnostics…");
        public static readonly Phrase ReportHelp=new Phrase("网络诊断会测试与 Microsoft 的连接，报告保存在桌面。\n日志和报告可能包含网络地址，分享前请检查。","Network diagnostics test connectivity to Microsoft and save a report to the desktop. Check logs and reports for network addresses before sharing.");
        public static readonly Phrase NoDiagnosticTool=new Phrase("请从完整安装包运行 Network-Diagnostics.cmd，报告保存在桌面。","Run Network-Diagnostics.cmd from the full package. The report is saved to the desktop.");
        public static readonly Phrase DiagnosticFailure=new Phrase("无法启动网络诊断。请检查安装包和账户权限。({0})","Could not start diagnostics. Check the package and account permissions. ({0})");
        public static readonly Phrase Header=new Phrase("ScreenPilot {0}。登记登录启动不会发送显示器指令。","ScreenPilot {0}. Registering startup sends no display commands.");
        public static readonly Phrase StartRegistered=new Phrase("已登记登录启动","Registered to start at sign-in");
        public static readonly Phrase Yes=new Phrase("是","Yes");
        public static readonly Phrase No=new Phrase("否","No");
        public static readonly Phrase Process=new Phrase("进程 PID={0}（切换时可能短暂出现第二个进程）","Process PID={0} (a second process may run briefly during a switch)");
        public static readonly Phrase TextFile=new Phrase("文本文件","Text files");
        public static readonly Phrase Exporting=new Phrase("正在导出本机日志…","Exporting local logs…");
        public static readonly Phrase Exported=new Phrase("本机日志已导出。分享前请检查网络地址和设备信息。","Local logs exported. Check addresses and device information before sharing.");
        public static readonly Phrase ExportFailure=new Phrase("日志导出失败，请检查保存位置和可用空间。({0})","Export failed. Check the destination and available space. ({0})");
        // About
        public static readonly Phrase About=new Phrase("关于","About");
        public static readonly Phrase Brand=new Phrase("屏幕管家 · ScreenPilot","ScreenPilot");
        public static readonly Phrase Version=new Phrase("Windows 伴侣  {0}","Windows companion  {0}");
        public static readonly Phrase Summary=new Phrase("本机可切换共享显示器的输入源。配对 Mac 后可使用 USB 联动。","Switch inputs on a shared display from Windows. Pair a Mac for automatic USB switching.");
        public static readonly Phrase Copyright=new Phrase("开发与版权归 QiushanHuang 所有\n© 2026 QiushanHuang","Developed by QiushanHuang\n© 2026 QiushanHuang");
        public static readonly Phrase Project=new Phrase("在 GitHub 查看使用说明和更新","View guides and updates on GitHub");
        public static readonly Phrase OpenProject=new Phrase("在浏览器打开 ScreenPilot 项目","Open the ScreenPilot project in a browser");
        public static readonly Phrase BrowserFailure=new Phrase("无法打开浏览器。请访问 {0}","Could not open the browser. Visit {0}");
        public static readonly Phrase Notices=new Phrase("第三方说明与许可","Third-party notices and licenses");
        public static readonly Phrase NoticesMissing=new Phrase("许可信息未包含在此构建中。","License information is missing from this build.");
        // Launcher and setup
        public static readonly Phrase EnumerationError=new Phrase("显示器枚举失败。请检查视频连接。","Could not list displays. Check the video connection.");
        public static readonly Phrase InvalidSettings=new Phrase("设置无效，请重新运行 --setup。","Invalid settings. Run --setup again.");
        public static readonly Phrase Cancelled=new Phrase("已取消，未更改设置。","Cancelled. No settings changed.");
        public static readonly Phrase PrivateAddress=new Phrase("没有可用的局域网 IPv4 地址。","No private IPv4 address is available.");
        public static readonly Phrase Listen=new Phrase("{0}. 监听 {1}","{0}. Listen on {1}");
        public static readonly Phrase ChooseAddress=new Phrase("请选择 Windows 局域网地址 ","Choose the Windows LAN address: ");
        public static readonly Phrase MacPrompt=new Phrase("配对 Mac 的局域网 IPv4 地址 ","Paired Mac LAN IPv4 address: ");
        public static readonly Phrase DesktopPosition=new Phrase("{0}. {1} ({2})，桌面位置 ({3},{4})","{0}. {1} ({2}), desktop position ({3},{4})");
        public static readonly Phrase PairWarning=new Phrase("仅在自己的 Mac 上粘贴此配对码。请勿分享。","Paste this pairing code only on your own Mac. Keep it private.");
        public static readonly Phrase PairPeer=new Phrase("只接受配对的 Mac {0}。不会以明文发送密钥。","Only paired Mac {0} is accepted. The key is not sent in plaintext.");
        public static readonly Phrase DdcWrite=new Phrase("DDC 写入失败，错误码 {0}。","DDC write failed with error {0}.");
        public static readonly Phrase StartupChanged=new Phrase("已更新当前账户的登录启动设置。","Sign-in settings updated for this account.");
        public static readonly Phrase UnknownOption=new Phrase("无法识别此启动参数。","Unknown launch option.");
        public static readonly Phrase AlreadyRunning=new Phrase("屏幕管家已在运行。请从托盘打开已有窗口，更新前先退出旧版。","ScreenPilot is running. Open it from the system tray, or quit before updating.");
        public static readonly Phrase StartFailure=new Phrase("无法完成操作。请检查配置文件与账户权限。({0})","Could not complete the operation. Check settings and account permissions. ({0})");
        public static readonly Phrase SelfTest=new Phrase("协议和 USB 模拟自检通过。未发送显示器命令。","Protocol and USB simulation tests passed. No display commands sent.");
    }
}
