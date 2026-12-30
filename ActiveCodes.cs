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
        static InvalidDataException Incomplete(string reason = "清單格式不完整") {
            return new InvalidDataException(reason + "。");
        }
        static string WithClass(string element, string name) {
            return @"<" + element + @"\b[^>]*\sclass\s*=\s*[""'](?:[^""']*\s)?" +
                   Regex.Escape(name) + @"(?:\s[^""']*)?[""'][^>]*>";
        }

        public static ActiveCodes Parse(string html) {
            if (String.IsNullOrWhiteSpace(html)) throw Incomplete("瀏覽器未傳回網頁");
            if (html.Length > 16000000) throw Incomplete("網頁內容超出預期大小");
            html = Pattern(@"<!--.*?-->|<(script|template|style|noscript)\b[^>]*>.*?</\1\s*>").Replace(html, "");
            Match network = Pattern(@"\b(ERR_[A-Z0-9_]{3,64}|DNS_PROBE_[A-Z0-9_]{3,64})\b").Match(html);
            if (network.Success) throw Incomplete("網頁連線錯誤 " + network.Value);
            if (Pattern(@">\s*(?:Loading|載入中|加载中)(?:…|\.{3})\s*<").IsMatch(html))
                throw Incomplete("網站仍在載入 Active 清單");
            Match stats = Pattern(WithClass("div","about-stats") + @"\s*<div\b[^>]*>\s*<strong\b[^>]*>\s*([0-9]+)\s*</strong>").Match(html);
            Match ledger = Pattern(WithClass("span","ledger-count") + @"\s*([0-9]+)\s*</span>").Match(html);
            if (!stats.Success) stats = ledger;
            int expected;
            if (!stats.Success || !Int32.TryParse(stats.Groups[1].Value, out expected) || expected > 5000)
                throw Incomplete("無法讀取網站的 Active 總數");
            if (ledger.Success && ledger.Groups[1].Value != stats.Groups[1].Value)
                throw Incomplete("兩處 Active 數量尚未同步");

            // The archive is a separate details element, never a source of codes.
            Match archive = Pattern(WithClass("details","archive")).Match(html);
            if (archive.Success) html = html.Substring(0,archive.Index);
            Match section = Pattern(WithClass("h2","group-label") +
                @"\s*(?:<span\b[^>]*>)?\s*(?:Active(?:\s+codes)?|(?:可用|有效)(?:的)?(?:兌換碼|兑换码))\s*(?:</span>)?\s*</h2>\s*<ol\b([^>]*)>").Match(html);
            if (!section.Success || !ClassOf(section.Groups[1].Value).Contains(" grid ") ||
                ClassOf(section.Groups[1].Value).Contains(" grid-archived ")) throw Incomplete("找不到獨立的 Active 分區");
            int start = section.Index + section.Length;
            int end = html.IndexOf("</ol>", start, StringComparison.OrdinalIgnoreCase);
            if (end < 0) throw Incomplete();
            string grid = html.Substring(start,end-start);
            MatchCollection rows = Pattern(@"<li\b([^>]*)>(.*?)</li\s*>").Matches(grid);
            if (rows.Count != expected || Pattern(@"<li\b").Matches(grid).Count != expected)
                throw Incomplete("網站列出 " + expected + " 組，只讀到 " + rows.Count + " 組");
            List<string> codes = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);
            Regex field = Pattern(WithClass("span","code-field") + @"\s*([^<]*?)\s*</span>");
            foreach (Match row in rows) {
                string cls = ClassOf(row.Groups[1].Value);
                if (!cls.Contains(" code-card ") || cls.Contains(" is-expired ") || cls.Contains(" is-archived ") ||
                    row.Groups[2].Value.Contains("tag-expired")) throw Incomplete("Active 分區出現非有效項目");
                MatchCollection values = field.Matches(row.Groups[2].Value);
                if (values.Count != 1) throw Incomplete("無法確認每列的兌換碼");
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
        public volatile string Progress;
        public volatile string Details;
        volatile bool cancelled;
        public void Cancel() { cancelled = true; }

        public ActiveFetch() {
            Work = Task.Factory.StartNew<ActiveCodes>(Run,CancellationToken.None,TaskCreationOptions.LongRunning,TaskScheduler.Default);
        }

        static string[] Browsers() {
            List<string> found = new List<string>();
            foreach (string app in new string[]{@"Microsoft\Edge\Application\msedge.exe",@"Google\Chrome\Application\chrome.exe"}) {
                foreach (Environment.SpecialFolder root in new Environment.SpecialFolder[] {
                    Environment.SpecialFolder.ProgramFilesX86,Environment.SpecialFolder.ProgramFiles,Environment.SpecialFolder.LocalApplicationData
                }) {
                    string folder = Environment.GetFolderPath(root);
                    if (!String.IsNullOrEmpty(folder)) {
                        string path = Path.Combine(folder,app);
                        if (File.Exists(path)) {
                            found.Add(path);
                            break;
                        }
                    }
                }
            }
            return found.ToArray();
        }

        ActiveCodes Run() {
            return RunAttempts(Browsers(), Capture, () => cancelled,
                message => Progress = message, result => Details = result);
        }

        internal static ActiveCodes RunAttempts(string[] browsers, Func<string,int,string> capture,
                Func<bool> stopped, Action<string> progress, Action<string> report) {
            if (browsers.Length == 0) throw new FileNotFoundException("找不到 Microsoft Edge 或 Chrome。");
            List<string> errors = new List<string>();
            for (int attempt=1; attempt<=2; attempt++) {
                if (stopped()) throw new OperationCanceledException();
                string browser = browsers[(attempt-1) % browsers.Length];
                string label = Path.GetFileName(browser).Equals("msedge.exe",StringComparison.OrdinalIgnoreCase) ? "Edge" : "Chrome";
                progress(attempt == 1 ? "正在用 " + label + " 載入 Active 清單（1/2）…" :
                    "第一次抓取未完成，正在用 " + label + " 重試（2/2）…");
                try {
                    string html = capture(browser,attempt);
                    if (stopped()) throw new OperationCanceledException();
                    ActiveCodes data = ActiveCodes.Parse(html);
                    report((String.Join(" ",errors.ToArray()) + " " + label + " OK").Trim());
                    return data;
                } catch (OperationCanceledException) { throw; }
                  catch (Exception e) {
                    if (stopped()) throw new OperationCanceledException();
                    string why;
                    if (e is InvalidDataException) why = e.Message;
                    else if (e is TimeoutException) why = "載入逾時。";
                    else if (e is RegexMatchTimeoutException) why = "解析逾時。";
                    else if (e is System.ComponentModel.Win32Exception)
                        why = "瀏覽器啟動錯誤 " + ((System.ComponentModel.Win32Exception)e).NativeErrorCode + "。";
                    else why = "無法讀取頁面（" + e.GetType().Name + "）。";
                    errors.Add(label + " " + why);
                    report(String.Join(" ",errors.ToArray()));
                }
            }
            throw new InvalidDataException(String.Join(" ",errors.ToArray()));
        }

        // Keep diagnostic text local and bounded. Do not expose stderr, paths or page contents.
        static string BrowserFailure(int exitCode, Task<string> error) {
            string details = error.Status == TaskStatus.RanToCompletion ? error.Result : "";
            if (Regex.IsMatch(details, @"access (?:is )?denied|拒絕存取|拒绝访问|0x5\b|0x80070005", RegexOptions.IgnoreCase))
                return "瀏覽器回報存取遭拒。";
            if (Regex.IsMatch(details, @"user data directory is already in use|profile in use", RegexOptions.IgnoreCase))
                return "暫存設定檔遭占用。";
            if (exitCode != 0) return "瀏覽器異常結束（0x" + exitCode.ToString("X8") + "）。";
            return "瀏覽器未傳回網頁。";
        }

        string Capture(string browser, int attempt) {
            int budget = attempt == 1 ? 15000 : 30000;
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
                                    (attempt == 2 ? "--disable-gpu " : "") +
                                    "--disable-background-networking --lang=en-US --user-data-dir=\"" + profile +
                                    "\" --virtual-time-budget=" + budget + " --timeout=" + (budget + 5000) +
                                    " --dump-dom " + ActiveCodes.Url,
                        UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden,
                        RedirectStandardOutput = true, RedirectStandardError = true,
                        StandardOutputEncoding = Encoding.UTF8
                    };
                    if (cancelled) throw new OperationCanceledException();
                    p.Start();
                    try {
                        Task<string> error = p.StandardError.ReadToEndAsync();
                        Task<string> output = p.StandardOutput.ReadToEndAsync();
                        Stopwatch clock = Stopwatch.StartNew();
                        while (!p.WaitForExit(150)) {
                            if (cancelled) throw new OperationCanceledException();
                            if (clock.ElapsedMilliseconds > budget + 10000) throw new TimeoutException();
                        }
                        if (cancelled) throw new OperationCanceledException();
                        if (!output.Wait(3500)) throw new TimeoutException();
                        if (p.ExitCode != 0 || String.IsNullOrWhiteSpace(output.Result))
                            throw new InvalidDataException(BrowserFailure(p.ExitCode,error));
                        return output.Result;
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
