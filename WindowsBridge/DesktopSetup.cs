using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Drawing;
using System.Windows.Forms;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;

public static partial class ScreenPilotBridge {
    static void InstallLocal() {
        string folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"ScreenPilotBridge");
        Directory.CreateDirectory(folder);
        string target=Path.Combine(folder,"ScreenPilotBridge.exe"),source=Assembly.GetExecutingAssembly().Location;
        if(!String.Equals(Path.GetFullPath(source),Path.GetFullPath(target),StringComparison.OrdinalIgnoreCase)) File.Copy(source,target,true);
        foreach(string name in new string[]{"Network-Diagnostics.cmd","Network-Diagnostics.ps1"}) {
            string origin=Path.Combine(Path.GetDirectoryName(source),name),destination=Path.Combine(folder,name);
            if(File.Exists(origin) && !String.Equals(Path.GetFullPath(origin),Path.GetFullPath(destination),StringComparison.OrdinalIgnoreCase)) File.Copy(origin,destination,true);
        }
        Type shellType=Type.GetTypeFromProgID("WScript.Shell");object shell=Activator.CreateInstance(shellType);
        try {
            object shortcut=shellType.InvokeMember("CreateShortcut",BindingFlags.InvokeMethod,null,shell,new object[]{Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),"屏幕管家.lnk")});
            try {
                var type=shortcut.GetType();type.InvokeMember("TargetPath",BindingFlags.SetProperty,null,shortcut,new object[]{target});
                type.InvokeMember("WorkingDirectory",BindingFlags.SetProperty,null,shortcut,new object[]{folder});
                type.InvokeMember("Save",BindingFlags.InvokeMethod,null,shortcut,null);
            } finally { System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shortcut); }
        } finally { System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell); }
    }
    static bool SetupNetworkWindow(Settings current) {
        using(var icon=BrandIcon())
        using(var form=new Form { Icon=icon, Text="Windows 与 Mac 配对",ClientSize=new Size(560,260),StartPosition=FormStartPosition.CenterScreen,Font=new Font("Segoe UI",10),FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=false }) {
            var ipLabel=new Label { Text="Windows 局域网地址",Left=20,Top=20,Width=520 };
            var ip=new ComboBox { Left=20,Top=45,Width=520,DropDownStyle=ComboBoxStyle.DropDownList,AccessibleName="Windows 局域网地址与网卡" };
            var addresses=new List<string>();
            foreach(var ni in NetworkInterface.GetAllNetworkInterfaces()) {
                if(ni.OperationalStatus!=OperationalStatus.Up) continue;
                foreach(var addr in ni.GetIPProperties().UnicastAddresses) {
                    string host=addr.Address.ToString();
                    if(addr.Address.AddressFamily!=AddressFamily.InterNetwork || !PrivateIP(host) || addresses.Contains(host)) continue;
                    addresses.Add(host);
                    ip.Items.Add(host+"  ·  "+ni.Name);
                }
            }
            // A VPN or a virtual adapter can otherwise silently take the first slot.
            ip.SelectedIndex=addresses.Count==1?0:addresses.IndexOf(ActiveListenIP??current.ListenIP);
            var label=new Label { Text="允许连接的 Mac 局域网 IPv4 地址",Left=20,Top=90,Width=520 };
            var mac=new TextBox { Left=20,Top=115,Width=520,Text=current.MacIP??"",AccessibleName="允许连接的 Mac 局域网 IPv4 地址" };
            var note=new Label { Left=20,Top=155,Width=520,Height=44,Text=addresses.Count==0
                ?"未找到局域网地址。连接与 Mac 相同的网络后重新打开配对设置。"
                :"请选择与 Mac 通信的网卡。保存后从系统托盘退出并重新打开程序。",ForeColor=Color.DimGray };
            var cancel=new Button { Text="取消",Left=310,Top=205,Width=105,Height=32,DialogResult=DialogResult.Cancel };
            var save=new Button { Text="保存配对",Left=425,Top=205,Width=115,Height=32,Enabled=addresses.Count>0 };
            save.Click+=delegate {
                if(ip.SelectedIndex<0) { note.Text="请选择 Windows 连接 Mac 使用的网卡。";ip.Focus();return; }
                if(!PrivateIP(mac.Text.Trim())) { note.Text="请填写有效的 Mac 局域网 IPv4 地址。";mac.Focus();mac.SelectAll();return; }
                bool retainKey=current.NetworkEnabled && !String.IsNullOrEmpty(current.ProtectedKey) && current.MacIP==mac.Text.Trim();
                if(current.NetworkEnabled && !retainKey && MessageBox.Show(form,"更改允许连接的 Mac 将生成新密钥。继续并重新配对？","更改配对",MessageBoxButtons.YesNo,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)!=DialogResult.Yes) return;
                try {
                    byte[] replacement=null;
                    if(!retainKey) { replacement=new byte[32];using(var rng=RandomNumberGenerator.Create()) rng.GetBytes(replacement); }
                    current.SavePairing(addresses[ip.SelectedIndex],mac.Text.Trim(),replacement,Save);
                } catch(Exception) {
                    note.Text="配对保存失败，已保留原设置。请检查当前账户和配置文件权限。";
                    return;
                }
                form.DialogResult=DialogResult.OK;form.Close();
            };
            form.Controls.AddRange(new Control[]{ipLabel,ip,label,mac,note,cancel,save});form.AcceptButton=save;form.CancelButton=cancel;
            return form.ShowDialog()==DialogResult.OK;
        }
    }
}
