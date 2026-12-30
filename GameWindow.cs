using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;

namespace Wwm {
    public class HotkeyForm : Form {
        [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hwnd, int id, uint mods, uint vk);
        [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hwnd, int id);
        [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr mode);

        public static void UseDevicePixels() {
            try { SetThreadDpiAwarenessContext(new IntPtr(-4)); }
            catch (EntryPointNotFoundException) {}
        }

        public event Action<int> HotkeyPressed;
        public bool Register(int id, Keys key) { return RegisterHotKey(Handle, id, 0x4000, (uint)key); }
        public void Unregister(int id) { UnregisterHotKey(Handle, id); }
        protected override void WndProc(ref Message m) {
            if (m.Msg == 0x0312 && HotkeyPressed != null) HotkeyPressed(m.WParam.ToInt32());
            base.WndProc(ref m);
        }
    }

    public sealed class TargetWindow {
        public readonly IntPtr Handle;
        public readonly uint Pid;
        public readonly string Title;
        public TargetWindow(IntPtr handle, uint pid, string title) {
            Handle = handle; Pid = pid; Title = title;
        }
        public override string ToString() { return Title + "  [" + Pid + "]"; }
    }

    public sealed class GameWindow : IGame {
        [StructLayout(LayoutKind.Sequential)] struct Rect { public int Left,Top,Right,Bottom; }
        [StructLayout(LayoutKind.Sequential)] struct Mouse {
            public int x, y;
            public uint data, flags, time;
            public UIntPtr extra;
        }
        [StructLayout(LayoutKind.Sequential)] struct Key {
            public ushort vk, scan;
            public uint flags, time;
            public UIntPtr extra;
        }
        [StructLayout(LayoutKind.Explicit)] struct EventData {
            [FieldOffset(0)] public Mouse mouse;
            [FieldOffset(0)] public Key key;
        }
        [StructLayout(LayoutKind.Sequential)] struct Input { public uint type; public EventData data; }
        delegate bool EnumWindowCallback(IntPtr h, IntPtr param);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowCallback callback, IntPtr param);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder text, int size);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h, out Rect r);
        [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h, ref Point p);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
        [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
        [DllImport("user32.dll")] static extern bool GetCursorPos(out Point p);
        [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
        [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
        [DllImport("user32.dll")] static extern short GetAsyncKeyState(int code);
        [DllImport("user32.dll")] static extern uint MapVirtualKey(uint key, uint map);
        [DllImport("user32.dll",SetLastError=true)] static extern uint SendInput(uint count, Input[] inputs, int size);
        [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
        [DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
        [DllImport("advapi32.dll")] static extern bool GetTokenInformation(IntPtr token, int kind, out int value, int length, out int size);

        readonly TargetWindow target;
        readonly Rectangle area;
        public bool DirectInput { get; set; }
        public string Resolution { get { return area.Width + " × " + area.Height; } }

        static TargetWindow Describe(IntPtr h) {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            StringBuilder s = new StringBuilder(512);
            GetWindowText(h, s, s.Capacity);
            return new TargetWindow(h,pid,s.ToString().Trim());
        }

        public static TargetWindow[] Choices() {
            uint own = (uint)Process.GetCurrentProcess().Id;
            List<TargetWindow> windows = new List<TargetWindow>();
            EnumWindows(delegate(IntPtr h, IntPtr unused) {
                if (IsWindowVisible(h)) {
                    TargetWindow w = Describe(h);
                    if (w.Pid != own && w.Title != "") windows.Add(w);
                }
                return true;
            }, IntPtr.Zero);
            return windows.ToArray();
        }

        public static bool LooksLikeGame(string title) {
            return Regex.IsMatch(title.Trim(), @"^(?:燕[雲云]十六[聲声]|Where\s*Winds\s*Meet)(?:$|[\s\(\[（\-–—:：])", RegexOptions.IgnoreCase);
        }

        public static TargetWindow PickGame(TargetWindow[] choices) {
            TargetWindow match = null;
            foreach (TargetWindow window in choices) {
                // Only switch automatically on an exact title. A browser may show a similar name.
                if (!Regex.IsMatch(window.Title.Trim(), @"^(?:燕[雲云]十六[聲声]|Where\s*Winds\s*Meet)$", RegexOptions.IgnoreCase)) continue;
                if (match != null) throw new InvalidOperationException("找到多個遊戲視窗，請從「遊戲視窗」指定一個。");
                match = window;
            }
            if (match == null) throw new InvalidOperationException("未找到符合標題的遊戲，請先開啟遊戲或從「遊戲視窗」手動指定。");
            return match;
        }

        // Null when Windows denies access, for example because of anti-cheat protection.
        internal static bool? IsElevated(uint pid) {
            IntPtr process = OpenProcess(0x1000,false,pid), token = IntPtr.Zero;
            if (process == IntPtr.Zero) return null;
            try {
                int elevated, size;
                if (!OpenProcessToken(process,8,out token) || !GetTokenInformation(token,20,out elevated,4,out size)) return null;
                return elevated != 0;
            } finally {
                if (token != IntPtr.Zero) CloseHandle(token);
                CloseHandle(process);
            }
        }

        internal static void CheckRights(uint pid) {
            if (IsElevated(pid) == true && IsElevated((uint)Process.GetCurrentProcess().Id) == false)
                throw new InvalidOperationException("遊戲以系統管理員身分執行。請關閉本工具，按右鍵選「以系統管理員身分執行」重新開啟。");
        }

        public static bool TryFocus(TargetWindow selected) {
            TargetWindow live = Describe(selected.Handle);
            if (live.Pid == 0 || live.Pid != selected.Pid || !IsWindowVisible(live.Handle) ||
                live.Pid == (uint)Process.GetCurrentProcess().Id)
                throw new InvalidOperationException("所選視窗已關閉或重開，請重新選取遊戲視窗。");
            CheckRights(live.Pid);
            return !IsIconic(live.Handle) && SetForegroundWindow(live.Handle);
        }

        public GameWindow(TargetWindow selected) {
            target = Describe(GetForegroundWindow());
            if (target.Pid == 0 || target.Pid == (uint)Process.GetCurrentProcess().Id ||
                (selected == null ? !LooksLikeGame(target.Title) :
                (selected.Handle != target.Handle || selected.Pid != target.Pid)))
                throw new InvalidOperationException("遊戲不在前景，未執行。請確認選對遊戲視窗，倒數結束前切回遊戲。");
            CheckRights(target.Pid);
            area = Client();
            if (area.Width < 800 || area.Height < 450)
                throw new InvalidOperationException("遊戲視窗太小，請放大後重試。");
            Guard();
        }

        Rectangle Client() {
            Point origin = Point.Empty;
            Rect rc;
            if (!GetClientRect(target.Handle,out rc) || !ClientToScreen(target.Handle,ref origin))
                throw new InvalidOperationException("無法讀取遊戲視窗位置。");
            return new Rectangle(origin.X,origin.Y,rc.Right-rc.Left,rc.Bottom-rc.Top);
        }

        void Uncovered(Point p) {
            if (GetAncestor(WindowFromPoint(p),2) != target.Handle)
                throw new InvalidOperationException("遊戲畫面被其他視窗遮住，已停止。");
        }

        public void Guard() {
            uint pid;
            GetWindowThreadProcessId(target.Handle, out pid);
            if (GetForegroundWindow() != target.Handle || pid != target.Pid || IsIconic(target.Handle) ||
                Client() != area)
                throw new InvalidOperationException("遊戲已失去焦點、移動或縮放，已停止。");
            foreach (int vk in new int[] { 0x79, 0x1B, 0x10, 0x11, 0x12, 0x5B, 0x5C, 1, 2 })
                if (GetAsyncKeyState(vk) < 0)
                    throw new InvalidOperationException("偵測到停止鍵、修飾鍵或滑鼠按鍵，已停止。");
            Uncovered(new Point(area.Left + area.Width/2, area.Top + area.Height/2));
        }

        public View Observe() {
            Guard();
            using (Bitmap image = new Bitmap(area.Width,area.Height,PixelFormat.Format32bppRgb)) {
                using (Graphics g = Graphics.FromImage(image))
                    g.CopyFromScreen(area.Location,Point.Empty,area.Size,CopyPixelOperation.SourceCopy);
                Guard();
                return Recognition.Inspect(image);
            }
        }

        void Send(params Input[] events) {
            Guard();
            if (SendInput((uint)events.Length,events,Marshal.SizeOf(typeof(Input))) != events.Length)
                throw new InvalidOperationException("Windows 未完整送出輸入，請手動核對並確認遊戲與工具權限相同。");
        }

        public void Click(Point point) {
            Guard();
            point.Offset(area.Location);
            if (!area.Contains(point)) throw new InvalidOperationException("點擊位置超出遊戲範圍。");
            Uncovered(point);
            Point actual;
            if (!SetCursorPos(point.X,point.Y))
                throw new InvalidOperationException("Windows 不允許移動游標。請以系統管理員身分執行本工具。");
            if (!GetCursorPos(out actual) ||
                Math.Abs(actual.X-point.X)>2 || Math.Abs(actual.Y-point.Y)>2)
                throw new InvalidOperationException("游標沒有停在目標上。執行時請勿移動滑鼠，並使用無邊框或視窗模式。");
            Uncovered(actual);
            Input down = new Input(), up = new Input();
            down.data.mouse.flags = 2;
            up.data.mouse.flags = 4;
            Send(down,up);
        }

        static Input Stroke(Keys vk, bool up) {
            Input input = new Input();
            input.type = 1;
            input.data.key.scan = (ushort)MapVirtualKey((uint)vk,0);
            input.data.key.flags = (uint)(8 | (up ? 2 : 0));
            return input;
        }

        static Input Character(char c, bool up) {
            Input e = new Input();
            e.type = 1;
            e.data.key.scan = c;
            e.data.key.flags = (uint)(4 | (up ? 2 : 0));
            return e;
        }

        public void EnterCode(string code) {
            Guard();
            if (!Regex.IsMatch(code, @"\A[A-Za-z0-9]{4,}\z")) throw new InvalidOperationException("兌換碼格式不符。");
            if (DirectInput) {
                Input[] sequence = new Input[code.Length * 2];
                for (int i = 0; i < code.Length; i++) {
                    sequence[2*i] = Character(code[i],false);
                    sequence[2*i+1] = Character(code[i],true);
                }
                Send(sequence);
                return;
            }
            Clipboard.SetDataObject(code,true,3,25);
            if (!String.Equals(Clipboard.GetText(),code,StringComparison.Ordinal))
                throw new InvalidOperationException("剪貼簿內容有變動，請重試。");
            Send(Stroke(Keys.ControlKey,false),Stroke(Keys.V,false),Stroke(Keys.V,true),Stroke(Keys.ControlKey,true));
        }

        public void Space() { Send(Stroke(Keys.Space,false),Stroke(Keys.Space,true)); }

        public bool CancelUnchangedDialog(View submitted) {
            // The result may have arrived between timer ticks. Check again immediately before Esc.
            if (!Observe().SameEntry(submitted)) return false;
            Send(Stroke(Keys.Escape,false),Stroke(Keys.Escape,true));
            return true;
        }
    }
}
