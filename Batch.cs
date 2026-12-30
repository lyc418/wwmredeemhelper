using System;
using System.Drawing;

namespace Wwm {
    public interface IGame {
        void Guard();
        View Observe();
        void Click(Point point);
        void EnterCode(string code);
        void Space();
        bool CancelUnchangedDialog(View submitted);
    }

    public enum ActionMode { Fill, Space, Click }

    public sealed class Batch {
        enum Step { Find, WaitBox, Focus, Check, WaitMenu, AfterCancel }
        readonly IGame game;
        readonly ActionMode mode;
        readonly string[] codes;
        readonly long interval;
        Step step;
        long due, deadline;
        View previous, field, submitted;
        long submittedAt, unchangedSince = -1, blankSince = -1;
        bool cancelAttempted;
        int emptyInk;
        public int Position { get; private set; }
        public bool Running { get; private set; }
        public string Message { get; private set; }
        public int Sent { get; private set; }
        public int CancelledDialogs { get; private set; }
        public string Phase { get { return step.ToString(); } }
        public Page LastPage { get; private set; }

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

        void Next(long now) {
            if (Position == codes.Length) Stop("已送出至最後一組，請核對遊戲結果。");
            else Wait(Step.Find,now,150,3000,"準備下一組…");
        }

        void CheckReturn(long now, View v, bool stable) {
            if (v.Page == Page.Settings && stable) {
                Next(now);
                return;
            }
            bool sameBox = v.Page == Page.Dialog && v.Matches(submitted);
            if (sameBox && v.Ink <= 12) {
                if (blankSince < 0) blankSince = now;
                if (stable && now-blankSince >= 800) {
                    Next(now);
                    return;
                }
            } else blankSince = -1;

            if (step == Step.AfterCancel || cancelAttempted) return;
            if (!sameBox || !v.SameEntry(submitted)) {
                unchangedSince = -1;
                Message = sameBox ? "輸入欄已變動，等待清空或回到設定頁…" : "等待設定頁或空白兌換彈窗…";
                return;
            }
            if (unchangedSince < 0) unchangedSince = now;
            Message = "上一組仍在欄內，等待遊戲回應…";
            if (!stable || now - unchangedSince < 1000 || now - submittedAt < 5000) return;
            cancelAttempted = true;
            if (game.CancelUnchangedDialog(submitted)) {
                CancelledDialogs++;
                Wait(Step.AfterCancel,now,450,7000,"已按一次 Esc，等待回到設定頁…");
            }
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
                        case Step.WaitMenu: Stop("未看到設定頁或空白兌換欄，請核對提示後再繼續。"); break;
                        case Step.AfterCancel: Stop("已按過一次 Esc，仍未返回。請手動核對遊戲提示。"); break;
                        default: Stop("未能確認文字已出現，已停在本組。請檢查輸入欄。"); break;
                    }
                    return;
                }
                View v = game.Observe();
                LastPage = v.Page;
                bool stable = v.Matches(previous);
                View last = previous;
                previous = v;
                due = now + 145;

                if (step == Step.WaitMenu || step == Step.AfterCancel) {
                    CheckReturn(now,v,stable);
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
                submitted = v;
                submittedAt = now;
                unchangedSince = blankSince = -1;
                cancelAttempted = false;
                if (mode == ActionMode.Space) game.Space();
                else game.Click(v.Confirm);
                Position++;
                Sent++;
                Wait(Step.WaitMenu,now,Position == codes.Length ? 600 : interval,16000,"已送出，等待遊戲回應…");
            } catch (Exception e) { Stop(e.Message); }
        }
    }
}
