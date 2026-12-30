using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace Wwm {
    public sealed class ActiveCodes {
        public const string Url = "https://wwmtools.com/api/codes";
        public const int MaxLength = 5000000;
        public readonly string[] Codes;
        public readonly string Date;

        ActiveCodes(List<string> codes, string date) {
            if (codes.Count == 0) throw new InvalidDataException("Active 清單是空的，未更動佇列。");
            Date = date;
            Codes = codes.ToArray();
        }

        static void Add(List<string> result, HashSet<string> seen, string code) {
            if (!Regex.IsMatch(code, @"\A[A-Za-z0-9]{4,80}\z"))
                throw new InvalidDataException("代碼格式異常，請檢查網站的 Active 清單。");
            if (seen.Add(code)) result.Add(code);
        }
        static InvalidDataException Incomplete(string reason = "清單格式不完整") {
            return new InvalidDataException(reason + "。");
        }

        // {"active":[{"code":"..."}],"expired":[...]}
        public static ActiveCodes Parse(string json) {
            if (String.IsNullOrWhiteSpace(json)) throw Incomplete("網站沒有回傳內容");
            Dictionary<string,object> data;
            try {
                data = new JavaScriptSerializer { MaxJsonLength = MaxLength }.DeserializeObject(json) as Dictionary<string,object>;
            } catch (ArgumentException) { data = null; }
              catch (InvalidOperationException) { data = null; }
            if (data == null) throw Incomplete("網站回傳的不是清單資料");
            object value;
            IList rows = data.TryGetValue("active",out value) ? value as IList : null;
            if (rows == null) throw Incomplete("網站資料中找不到 Active 清單，格式可能已變更");
            if (rows.Count > 5000) throw Incomplete("Active 清單超出預期大小");
            List<string> codes = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);
            foreach (object item in rows) {
                Dictionary<string,object> row = item as Dictionary<string,object>;
                string code = row != null && row.TryGetValue("code",out value) ? value as string : null;
                if (code == null) throw Incomplete("無法確認每列的兌換碼");
                Add(codes,seen,code.Trim());
            }
            return new ActiveCodes(codes,DateTime.Now.ToString("yyyy-MM-dd HH:mm",CultureInfo.InvariantCulture));
        }

        public static ActiveCodes Load(string path) {
            string[] lines = File.ReadAllLines(path,Encoding.UTF8);
            if (lines.Length < 2 || lines.Length > 5001) throw Incomplete();
            Match head = Regex.Match(lines[0], @"^# wwmtools\.com/codes/ (\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2})?) (\d{1,4})$");
            if (!head.Success || Int32.Parse(head.Groups[2].Value) != lines.Length-1) throw Incomplete();
            List<string> codes = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);
            for (int i=1; i<lines.Length; i++) Add(codes,seen,lines[i]);
            if (codes.Count != lines.Length-1) throw Incomplete();
            return new ActiveCodes(codes,head.Groups[1].Value);
        }

        public static ActiveCodes Restore(string date, string[] saved) {
            if (saved == null || saved.Length > 5000 || !Regex.IsMatch(date ?? "", @"\A\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2})?\z")) throw Incomplete();
            List<string> codes = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);
            foreach (string code in saved) Add(codes,seen,code ?? "");
            return new ActiveCodes(codes,date);
        }
    }

    public sealed class ActiveFetch {
        const int TimeoutMs = 15000, RetryDelayMs = 1500;
        public readonly Task<ActiveCodes> Work;
        public volatile string Progress;
        public volatile string Details;
        readonly string url;
        volatile bool cancelled;
        volatile HttpWebRequest current;

        public void Cancel() {
            cancelled = true;
            HttpWebRequest request = current;
            if (request != null) request.Abort();
        }

        public ActiveFetch() : this(ActiveCodes.Url) {}
        internal ActiveFetch(string url) {
            this.url = url;
            Work = Task.Factory.StartNew<ActiveCodes>(
                () => RunAttempts(Download, () => cancelled, message => Progress = message, result => Details = result),
                CancellationToken.None,TaskCreationOptions.LongRunning,TaskScheduler.Default);
        }

        internal static ActiveCodes RunAttempts(Func<int,string> download, Func<bool> stopped,
                Action<string> progress, Action<string> report) {
            List<string> errors = new List<string>();
            for (int attempt=1; attempt<=2; attempt++) {
                if (stopped()) throw new OperationCanceledException();
                progress(attempt == 1 ? "正在下載 Active 清單…" : "第一次下載未完成，正在重試（2/2）…");
                try {
                    string json = download(attempt);
                    if (stopped()) throw new OperationCanceledException();
                    ActiveCodes data = ActiveCodes.Parse(json);
                    report((String.Join(" ",errors.ToArray()) + " OK").Trim());
                    return data;
                } catch (OperationCanceledException) { throw; }
                  catch (Exception e) {
                    if (stopped()) throw new OperationCanceledException();
                    string why = Explain(e);
                    if (!errors.Contains(why)) errors.Add(why);
                    report(String.Join(" ",errors.ToArray()));
                }
            }
            throw new InvalidDataException(String.Join(" ",errors.ToArray()));
        }

        static string Explain(Exception e) {
            if (e is InvalidDataException) return e.Message;
            if (e is TimeoutException) return "連線逾時。";
            WebException web = e as WebException;
            if (web == null) return "無法讀取清單（" + e.GetType().Name + "）。";
            HttpWebResponse response = web.Response as HttpWebResponse;
            if (response != null) return "網站回應 HTTP " + (int)response.StatusCode + "。";
            switch (web.Status) {
                case WebExceptionStatus.Timeout: return "連線逾時。";
                case WebExceptionStatus.NameResolutionFailure: return "找不到網站，請檢查網路連線。";
                case WebExceptionStatus.TrustFailure:
                case WebExceptionStatus.SecureChannelFailure: return "無法建立安全連線，請檢查系統時間與網路。";
                default: return "網路連線失敗（" + web.Status + "）。";
            }
        }

        string Download(int attempt) {
            for (int waited=0; attempt > 1 && waited < RetryDelayMs && !cancelled; waited+=100) Thread.Sleep(100);
            // Older .NET defaults do not offer TLS 1.2.
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            HttpWebRequest request = (HttpWebRequest)WebRequest.Create(url);
            request.UserAgent = "CodeListReader/1.0";
            request.Accept = "application/json";
            request.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
            request.Timeout = request.ReadWriteTimeout = TimeoutMs;
            current = request;
            try {
                if (cancelled) throw new OperationCanceledException();
                Stopwatch clock = Stopwatch.StartNew();
                using (WebResponse response = request.GetResponse())
                using (StreamReader reader = new StreamReader(response.GetResponseStream(),Encoding.UTF8)) {
                    StringBuilder text = new StringBuilder();
                    char[] buffer = new char[16384];
                    int count;
                    while ((count = reader.Read(buffer,0,buffer.Length)) > 0) {
                        if (cancelled) throw new OperationCanceledException();
                        if (clock.ElapsedMilliseconds > 2*TimeoutMs) throw new TimeoutException();
                        text.Append(buffer,0,count);
                        if (text.Length > ActiveCodes.MaxLength) throw new InvalidDataException("網站回傳的內容超出預期大小。");
                    }
                    return text.ToString();
                }
            } finally { current = null; }
        }
    }
}
