using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Principal;
using System.Windows.Forms;

[assembly: AssemblyTitle("PS3 USB Formatter")]
[assembly: AssemblyDescription("Prepara pendrives y discos USB para PlayStation 3")]
[assembly: AssemblyProduct("PS3 USB Formatter")]
[assembly: AssemblyCompany("HydraBoss9889")]
[assembly: AssemblyCopyright("By HydraBoss9889")]
[assembly: AssemblyVersion("0.1.0.0")]
[assembly: AssemblyFileVersion("0.1.0.0")]

internal static class Program
{
    private const string ScriptResourceName = "PS3_USB_Formatter.ps1";
    private const string ScriptFileName = "PS3_USB_Formatter.ps1";
    private const string LogFileName = "PS3_USB_Formatter_log.txt";

    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            string exePath = Assembly.GetExecutingAssembly().Location;
            string exeDir = Path.GetDirectoryName(exePath);
            string appDataDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "PS3_USB_Formatter");

            string scriptPath = Path.Combine(exeDir, ScriptFileName);
            bool externalScript = File.Exists(scriptPath);

            if (!externalScript)
            {
                Directory.CreateDirectory(appDataDir);
                scriptPath = Path.Combine(appDataDir, ScriptFileName);
                ExtractResource(ScriptResourceName, scriptPath);
            }

            string logPath;
            if (externalScript && CanWriteTo(exeDir))
            {
                logPath = Path.Combine(exeDir, LogFileName);
            }
            else
            {
                Directory.CreateDirectory(appDataDir);
                logPath = Path.Combine(appDataDir, LogFileName);
            }

            string mode = args.Length > 0 ? args[0].ToLowerInvariant() : string.Empty;
            string extraArgs = string.Empty;
            bool waitForExit = false;

            if (mode == "--selftest" || mode == "/selftest")
            {
                extraArgs = " -SelfTest";
                waitForExit = true;
            }
            else if (mode == "--uitest" || mode == "/uitest")
            {
                extraArgs = " -UiTest";
                waitForExit = true;
            }

            string powershellPath = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe");
            if (!File.Exists(powershellPath))
            {
                powershellPath = "powershell.exe";
            }

            string arguments =
                "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"" +
                scriptPath + "\" -LogFile \"" + logPath + "\"" + extraArgs;

            ProcessStartInfo startInfo = new ProcessStartInfo();
            startInfo.FileName = powershellPath;
            startInfo.Arguments = arguments;
            startInfo.WorkingDirectory = externalScript ? exeDir : appDataDir;
            startInfo.WindowStyle = ProcessWindowStyle.Hidden;

            if (waitForExit)
            {
                startInfo.UseShellExecute = false;
                startInfo.CreateNoWindow = true;
                startInfo.RedirectStandardOutput = true;
                startInfo.RedirectStandardError = true;

                using (Process process = Process.Start(startInfo))
                {
                    string stdout = process.StandardOutput.ReadToEnd();
                    string stderr = process.StandardError.ReadToEnd();
                    process.WaitForExit();

                    try
                    {
                        string testOutput = Path.Combine(Path.GetTempPath(), "ps3_formatter_launcher_test.txt");
                        File.WriteAllText(testOutput, stdout + Environment.NewLine + stderr);
                    }
                    catch
                    {
                    }

                    return process.ExitCode;
                }
            }

            startInfo.UseShellExecute = true;
            if (!IsAdministrator())
            {
                startInfo.Verb = "runas";
            }

            Process.Start(startInfo);
            return 0;
        }
        catch (Win32Exception ex)
        {
            // 1223 = el usuario cancelo el aviso de UAC.
            if (ex.NativeErrorCode != 1223)
            {
                ShowError(ex.Message);
            }
            return ex.NativeErrorCode == 1223 ? 0 : 1;
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
            return 1;
        }
    }

    private static bool IsAdministrator()
    {
        using (WindowsIdentity identity = WindowsIdentity.GetCurrent())
        {
            WindowsPrincipal principal = new WindowsPrincipal(identity);
            return principal.IsInRole(WindowsBuiltInRole.Administrator);
        }
    }

    private static bool CanWriteTo(string directory)
    {
        string probe = Path.Combine(
            directory,
            ".ps3_formatter_write_test_" + Guid.NewGuid().ToString("N") + ".tmp");

        try
        {
            File.WriteAllText(probe, "test");
            File.Delete(probe);
            return true;
        }
        catch
        {
            try
            {
                if (File.Exists(probe))
                {
                    File.Delete(probe);
                }
            }
            catch
            {
            }
            return false;
        }
    }

    private static void ExtractResource(string resourceName, string destination)
    {
        using (Stream input = Assembly.GetExecutingAssembly().GetManifestResourceStream(resourceName))
        {
            if (input == null)
            {
                throw new InvalidOperationException(
                    "No se encontro el recurso interno " + resourceName + ".");
            }

            using (FileStream output = new FileStream(destination, FileMode.Create, FileAccess.Write))
            {
                byte[] buffer = new byte[81920];
                int read;
                while ((read = input.Read(buffer, 0, buffer.Length)) > 0)
                {
                    output.Write(buffer, 0, read);
                }
            }
        }
    }

    private static void ShowError(string message)
    {
        MessageBox.Show(
            "No se pudo iniciar el formateador:\r\n\r\n" + message,
            "PS3 USB Formatter",
            MessageBoxButtons.OK,
            MessageBoxIcon.Error);
    }
}
