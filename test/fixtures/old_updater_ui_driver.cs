// UI driver used only by test/legacy_upgrade_1538_test.dart on Windows.
//
// It launches the real published v1.5.38 StudyReviewTracker.exe from the old
// flat install, clicks through the real update dialog with Windows UI
// Automation, waits for the old process to exit, and then waits for the new
// installed app (from the app/ folder) to open its window. The UI labels are
// passed in as arguments so this source stays pure ASCII and matches the real
// strings from the old release exactly.
//
// Built by the test with the .NET Framework csc.exe (C# 5 compatible).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Automation;

static class OldUpdaterUiDriver
{
    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool SetCursorPos(int x, int y);

    [DllImport("user32.dll")]
    private static extern void mouse_event(
        uint flags, uint dx, uint dy, uint data, UIntPtr extraInfo);

    private const uint MouseLeftDown = 0x0002;
    private const uint MouseLeftUp = 0x0004;

    private static Stream _out;
    private static Stream _err;
    private static IntPtr _mainHwnd = IntPtr.Zero;

    private static void WriteLine(Stream stream, string text)
    {
        byte[] bytes = Encoding.UTF8.GetBytes(text + "\n");
        stream.Write(bytes, 0, bytes.Length);
        stream.Flush();
    }

    private static void Log(string text)
    {
        WriteLine(_out, text);
    }

    private static void Error(string text)
    {
        WriteLine(_err, text);
    }

    private static int Main(string[] args)
    {
        _out = Console.OpenStandardOutput();
        _err = Console.OpenStandardError();
        try
        {
            if (args.Length < 9)
            {
                throw new Exception(
                    "usage: driver <oldExe> <installRoot> <menuLabel> " +
                    "<updateItem> <downloadButton> <installButton> " +
                    "<retryButton> <newAppTitle> <compactMenuLabel>");
            }
            string oldExe = Path.GetFullPath(args[0]);
            string installRoot = Path.GetFullPath(args[1]);
            string menuLabel = args[2];
            string updateItem = args[3];
            string downloadButton = args[4];
            string installButton = args[5];
            string retryButton = args[6];
            string newAppTitle = args[7];
            string compactMenuLabel = args[8];
            string proxyDir = args.Length > 9 ? args[9] : "";
            string proxyLog = args.Length > 10 ? args[10] : "";

            if (!File.Exists(oldExe))
            {
                throw new Exception("Old executable not found: " + oldExe);
            }

            Process oldApp = LaunchOldApp(
                oldExe, installRoot, proxyDir, proxyLog);
            Log("OLD_PID=" + oldApp.Id);
            AutomationElement window = WaitForMainWindow(oldApp, 90000);
            Log("OLD_WINDOW_READY=1");

            AutomateUpdate(
                oldApp,
                window,
                menuLabel,
                updateItem,
                downloadButton,
                installButton,
                retryButton,
                compactMenuLabel);

            WaitForOldExit(oldApp);
            Log("OLD_EXIT=" + oldApp.ExitCode);

            WaitForNewApp(installRoot, newAppTitle);
            return 0;
        }
        catch (Exception error)
        {
            Error("DRIVER_ERROR: " + error);
            return 1;
        }
    }

    private static Process LaunchOldApp(
        string oldExe, string installRoot, string proxyDir, string proxyLog)
    {
        ProcessStartInfo info = new ProcessStartInfo(oldExe);
        info.WorkingDirectory = installRoot;
        info.UseShellExecute = false;
        info.EnvironmentVariables["SRT_LAUNCHER_NO_DIALOG"] = "1";
        if (!string.IsNullOrEmpty(proxyDir))
        {
            string currentPath = Environment.GetEnvironmentVariable("PATH") ?? "";
            info.EnvironmentVariables["PATH"] = proxyDir + ";" + currentPath;
            info.EnvironmentVariables["SRT_PROXY_LOG"] = proxyLog;
        }
        Process process = Process.Start(info);
        if (process == null)
        {
            throw new Exception("Could not start the old executable");
        }
        return process;
    }

    private static AutomationElement WaitForMainWindow(
        Process process, int timeoutMs)
    {
        Stopwatch watch = Stopwatch.StartNew();
        while (watch.ElapsedMilliseconds < timeoutMs)
        {
            if (process.HasExited)
            {
                throw new Exception(
                    "Old app exited before showing a window, code " +
                    process.ExitCode);
            }
            process.Refresh();
            IntPtr handle = process.MainWindowHandle;
            if (handle != IntPtr.Zero)
            {
                try
                {
                    AutomationElement element = AutomationElement.FromHandle(handle);
                    if (element != null)
                    {
                        _mainHwnd = handle;
                        ShowWindow(handle, 3);
                        SetForegroundWindow(handle);
                        Thread.Sleep(500);
                        return element;
                    }
                }
                catch (ElementNotAvailableException)
                {
                    // Window is still being created; retry.
                }
            }
            Thread.Sleep(300);
        }
        throw new Exception("Old app window did not appear within timeout");
    }

    private static void AutomateUpdate(
        Process oldApp,
        AutomationElement window,
        string menuLabel,
        string updateItem,
        string downloadButton,
        string installButton,
        string retryButton,
        string compactMenuLabel)
    {
        int pid = oldApp.Id;

        AutomationElement menuTarget;
        string menuMatched = WaitForAny(
            pid,
            new string[] { menuLabel, compactMenuLabel },
            60000,
            out menuTarget);
        if (menuMatched == null)
        {
            throw new Exception(
                "The main menu button was not found\n" + DumpTree(pid));
        }
        Activate(menuTarget);
        BringToFront();
        Thread.Sleep(500);
        Log("CLICKED_MENU=1");
        ClickLabel(pid, updateItem, 30000);
        Log("CLICKED_UPDATE_ITEM=1");

        AutomationElement target = null;
        string matched;
        bool readyToDownload = false;
        for (int attempt = 0; attempt < 4; attempt++)
        {
            matched = WaitForAny(
                pid,
                new string[] { downloadButton, retryButton },
                120000,
                out target);
            if (matched == downloadButton)
            {
                readyToDownload = true;
                break;
            }
            Log("RETRY_CHECK=" + (attempt + 1));
            Activate(target);
            BringToFront();
            Thread.Sleep(700);
        }
        if (!readyToDownload)
        {
            throw new Exception(
                "The update dialog never offered the download button\n" +
                DumpTree(pid));
        }

        Activate(target);
        BringToFront();
        Log("CLICKED_DOWNLOAD=1");

        bool readyToInstall = false;
        for (int attempt = 0; attempt < 4; attempt++)
        {
            matched = WaitForAny(
                pid,
                new string[] { installButton, retryButton },
                300000,
                out target);
            if (matched == installButton)
            {
                readyToInstall = true;
                break;
            }
            Log("RETRY_DOWNLOAD=" + (attempt + 1));
            Activate(target);
            BringToFront();
            Thread.Sleep(700);
        }
        if (!readyToInstall)
        {
            throw new Exception(
                "The downloaded update never offered the install button\n" +
                DumpTree(pid));
        }

        Activate(target);
        BringToFront();
        Log("CLICKED_INSTALL=1");
    }

    private static void WaitForOldExit(Process oldApp)
    {
        Stopwatch watch = Stopwatch.StartNew();
        while (watch.ElapsedMilliseconds < 90000)
        {
            if (oldApp.HasExited) return;
            Thread.Sleep(250);
        }
        string tree = "";
        try
        {
            tree = DumpTree(oldApp.Id);
        }
        catch (Exception dumpError)
        {
            tree = "could not dump UI: " + dumpError.Message;
        }
        try
        {
            oldApp.Kill();
        }
        catch
        {
        }
        throw new Exception(
            "Old app did not exit after install was clicked\n" + tree);
    }

    private static void WaitForNewApp(string installRoot, string newAppTitle)
    {
        string expectedExe = Path.GetFullPath(
            Path.Combine(Path.Combine(installRoot, "app"),
                "StudyReviewTracker.exe"));
        Process app = null;
        HashSet<string> loggedPaths = new HashSet<string>();
        Stopwatch watch = Stopwatch.StartNew();
        while (watch.ElapsedMilliseconds < 90000 && app == null)
        {
            Process[] processes = Process.GetProcessesByName("StudyReviewTracker");
            foreach (Process candidate in processes)
            {
                if (candidate.Id == Process.GetCurrentProcess().Id)
                {
                    candidate.Dispose();
                    continue;
                }
                try
                {
                    string rawPath = candidate.MainModule.FileName;
                    string path = Path.GetFullPath(rawPath);
                    if (loggedPaths.Add(path))
                    {
                        Log("SEEN_STUDY_PROCESS=" + candidate.Id + "|" +
                            candidate.MainWindowTitle + "|" + path);
                    }
                    bool exact = string.Equals(
                        path, expectedExe, StringComparison.OrdinalIgnoreCase);
                    if (exact)
                    {
                        app = candidate;
                        Log("MATCHED_APP_PATH=" + path);
                        break;
                    }
                }
                catch
                {
                    // Process may exit or be inaccessible; try the next one.
                }
                candidate.Dispose();
            }
            if (app == null) Thread.Sleep(150);
        }
        if (app == null)
        {
            throw new Exception(
                "New app process did not start from " + expectedExe + "\n" +
                DescribeState(installRoot));
        }
        Log("NEW_APP_PID=" + app.Id);

        string title = "";
        watch.Restart();
        bool newAppExited = false;
        while (watch.ElapsedMilliseconds < 90000)
        {
            try
            {
                app.Refresh();
                if (app.HasExited)
                {
                    newAppExited = true;
                    break;
                }
                if (app.MainWindowHandle != IntPtr.Zero)
                {
                    try
                    {
                        AutomationElement element =
                            AutomationElement.FromHandle(app.MainWindowHandle);
                        string name = element.Current.Name;
                        if (!string.IsNullOrEmpty(name))
                        {
                            title = name;
                            break;
                        }
                    }
                    catch (ElementNotAvailableException)
                    {
                        // Window is still being created; retry.
                    }
                }
            }
            catch (InvalidOperationException)
            {
                newAppExited = true;
                break;
            }
            Thread.Sleep(250);
        }
        if (newAppExited)
        {
            throw new Exception(
                "New app exited before showing a window\n" +
                DescribeState(installRoot));
        }
        Log("NEW_WINDOW=" + title);
        if (title.IndexOf(newAppTitle, StringComparison.Ordinal) < 0)
        {
            try
            {
                app.Kill();
            }
            catch
            {
            }
            throw new Exception(
                "New app window title did not contain the expected text: " +
                title);
        }

        try
        {
            app.Kill();
            app.WaitForExit(5000);
        }
        catch
        {
        }
        KillProcessesUnder(installRoot);
    }

    private static string DescribeState(string installRoot)
    {
        StringBuilder builder = new StringBuilder();
        builder.AppendLine("STATE_BEGIN");
        try
        {
            string root = Path.GetFullPath(installRoot);
            builder.AppendLine("install_root=" + root);
            string[] dirs = Directory.GetDirectories(root);
            Array.Sort(dirs);
            foreach (string dir in dirs)
            {
                builder.AppendLine("dir=" + Path.GetFileName(dir));
                string[] children = Directory.GetDirectories(dir);
                foreach (string child in children)
                {
                    builder.AppendLine("  subdir=" + Path.GetFileName(child));
                }
                string[] files = Directory.GetFiles(dir);
                int shown = 0;
                foreach (string file in files)
                {
                    if (shown < 12)
                    {
                        builder.AppendLine("  file=" + Path.GetFileName(file) +
                            " size=" + new FileInfo(file).Length);
                    }
                    shown++;
                }
                if (shown > 12) builder.AppendLine("  ...files=" + shown);
            }
            string[] rootFiles = Directory.GetFiles(root);
            Array.Sort(rootFiles);
            foreach (string file in rootFiles)
            {
                builder.AppendLine("root_file=" + Path.GetFileName(file) +
                    " size=" + new FileInfo(file).Length);
            }
            string parent = Path.GetDirectoryName(root);
            if (!string.IsNullOrEmpty(parent))
            {
                string[] siblings = Directory.GetDirectories(parent);
                Array.Sort(siblings);
                foreach (string sibling in siblings)
                {
                    builder.AppendLine("sibling_dir=" + Path.GetFileName(sibling));
                }
                string[] siblingFiles = Directory.GetFiles(parent);
                foreach (string sibling in siblingFiles)
                {
                    builder.AppendLine("sibling_file=" + Path.GetFileName(sibling));
                }
            }
        }
        catch (Exception error)
        {
            builder.AppendLine("state listing failed: " + error.Message);
        }
        try
        {
            foreach (Process process in Process.GetProcesses())
            {
                string name = process.ProcessName;
                if (name.IndexOf("StudyReview", StringComparison.OrdinalIgnoreCase) < 0 &&
                    name.IndexOf("powershell", StringComparison.OrdinalIgnoreCase) < 0)
                {
                    continue;
                }
                string path = "";
                try { path = process.MainModule.FileName; } catch { }
                string title = "";
                try { title = process.MainWindowTitle; } catch { }
                builder.AppendLine("process=" + process.Id + "|" + name + "|" +
                    title + "|" + path);
                process.Dispose();
            }
        }
        catch (Exception error)
        {
            builder.AppendLine("process listing failed: " + error.Message);
        }
        builder.AppendLine("STATE_END");
        return builder.ToString();
    }

    private static void KillProcessesUnder(string installRoot)
    {
        string prefix = Path.GetFullPath(installRoot)
            .TrimEnd(Path.DirectorySeparatorChar) +
            Path.DirectorySeparatorChar;
        foreach (Process candidate in Process.GetProcesses())
        {
            try
            {
                string path = Path.GetFullPath(candidate.MainModule.FileName);
                if (path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                {
                    candidate.Kill();
                    candidate.WaitForExit(3000);
                }
            }
            catch
            {
            }
            candidate.Dispose();
        }
    }

    private static void ClickLabel(int pid, string label, int timeoutMs)
    {
        AutomationElement element = WaitForLabel(pid, label, timeoutMs, true);
        if (element == null)
        {
            element = WaitForLabel(pid, label, 5000, false);
        }
        if (element == null)
        {
            throw new Exception(
                "UI label not found: " + label + "\n" + DumpTree(pid));
        }
        Activate(element);
        BringToFront();
        Thread.Sleep(500);
    }

    private static void BringToFront()
    {
        if (_mainHwnd != IntPtr.Zero)
        {
            SetForegroundWindow(_mainHwnd);
        }
    }

    private static AutomationElement WaitForLabel(
        int pid, string label, int timeoutMs, bool exact)
    {
        Stopwatch watch = Stopwatch.StartNew();
        while (watch.ElapsedMilliseconds < timeoutMs)
        {
            AutomationElement found = FindByLabel(pid, label, exact);
            if (found != null) return found;
            Thread.Sleep(250);
        }
        return null;
    }

    private static string WaitForAny(
        int pid,
        string[] labels,
        int timeoutMs,
        out AutomationElement element)
    {
        Stopwatch watch = Stopwatch.StartNew();
        while (watch.ElapsedMilliseconds < timeoutMs)
        {
            List<AutomationElement> elements = CollectElements(pid);
            foreach (string label in labels)
            {
                AutomationElement exact = FindExactIn(elements, label);
                if (exact != null)
                {
                    element = exact;
                    return label;
                }
            }
            foreach (string label in labels)
            {
                AutomationElement loose = FindLooseIn(elements, label);
                if (loose != null)
                {
                    element = loose;
                    return label;
                }
            }
            Thread.Sleep(300);
        }
        element = null;
        return null;
    }

    private static AutomationElement FindByLabel(
        int pid, string label, bool exact)
    {
        List<AutomationElement> elements = CollectElements(pid);
        if (exact) return FindExactIn(elements, label);
        return FindLooseIn(elements, label);
    }

    private static List<AutomationElement> CollectElements(int pid)
    {
        List<AutomationElement> result = new List<AutomationElement>();
        try
        {
            PropertyCondition condition = new PropertyCondition(
                AutomationElement.ProcessIdProperty, pid);
            AutomationElementCollection windows =
                AutomationElement.RootElement.FindAll(
                    TreeScope.Children, condition);
            for (int index = 0; index < windows.Count; index++)
            {
                AutomationElement window = windows[index];
                result.Add(window);
                AutomationElementCollection descendants =
                    window.FindAll(TreeScope.Descendants, Condition.TrueCondition);
                for (int child = 0; child < descendants.Count; child++)
                {
                    result.Add(descendants[child]);
                }
            }
        }
        catch (ElementNotAvailableException)
        {
            // The process may be between windows; the caller retries.
        }
        return result;
    }

    private static AutomationElement FindExactIn(
        List<AutomationElement> elements, string label)
    {
        foreach (AutomationElement element in elements)
        {
            if (!IsUsable(element)) continue;
            if (Matches(element, label, true)) return element;
        }
        return null;
    }

    private static AutomationElement FindLooseIn(
        List<AutomationElement> elements, string label)
    {
        foreach (AutomationElement element in elements)
        {
            if (!IsUsable(element)) continue;
            if (!IsClickableType(element)) continue;
            if (Matches(element, label, false)) return element;
        }
        return null;
    }

    private static bool IsUsable(AutomationElement element)
    {
        try
        {
            return element.Current.IsEnabled;
        }
        catch (ElementNotAvailableException)
        {
            return false;
        }
    }

    private static bool IsClickableType(AutomationElement element)
    {
        try
        {
            ControlType type = element.Current.ControlType;
            if (type == ControlType.Button ||
                type == ControlType.MenuItem ||
                type == ControlType.Hyperlink ||
                type == ControlType.ListItem ||
                type == ControlType.CheckBox ||
                type == ControlType.RadioButton)
            {
                return true;
            }
            object pattern;
            return element.TryGetCurrentPattern(InvokePattern.Pattern, out pattern);
        }
        catch (ElementNotAvailableException)
        {
            return false;
        }
    }

    private static bool Matches(
        AutomationElement element, string label, bool exact)
    {
        string[] values = ReadStrings(element);
        foreach (string value in values)
        {
            if (string.IsNullOrEmpty(value)) continue;
            string trimmed = value.Trim();
            if (exact)
            {
                if (string.Equals(trimmed, label, StringComparison.Ordinal) ||
                    string.Equals(trimmed, label, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
            else if (trimmed.IndexOf(label, StringComparison.Ordinal) >= 0 ||
                trimmed.IndexOf(label, StringComparison.OrdinalIgnoreCase) >= 0)
            {
                return true;
            }
        }
        return false;
    }

    private static string[] ReadStrings(AutomationElement element)
    {
        string[] values = new string[6];
        try
        {
            AutomationElement.AutomationElementInformation info = element.Current;
            values[0] = info.Name;
            values[1] = info.HelpText;
            values[2] = info.ItemStatus;
            values[3] = info.AutomationId;
            values[4] = info.AcceleratorKey;
            values[5] = info.LocalizedControlType;
        }
        catch (ElementNotAvailableException)
        {
        }
        return values;
    }

    private static void Activate(AutomationElement element)
    {
        try
        {
            object pattern;
            if (element.TryGetCurrentPattern(InvokePattern.Pattern, out pattern))
            {
                ((InvokePattern)pattern).Invoke();
                return;
            }
            if (element.TryGetCurrentPattern(TogglePattern.Pattern, out pattern))
            {
                ((TogglePattern)pattern).Toggle();
                return;
            }
            if (element.TryGetCurrentPattern(
                SelectionItemPattern.Pattern, out pattern))
            {
                ((SelectionItemPattern)pattern).Select();
                return;
            }
        }
        catch (Exception error)
        {
            Log("PATTERN_FALLBACK=" + error.GetType().Name);
        }

        System.Windows.Rect rect = element.Current.BoundingRectangle;
        if (rect.IsEmpty || double.IsInfinity(rect.Left) ||
            double.IsInfinity(rect.Top) || rect.Width <= 0 || rect.Height <= 0)
        {
            throw new Exception(
                "Element has no clickable bounds and no usable pattern: " +
                string.Join("|", ReadStrings(element)));
        }
        int x = (int)Math.Round(rect.Left + rect.Width / 2.0);
        int y = (int)Math.Round(rect.Top + rect.Height / 2.0);
        Log("MOUSE_CLICK=" + x + "," + y);
        SetCursorPos(x, y);
        Thread.Sleep(100);
        mouse_event(MouseLeftDown, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(60);
        mouse_event(MouseLeftUp, 0, 0, 0, UIntPtr.Zero);
    }

    private static string DumpTree(int pid)
    {
        StringBuilder builder = new StringBuilder();
        builder.AppendLine("UI_TREE_BEGIN");
        try
        {
            List<AutomationElement> elements = CollectElements(pid);
            builder.AppendLine("element_count=" + elements.Count);
            int shown = 0;
            foreach (AutomationElement element in elements)
            {
                if (shown >= 400)
                {
                    builder.AppendLine("...truncated...");
                    break;
                }
                try
                {
                    AutomationElement.AutomationElementInformation info =
                        element.Current;
                    System.Windows.Rect rect = info.BoundingRectangle;
                    builder.Append(info.ControlType.ProgrammaticName);
                    builder.Append(" enabled=" + info.IsEnabled);
                    builder.Append(" name=[" + info.Name + "]");
                    builder.Append(" help=[" + info.HelpText + "]");
                    builder.Append(" status=[" + info.ItemStatus + "]");
                    builder.Append(" id=[" + info.AutomationId + "]");
                    builder.Append(" rect=[" + rect.Left + "," + rect.Top + "," +
                        rect.Width + "," + rect.Height + "]");
                    builder.AppendLine();
                    shown++;
                }
                catch (ElementNotAvailableException)
                {
                }
            }
        }
        catch (Exception error)
        {
            builder.AppendLine("dump failed: " + error);
        }
        builder.AppendLine("UI_TREE_END");
        return builder.ToString();
    }
}
