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
    static string InstalledApp {
        get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"ScreenPilotBridge","ScreenPilotBridge.exe"); }
    }
    static void WithShortcut(string path,Action<object> use) {
        Type shellType=Type.GetTypeFromProgID("WScript.Shell");object shell=Activator.CreateInstance(shellType);
        try {
            object shortcut=shellType.InvokeMember("CreateShortcut",BindingFlags.InvokeMethod,null,shell,new object[]{path});
            try { use(shortcut); }
            finally { System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shortcut); }
        } finally { System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell); }
    }
    // Resolve only on explicit install. Never rename an existing shortcut when
    // changing languages or overwrite a look-alike shortcut to another program.
    static string DesktopShortcut() {
        var desktop=Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
        return AppLanguage.ShortcutPath(desktop,delegate(string path) {
            string target=null;
            WithShortcut(path,delegate(object shortcut) {
                target=shortcut.GetType().InvokeMember("TargetPath",BindingFlags.GetProperty,null,shortcut,null) as string;
            });
            return String.Equals(target,InstalledApp,StringComparison.OrdinalIgnoreCase);
        });
    }
    static void InstallLocal() {
        string link=DesktopShortcut(),target=InstalledApp,folder=Path.GetDirectoryName(target);
        Directory.CreateDirectory(folder);
        string source=Assembly.GetExecutingAssembly().Location;
        if(!String.Equals(Path.GetFullPath(source),Path.GetFullPath(target),StringComparison.OrdinalIgnoreCase)) File.Copy(source,target,true);
        foreach(string name in new string[]{"Network-Diagnostics.cmd","Network-Diagnostics.ps1"}) {
            string origin=Path.Combine(Path.GetDirectoryName(source),name),destination=Path.Combine(folder,name);
            if(File.Exists(origin) && !String.Equals(Path.GetFullPath(origin),Path.GetFullPath(destination),StringComparison.OrdinalIgnoreCase)) File.Copy(origin,destination,true);
        }
        WithShortcut(link,delegate(object shortcut) {
            var type=shortcut.GetType();type.InvokeMember("TargetPath",BindingFlags.SetProperty,null,shortcut,new object[]{target});
            type.InvokeMember("WorkingDirectory",BindingFlags.SetProperty,null,shortcut,new object[]{folder});
            type.InvokeMember("Description",BindingFlags.SetProperty,null,shortcut,new object[]{Words.Summary.ToString()});
            type.InvokeMember("Save",BindingFlags.InvokeMethod,null,shortcut,null);
        });
    }
    static bool SetupNetworkWindow(Settings current) {
        using(var icon=BrandIcon())
        using(var form=new Form { Icon=icon,ClientSize=new Size(620,346),StartPosition=FormStartPosition.CenterScreen,
            Font=new Font("Segoe UI",10),FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=false })
        using(var ui=new Translations()) {
            ui.Caption(form,Words.PairTitle);
            var language=ui.LanguageRow(form);language.Location=new Point(20,16);
            var ipLabel=ui.Caption(new Label { Left=20,Top=65,Width=580,Height=24 },Words.WindowsAddress);
            var ip=ui.Name(new ComboBox { Left=20,Top=90,Width=580,DropDownStyle=ComboBoxStyle.DropDownList },Words.NetworkAdapter);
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
            var label=ui.Caption(new Label { Left=20,Top=135,Width=580,Height=24 },Words.MacAddress);
            // Only the accessible name is bound. The editable text and adapter
            // selection belong to this draft until the user explicitly saves.
            var mac=ui.Name(new TextBox { Left=20,Top=160,Width=580,Text=current.MacIP??"" },Words.MacAddress);
            var note=new StatusLabel { Left=20,Top=207,Width=580,Height=68,ForeColor=Color.DimGray };
            note.Message=addresses.Count==0?Words.NoAddress:Words.ChooseAdapter;
            ui.Bind(note.RefreshLanguage);
            var cancel=ui.Caption(new Button { Left=315,Top=292,Width=120,Height=34,DialogResult=DialogResult.Cancel },Words.Cancel);
            var save=ui.Caption(new Button { Left=450,Top=292,Width=150,Height=34,Enabled=addresses.Count>0 },Words.SavePairing);
            save.Click+=delegate {
                if(ip.SelectedIndex<0) { note.Message=Words.SelectAdapter;ip.Focus();return; }
                if(!PrivateIP(mac.Text.Trim())) { note.Message=Words.InvalidMac;mac.Focus();mac.SelectAll();return; }
                bool retainKey=current.NetworkEnabled && !String.IsNullOrEmpty(current.ProtectedKey) && current.MacIP==mac.Text.Trim();
                if(current.NetworkEnabled && !retainKey && !Confirm(form,Words.ChangePair,Words.NewKey)) return;
                try {
                    byte[] replacement=null;
                    if(!retainKey) { replacement=new byte[32];using(var rng=RandomNumberGenerator.Create()) rng.GetBytes(replacement); }
                    current.SavePairing(addresses[ip.SelectedIndex],mac.Text.Trim(),replacement,Save);
                } catch(Exception) {
                    note.Message=Words.PairSaveError;
                    return;
                }
                form.DialogResult=DialogResult.OK;form.Close();
            };
            form.Controls.AddRange(new Control[]{language,ipLabel,ip,label,mac,note,cancel,save});form.AcceptButton=save;form.CancelButton=cancel;
            return form.ShowDialog()==DialogResult.OK;
        }
    }
}
