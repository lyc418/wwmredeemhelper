using System;
using System.Drawing;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Collections.Generic;
using Wwm;

public sealed class FakeFetch {
    public int Attempts;
    public string Progress, Details;
    public bool CancelAfterFirst;

    public ActiveCodes Run(string first, string second) {
        return ActiveFetch.RunAttempts(
            attempt => {
                Attempts++;
                string json = attempt == 1 ? first : second;
                if (json == "timeout") throw new TimeoutException();
                return json;
            },
            () => CancelAfterFirst && Attempts > 0,
            message => Progress = message, details => Details = details);
    }
}

public sealed class FakeSite : IDisposable {
    readonly TcpListener listener = new TcpListener(IPAddress.Loopback,0);
    readonly List<TcpClient> silent = new List<TcpClient>();
    readonly string[] replies;
    public readonly string Url;
    public volatile int Requests;

    // Each reply is "status|body". Status 0 never answers.
    public FakeSite(params string[] replies) {
        this.replies = replies;
        listener.Start();
        Url = "http://127.0.0.1:" + ((IPEndPoint)listener.LocalEndpoint).Port + "/";
        new Thread(Serve) { IsBackground = true }.Start();
    }
    void Serve() {
        try {
            while (true) {
                TcpClient client = listener.AcceptTcpClient();
                NetworkStream stream = client.GetStream();
                string head = "";
                int next;
                while (!head.EndsWith("\r\n\r\n") && (next = stream.ReadByte()) >= 0) head += (char)next;
                string[] reply = replies[Math.Min(Requests,replies.Length-1)].Split(new char[]{'|'},2);
                Requests = Requests + 1;
                if (reply[0] == "0") { silent.Add(client); continue; }
                byte[] body = Encoding.UTF8.GetBytes(reply[1]);
                byte[] start = Encoding.ASCII.GetBytes("HTTP/1.1 " + reply[0] + " Test\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n");
                stream.Write(start,0,start.Length);
                stream.Write(body,0,body.Length);
                client.Close();
            }
        } catch (SocketException) {} catch (System.IO.IOException) {} catch (ObjectDisposedException) {}
    }
    public ActiveFetch Fetch() { return new ActiveFetch(Url); }
    public void Dispose() {
        listener.Stop();
        foreach (TcpClient client in silent) client.Close();
    }
}

public sealed class FakeGame : IGame {
    public string Resolution { get { return "1920 × 1080"; } }
    public bool Active = true, AcceptPaste = true, ReturnToMenu = true, AcceptClick = true;
    public bool Focus, FailSubmit;
    public bool AcceptCancel = true, ChangeBeforeCancel;
    public Page Current;
    public List<string> Actions = new List<string>();
    public string Text = "";

    public void Guard() {
        if (!Active) throw new InvalidOperationException("lost focus");
    }
    public View Observe() {
        ushort[] data = new ushort[326];
        for (int i = 0; i < Text.Length && i < 64; i++) {
            for (int x = 0; x < 5; x++) data[i * 5 + x] = Text[i];
        }
        return new View { Page = Current, Target = Current == Page.Settings ? new Point(1105,348) : new Point(1034,585),
                          Confirm = new Point(1136,755), Ink = Text.Length * 10, Strokes = data };
    }
    public void Click(Point p) {
        Guard();
        if (p == new Point(1105,348) && Current == Page.Settings) {
            Actions.Add("open");
            if (AcceptClick) Current = Page.Dialog;
        } else if (p == new Point(1034,585) && Current == Page.Dialog) {
            Actions.Add("focus");
            Focus = true;
        } else if (p == new Point(1136,755) && Current == Page.Dialog) {
            Submit("click");
        } else throw new InvalidOperationException("unexpected click");
    }
    public void EnterCode(string code) {
        Guard();
        if (Current != Page.Dialog || !Focus) throw new InvalidOperationException("no field");
        Actions.Add("paste-" + code);
        if (AcceptPaste) Text = code;
    }
    public void Space() { Submit("space"); }
    public bool CancelUnchangedDialog(View submitted) {
        Guard();
        if (ChangeBeforeCancel) { Current = Page.Settings; Text = ""; Focus = false; }
        if (!Observe().SameEntry(submitted)) return false;
        Actions.Add("esc");
        if (AcceptCancel) { Text = ""; Current = Page.Settings; Focus = false; }
        return true;
    }
    void Submit(string method) {
        Guard();
        if (FailSubmit) throw new InvalidOperationException("blocked");
        if (Current != Page.Dialog || Text == "") throw new InvalidOperationException("unexpected submit");
        Actions.Add(method);
        if (ReturnToMenu) { Current = Page.Settings; Focus = false; Text = ""; }
    }

    public static View Frame(int w, int h, string scene, bool centered, float factor) {
        using (Bitmap image = new Bitmap(w,h))
        using (Graphics g = Graphics.FromImage(image)) {
            float s = Math.Min(w/2048f,h/1152f) * factor;
            if (centered) g.TranslateTransform(w/2f - 1024*s, h/2f - 576*s);
            g.ScaleTransform(s,s);
            if (scene == "menu" || scene == "incomplete" || scene == "moved") {
                if (scene == "moved") g.TranslateTransform(-5,3);
                g.Clear(Color.FromArgb(213,213,224));
                using (Pen outline = new Pen(Color.Gray,3))
                using (Pen arrow = new Pen(Color.DimGray,3)) {
                    foreach (int y in new int[]{276,348,419}) {
                        if (scene == "incomplete" && y == 348) continue;
                        g.FillRectangle(Brushes.Silver,134,y-27,1004,54);
                        g.FillRectangle(Brushes.WhiteSmoke,1083,y-22,44,44);
                        g.DrawRectangle(outline,1082,y-23,46,46);
                        foreach(int x in new int[]{1097,1104}) {
                            g.DrawLines(arrow,new Point[]{new Point(x,y-7),new Point(x+8,y),new Point(x,y+7)});
                        }
                    }
                }
            } else if (scene != "black") {
                g.Clear(Color.FromArgb(53,53,53));
                using (SolidBrush dark = new SolidBrush(Color.FromArgb(34,34,34)))
                using (SolidBrush bar = new SolidBrush(Color.FromArgb(73,73,73)))
                using (SolidBrush label = new SolidBrush(Color.FromArgb(102,102,102)))
                using (Font font = new Font("Arial",26,GraphicsUnit.Pixel)) {
                    g.FillRectangle(dark,0,373,2048,406);
                    g.FillRectangle(bar,694,560,680,51);
                    g.FillEllipse(Brushes.DarkGray,629,562,46,46);
                    g.FillRectangle(dark,649,573,4,24);
                    if (scene != "noKeys") {
                        g.FillRectangle(Brushes.Silver,888,740,50,30);
                        g.FillRectangle(Brushes.Silver,1026,740,77,30);
                    }
                    if (scene == "text") g.DrawString("TEST1234",font,Brushes.White,705,568);
                    else if (scene == "short") g.DrawString("IIII",font,Brushes.White,705,568);
                    else {
                        g.DrawString("Enter your code here",font,label,705,568);
                        g.FillRectangle(Brushes.White,705,572,2,26);
                    }
                }
            } else g.Clear(Color.Black);
            return Recognition.Inspect(image);
        }
    }
}
