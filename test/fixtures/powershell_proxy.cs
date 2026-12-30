// Tiny diagnostic proxy named powershell.exe used by the Windows old-updater
// test. It records the exact command line received from the real v1.5.38
// executable, forwards it to Windows PowerShell, and records the helper's
// output and exit code.
using System;
using System.Diagnostics;
using System.IO;
using System.Text;

static class PowerShellProxy
{
    private static string Quote(string value)
    {
        if (value.Length > 0 &&
            value.IndexOfAny(new char[] { ' ', '\t', '\n', '\v', '"' }) < 0)
        {
            return value;
        }
        StringBuilder builder = new StringBuilder();
        builder.Append('"');
        foreach (char c in value)
        {
            if (c == '"') builder.Append('\\');
            builder.Append(c);
        }
        builder.Append('"');
        return builder.ToString();
    }

    private static int Main(string[] args)
    {
        string logPath = Environment.GetEnvironmentVariable("SRT_PROXY_LOG");
        StringBuilder log = new StringBuilder();
        log.AppendLine("PROXY_START pid=" + Process.GetCurrentProcess().Id);
        log.AppendLine("WORKDIR=" + Environment.CurrentDirectory);
        foreach (string arg in args)
        {
            log.AppendLine("ARG=[" + arg + "]");
        }
        try
        {
            string systemRoot = Environment.GetEnvironmentVariable("SystemRoot");
            string realPowerShell = Path.Combine(
                Path.Combine(
                    Path.Combine(systemRoot, "System32"),
                    "WindowsPowerShell"),
                Path.Combine("v1.0", "powershell.exe"));
            log.AppendLine("REAL=" + realPowerShell);
            StringBuilder commandLine = new StringBuilder();
            for (int i = 0; i < args.Length; i++)
            {
                if (i > 0) commandLine.Append(' ');
                commandLine.Append(Quote(args[i]));
            }
            ProcessStartInfo info = new ProcessStartInfo(realPowerShell);
            info.Arguments = commandLine.ToString();
            info.UseShellExecute = false;
            info.RedirectStandardOutput = true;
            info.RedirectStandardError = true;
            info.WorkingDirectory = Environment.CurrentDirectory;
            using (Process child = Process.Start(info))
            {
                string stdout = child.StandardOutput.ReadToEnd();
                string stderr = child.StandardError.ReadToEnd();
                child.WaitForExit();
                log.AppendLine("CHILD_EXIT=" + child.ExitCode);
                log.AppendLine("CHILD_STDOUT=" + stdout);
                log.AppendLine("CHILD_STDERR=" + stderr);
            }
        }
        catch (Exception error)
        {
            log.AppendLine("PROXY_ERROR=" + error);
        }
        try
        {
            if (!string.IsNullOrEmpty(logPath))
            {
                File.AppendAllText(logPath, log.ToString());
            }
        }
        catch
        {
        }
        return 0;
    }
}
