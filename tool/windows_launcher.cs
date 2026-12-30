// Stable Windows launcher for Study Review Tracker.
//
// The installation root keeps this small launcher as StudyReviewTracker.exe
// and stores the real Flutter bundle in the `app` folder beside it. Every
// update swaps only the `app` folder, so the installation root and this
// launcher never disappear during an update. If a crash leaves `app` missing
// or incomplete, the launcher restores the newest complete backup (or complete
// staging folder when no backup survived) before it starts the app. The app's
// own startup recovery then removes any remaining staging, backup and helper
// script files.
//
// Built by .github/workflows/build-windows.yml with the .NET Framework csc.exe
// (C# 5 compatible; no newer language features).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

internal static class Launcher
{
    private const string AppFolder = "app";
    private const string Executable = "StudyReviewTracker.exe";
    private const string StagingPrefix = ".app.staging-";
    private const string BackupPrefix = ".app.backup-";

    private static readonly string[] RequiredFiles = new string[]
    {
        "StudyReviewTracker.exe",
        "flutter_windows.dll",
        "data/app.so",
        "data/icudtl.dat",
    };

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern int MessageBoxW(
        IntPtr hWnd, string text, string caption, uint type);

    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            string root = AppDomain.CurrentDomain.BaseDirectory.TrimEnd(
                Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            string appDir = Path.Combine(root, AppFolder);
            if (!IsComplete(appDir))
            {
                foreach (string candidate in RecoveryCandidates(root))
                {
                    try
                    {
                        if (Directory.Exists(appDir))
                        {
                            Directory.Delete(appDir, true);
                        }
                        else if (File.Exists(appDir))
                        {
                            File.Delete(appDir);
                        }
                        Directory.Move(candidate, appDir);
                        if (IsComplete(appDir)) break;
                    }
                    catch
                    {
                        // Try the next complete copy. If none works, report the
                        // missing installation below instead of starting a
                        // half-written folder.
                    }
                }
            }

            string appExe = Path.Combine(appDir, Executable);
            if (!IsComplete(appDir) || !File.Exists(appExe))
            {
                CleanupBrokenState(root, appDir);
                ShowError(
                    "پوشهٔ سالم برنامه پیدا نشد و نسخهٔ کاملی هم برای بازیابی " +
                    "وجود ندارد. برنامه را دوباره نصب کن.");
                return 1;
            }

            ProcessStartInfo start = new ProcessStartInfo();
            start.FileName = appExe;
            start.WorkingDirectory = appDir;
            start.UseShellExecute = false;
            start.Arguments = JoinArguments(args);
            Process.Start(start);
            return 0;
        }
        catch (Exception error)
        {
            ShowError(
                "اجرای برنامه ممکن نشد. دوباره تلاش کن.\n\n" + error.Message);
            return 1;
        }
    }

    private static bool IsComplete(string directory)
    {
        try
        {
            if (!Directory.Exists(directory)) return false;
            foreach (string relative in RequiredFiles)
            {
                string path = Path.Combine(directory, relative);
                FileInfo info = new FileInfo(path);
                if (!info.Exists || info.Length <= 0) return false;
            }
            return true;
        }
        catch
        {
            return false;
        }
    }

    private static List<string> RecoveryCandidates(string root)
    {
        List<string> backups = new List<string>();
        List<string> stagings = new List<string>();
        try
        {
            foreach (string directory in Directory.GetDirectories(root))
            {
                string name = Path.GetFileName(directory);
                if (name.StartsWith(BackupPrefix, StringComparison.Ordinal))
                {
                    backups.Add(directory);
                }
                else if (name.StartsWith(StagingPrefix, StringComparison.Ordinal))
                {
                    stagings.Add(directory);
                }
            }
        }
        catch
        {
            // Return whatever was listed before the error.
        }
        Comparison<string> newestFirst = delegate(string a, string b)
        {
            DateTime left = SafeModified(a);
            DateTime right = SafeModified(b);
            int byTime = right.CompareTo(left);
            if (byTime != 0) return byTime;
            return string.CompareOrdinal(
                Path.GetFileName(b), Path.GetFileName(a));
        };
        backups.Sort(newestFirst);
        stagings.Sort(newestFirst);
        List<string> ordered = new List<string>();
        foreach (string backup in backups)
        {
            if (IsComplete(backup)) ordered.Add(backup);
        }
        foreach (string staging in stagings)
        {
            if (IsComplete(staging)) ordered.Add(staging);
        }
        return ordered;
    }

    private static DateTime SafeModified(string directory)
    {
        try
        {
            return Directory.GetLastWriteTimeUtc(directory);
        }
        catch
        {
            return DateTime.MinValue;
        }
    }

    private static string JoinArguments(string[] args)
    {
        if (args == null || args.Length == 0) return string.Empty;
        StringBuilder builder = new StringBuilder();
        for (int i = 0; i < args.Length; i++)
        {
            if (i > 0) builder.Append(' ');
            builder.Append(Quote(args[i]));
        }
        return builder.ToString();
    }

    private static string Quote(string value)
    {
        if (value.Length > 0 && value.IndexOfAny(
                new char[] { ' ', '\t', '\n', '\v', '"' }) < 0)
        {
            return value;
        }
        StringBuilder builder = new StringBuilder();
        builder.Append('"');
        int backslashes = 0;
        for (int i = 0; i < value.Length; i++)
        {
            char c = value[i];
            if (c == '\\')
            {
                backslashes++;
            }
            else if (c == '"')
            {
                builder.Append('\\', backslashes * 2 + 1);
                builder.Append('"');
                backslashes = 0;
            }
            else
            {
                builder.Append('\\', backslashes);
                builder.Append(c);
                backslashes = 0;
            }
        }
        builder.Append('\\', backslashes * 2);
        builder.Append('"');
        return builder.ToString();
    }

    /// Removes a broken app folder, incomplete backup/staging folders and
    /// stale helper scripts when no complete copy can be restored. Complete
    /// copies are kept because they may still be recoverable by hand. The
    /// launcher itself and any unrelated files are never removed.
    private static void CleanupBrokenState(string root, string appDir)
    {
        try
        {
            if (Directory.Exists(appDir) && !IsComplete(appDir))
            {
                try { Directory.Delete(appDir, true); }
                catch { }
            }
            else if (File.Exists(appDir))
            {
                try { File.Delete(appDir); }
                catch { }
            }
        }
        catch { }
        try
        {
            foreach (string directory in Directory.GetDirectories(root))
            {
                string name = Path.GetFileName(directory);
                if (!name.StartsWith(BackupPrefix, StringComparison.Ordinal) &&
                    !name.StartsWith(StagingPrefix, StringComparison.Ordinal))
                {
                    continue;
                }
                if (IsComplete(directory)) continue;
                try { Directory.Delete(directory, true); }
                catch { }
            }
            foreach (string file in Directory.GetFiles(root))
            {
                string name = Path.GetFileName(file);
                if (!name.StartsWith(".app.apply-", StringComparison.Ordinal) ||
                    !name.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }
                try { File.Delete(file); }
                catch { }
            }
        }
        catch
        {
            // Keep whatever could not be removed; the error still reports the
            // missing healthy app and the exit code is non-zero.
        }
    }

    private static void ShowError(string message)
    {
        try
        {
            // The windowed exe inherits a redirected stderr pipe without a
            // console code page; write UTF-8 bytes directly so the Persian
            // message reaches the caller unchanged instead of turning into
            // question marks under the ANSI/OEM code page.
            byte[] line = Encoding.UTF8.GetBytes(
                "Study Review Tracker launcher error: " + message +
                Environment.NewLine);
            Stream stderr = Console.OpenStandardError();
            stderr.Write(line, 0, line.Length);
            stderr.Flush();
        }
        catch
        {
            // A windowed exe without a redirected stderr has no stream to
            // write; the dialog and exit code still report the failure.
        }
        if (Environment.GetEnvironmentVariable(
                "SRT_LAUNCHER_NO_DIALOG") == "1")
        {
            return;
        }
        try
        {
            MessageBoxW(IntPtr.Zero, message, "Study Review Tracker", 0x10u);
        }
        catch
        {
            // No interactive desktop is available; stderr and the exit code
            // still report the failure.
        }
    }
}
