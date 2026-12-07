using System;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Diagnostics;
using System.Windows.Forms;

internal static class PortableLauncher {
    [STAThread]
    private static void Main() {
        try {
            var assembly = Assembly.GetExecutingAssembly();
            var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "JCOMS", "Packages");
            Directory.CreateDirectory(root);
            var version = Path.Combine(root, assembly.ManifestModule.ModuleVersionId.ToString("N"));
            if (!Directory.Exists(version)) {
                var stage = Path.Combine(root, Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(stage);
                try {
                    using (var stream = assembly.GetManifestResourceStream("dashboard.zip"))
                    using (var archive = new ZipArchive(stream, ZipArchiveMode.Read)) {
                        archive.ExtractToDirectory(stage);
                    }
                    try { Directory.Move(stage, version); }
                    catch (IOException) { if (!Directory.Exists(version)) throw; }
                } finally { if (Directory.Exists(stage)) Directory.Delete(stage, true); }
            }
            Process.Start(new ProcessStartInfo(Path.Combine(version, "rhc_monitor_v2.exe")) { WorkingDirectory = version, UseShellExecute = false });
        } catch (Exception ex) {
            MessageBox.Show("프로그램을 시작할 수 없습니다.\n" + ex.Message, "JCOMS V2", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}