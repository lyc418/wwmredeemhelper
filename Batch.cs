using System;
using System.Drawing;

namespace Wwm {
    public interface IGame {
        void Guard();
        View Observe();
        void Click(Point point);
        void EnterCode(string code);
        void Space();
    }

    public enum ActionMode { Fill, Space, Click }

    public sealed class Batch {
        enum Step { Find, WaitBox, Focus, Check, WaitMenu }
        readonly IGame game;
        readonly ActionMode mode;
        readonly string[] codes;
        readonly long interval;
        Step step;
        long due, deadline;
        View previous, field;
        int emptyInk;
        public int Position { get; private set; }
        public bool Running { get; private set; }
        public string Message { get; private set; }
        public int Sent { get; private set; }

        public Batch(IGame game, string[] codes, int index, ActionMode mode, int intervalMs) {
            if (index < 0 || index >= codes.Length) throw new ArgumentOutOfRangeException("index");
            this.game = game;
            this.codes = codes;
            this.mode = mode;
            interval = Math.Max(1000,intervalMs);
            Position = index;
            Running = true;
            Wait(Step.Find,0,0,3000,"正在辨識兌換碼頁面…");
        }

        void Wait(Step next, long now, long delay, int timeout, string message) {
            step = next;
            due = now + delay;
            deadline = due + timeout;
            previous = null;
            Message = message;
        }

        public void Stop(string message) {
            Running = false;
            Message = message;
        }

        public void Tick(long now) {
            if (!Running) return;
            try {
                game.Guard();
                if (now < due) return;
                if (now > deadline) {
                    switch (step) {
                        case Step.Find: Stop("找不到兌換碼頁面，請對照說明檢查畫面。"); break;
                        case Step.WaitBox: Stop("未看到兌換彈窗，請手動開啟彈窗後重新開始。"); break;
                        case Step.WaitMenu: Stop("送出後未回到設定頁，請先核對遊戲提示。"); break;
                        default: Stop("未能確認文字已出現，已停在本組。請檢查輸入欄。"); break;
                    }
                    return;
                }
                View v = game.Observe();
                bool stable = v.Matches(previous);
                View last = previous;
                previous = v;
                due = now + 145;

                if (step == Step.WaitMenu) {
                    if (v.Page == Page.Settings && stable)
                        Wait(Step.Find,now,150,3000,"準備下一組…");
                    return;
                }

                if (step == Step.Find || step == Step.WaitBox) {
                    if (!stable) return;
                    if (step == Step.Find && v.Page == Page.Settings) {
                        game.Click(v.Target);
                        Wait(Step.WaitBox,now,350,5000,"已點兌換碼，等待彈窗…");
                    } else if (v.Page == Page.Dialog) {
                        if (v.Ink > 12) { Stop("輸入欄已有文字，請清空後再開始。"); return; }
                        field = v;
                        game.Click(v.Target);
                        Wait(Step.Focus,now,350,2500,"已點輸入欄，等待焦點…");
                    }
                    return;
                }

                if (!v.Matches(field)) {
                    Stop("兌換視窗發生變化，已停在本組。");
                    return;
                }
                if (step == Step.Focus) {
                    if (v.Ink > 12) { Stop("輸入欄並非空白，已停止。"); return; }
                    emptyInk = v.Ink;
                    game.EnterCode(codes[Position]);
                    Wait(Step.Check,now,375,2500,"已嘗試輸入，檢查是否出現文字…");
                    return;
                }

                // A failed paste must never trigger a confirmation.
                if (!stable || Math.Min(v.Ink,last.Ink) < emptyInk + 14) return;
                if (mode == ActionMode.Fill) {
                    Stop("已填入本組，未送出。請自行確認，成功後點「標為已使用」。");
                    return;
                }
                if (mode == ActionMode.Space) game.Space();
                else game.Click(v.Confirm);
                Position++;
                Sent++;
                if (Position == codes.Length) {
                    Stop("已送出至最後一組，請核對遊戲結果。");
                    return;
                }
                Wait(Step.WaitMenu,now,interval,8000,"已送出，等待設定頁重新出現…");
            } catch (Exception e) { Stop(e.Message); }
        }
    }
}
