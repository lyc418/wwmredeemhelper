using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace Wwm {
    public sealed class ActiveCodes {
        public const string Url = "https://wwmtools.com/codes/";
        public readonly string[] Codes;
        public readonly string Date;
        static readonly TimeSpan Limit = TimeSpan.FromSeconds(2);

        ActiveCodes(List<string> codes, string date) {
            if (codes.Count == 0) throw new InvalidDataException("Active 清單是空的，未更動佇列。");
            Date = date;
            Codes = codes.ToArray();
        }

        static Regex Pattern(string pattern) {
            return new Regex(pattern, RegexOptions.IgnoreCase | RegexOptions.Singleline | RegexOptions.CultureInvariant, Limit);
        }
        static string ClassOf(string attrs) {
            Match m = Pattern(@"(?:^|\s)class\s*=\s*[""']([^""']*)[""']").Match(attrs);
            return " " + Regex.Replace(m.Groups[1].Value.Trim(),@"\s+"," ") + " ";
        }
        static void Add(List<string> result, HashSet<string> seen, string code) {
            if (!Regex.IsMatch(code, @"\A[A-Za-z0-9]{4,80}\z"))
                throw new InvalidDataException("代碼格式異常，請檢查網站的 Active 清單。");
            if (seen.Add(code)) result.Add(code);
        }
        static InvalidDataException Incomplete() {
            return new InvalidDataException("網站尚未載入完整的 Active 清單。請重試或載入快取。");
        }

        public static ActiveCodes Parse(string html) {
            if (String.IsNullOrWhiteSpace(html) || html.Length > 16000000) throw Incomplete();
            html = Pattern(@"<!--.*?-->|<(script|template|style|noscript)\b[^>]*>.*?</\1\s*>").Replace(html, "");
            if (Pattern(@">\s*Loading(?:…|\.{3})\s*<").IsMatch(html)) throw Incomplete();
            Match stats = Pattern(@"<div\b[^>]*\sclass=""about-stats""[^>]*>\s*<div\b[^>]*>\s*<strong\b[^>]*>\s*([0-9]+)\s*</strong>").Match(html);
            int expected;
            if (!stats.Success || !Int32.TryParse(stats.Groups[1].Value, out expected) || expected > 5000) throw Incomplete();

            // The archive is a separate details element, never a source of codes.
            Match archive = Pattern(@"<details\b[^>]*\sclass=""archive""[^>]*>").Match(html);
            if (archive.Success) html = html.Substring(0,archive.Index);
            Match section = Pattern(@"<h2\b[^>]*\sclass=""group-label""[^>]*>\s*<span\b[^>]*>\s*Active\s+codes\s*</span>\s*</h2>\s*<ol\b([^>]*)>").Match(html);
            if (!section.Success || !ClassOf(section.Groups[1].Value).Contains(" grid ") ||
                ClassOf(section.Groups[1].Value).Contains(" grid-archived ")) throw Incomplete();
            int start = section.Index + section.Length;
            int end = html.IndexOf("</ol>", start, StringComparison.OrdinalIgnoreCase);
            if (end < 0) throw Incomplete();
            string grid = html.Substring(start,end-start);
            MatchCollection rows = Pattern(@"<li\b([^>]*)>(.*?)</li\s*>").Matches(grid);
            if (rows.Count != expected || Pattern(@"<li\b").Matches(grid).Count != expected) throw Incomplete();
            List<string> codes = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);
            Regex field = Pattern(@"<span\b[^>]*\sclass=""code-field""[^>]*>\s*([^<]*?)\s*</span>");
            foreach (Match row in rows) {
                string cls = ClassOf(row.Groups[1].Value);
                if (!cls.Contains(" code-card ") || cls.Contains(" is-expired ") || cls.Contains(" is-archived ") ||
                    row.Groups[2].Value.Contains("tag-expired")) throw Incomplete();
                MatchCollection values = field.Matches(row.Groups[2].Value);
                if (values.Count != 1) throw Incomplete();
                Add(codes,seen,WebUtility.HtmlDecode(values[0].Groups[1].Value).Trim());
            }
            return new ActiveCodes(codes,DateTime.Now.ToString("yyyy-MM-dd HH:mm",CultureInfo.InvariantCulture));
        }

        public static ActiveCodes Load(string path) {
            string[] lines = File.ReadAllLines(path,Encoding.UTF8);
            if (lines.Length < 2 || lines.Length > 5001) throw Incomplete();
            Match head = Pattern(@"^# wwmtools\.com/codes/ (\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2})?) (\d{1,4})$").Match(lines[0]);
            if (!head.Success || Int32.Parse(head.Groups[2].Value) != lines.Length-1) throw Incomplete();
            List<string> codes = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);
            for (int i=1; i<lines.Length; i++) Add(codes,seen,lines[i]);
            if (codes.Count != lines.Length-1) throw Incomplete();
            return new ActiveCodes(codes,head.Groups[1].Value);
        }

        public void Save(string path) {
            string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                string header = "# wwmtools.com/codes/ " + Date + " " + Codes.Length;
                File.WriteAllText(temp,header + "\r\n" + String.Join("\r\n",Codes) + "\r\n",Encoding.UTF8);
                if (File.Exists(path)) File.Replace(temp,path,null);
                else File.Move(temp,path);
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }

    // A separate, disposable browser profile lets the public page finish rendering its live list.
    public sealed class ActiveFetch {
        public readonly Task<ActiveCodes> Work;
        volatile bool cancelled;
        public void Cancel() { cancelled = true; }

        public ActiveFetch() {
            Work = Task.Factory.StartNew<ActiveCodes>(Run,CancellationToken.None,TaskCreationOptions.LongRunning,TaskScheduler.Default);
        }

        public static string FindBrowser() {
            foreach (string app in new string[]{@"Microsoft\Edge\Application\msedge.exe",@"Google\Chrome\Application\chrome.exe"}) {
                foreach (Environment.SpecialFolder root in new Environment.SpecialFolder[] {
                    Environment.SpecialFolder.ProgramFilesX86,Environment.SpecialFolder.ProgramFiles,Environment.SpecialFolder.LocalApplicationData
                }) {
                    string folder = Environment.GetFolderPath(root);
                    if (!String.IsNullOrEmpty(folder)) {
                        string path = Path.Combine(folder,app);
                        if (File.Exists(path)) return path;
                    }
                }
            }
            throw new FileNotFoundException("找不到 Microsoft Edge 或 Chrome。可先載入快取。");
        }

        ActiveCodes Run() {
            string browser = FindBrowser();
            string root = Path.GetFullPath(Path.GetTempPath());
            string name = "wwm-active-" + Guid.NewGuid().ToString("N");
            string profile = Path.Combine(root,name);
            if (Directory.Exists(profile)) throw new IOException("無法建立獨立暫存資料夾。");
            Directory.CreateDirectory(profile);
            try {
                using (Process p = new Process()) {
                    p.StartInfo = new ProcessStartInfo {
                        FileName = browser,
                        Arguments = "--headless=new --no-first-run --no-default-browser-check --disable-extensions " +
                                    "--disable-background-networking --lang=en-US --user-data-dir=\"" + profile +
                                    "\" --virtual-time-budget=15000 --timeout=25000 --dump-dom " + ActiveCodes.Url,
                        UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden,
                        RedirectStandardOutput = true, RedirectStandardError = true,
                        StandardOutputEncoding = Encoding.UTF8
                    };
                    if (cancelled) throw new OperationCanceledException();
                    p.Start();
                    try {
                        p.BeginErrorReadLine();
                        Task<string> output = p.StandardOutput.ReadToEndAsync();
                        Stopwatch clock = Stopwatch.StartNew();
                        while (!p.WaitForExit(150)) {
                            if (cancelled) throw new OperationCanceledException();
                            if (clock.ElapsedMilliseconds > 35000) throw new TimeoutException("連線逾時，請重試或載入快取。");
                        }
                        if (cancelled) throw new OperationCanceledException();
                        if (p.ExitCode != 0 || !output.Wait(3500)) throw new IOException("無法取得網站內容，請重試或載入快取。");
                        return ActiveCodes.Parse(output.Result);
                    } finally {
                        if (!p.HasExited) {
                            try { p.Kill(); p.WaitForExit(1200); } catch (InvalidOperationException) {}
                        }
                    }
                }
            } finally {
                for (int retry=0; retry<4; retry++) {
                    try {
                        DirectoryInfo dir = new DirectoryInfo(profile);
                        if (!dir.Exists || dir.Name != name || (dir.Attributes & FileAttributes.ReparsePoint) != 0 ||
                            !String.Equals(dir.Parent.FullName.TrimEnd('\\'),root.TrimEnd('\\'),StringComparison.OrdinalIgnoreCase)) break;
                        dir.Delete(true);
                        break;
                    } catch (IOException) { Thread.Sleep(150); }
                      catch (UnauthorizedAccessException) { break; }
                }
            }
        }
    }
}
