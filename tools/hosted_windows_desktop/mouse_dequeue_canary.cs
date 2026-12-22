using System;
using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

public static partial class UrgalDesktopCanary
{
    private const uint WmLeftDown = 0x0201, WmLeftUp = 0x0202, WmQuit = 0x0012, PmRemove = 1;

    [StructLayout(LayoutKind.Sequential)]
    private struct QueuedMouseMessage
    {
        public IntPtr Hwnd;
        public uint Message;
        public IntPtr WParam, LParam;
        public uint Time;
        public NativePoint Point;
        public uint Private;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct InputMessageSource { public int Device, Origin; }

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern bool PeekMessageW(out QueuedMouseMessage m, IntPtr hwnd, uint min, uint max, uint flags);
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern IntPtr DispatchMessageW(ref QueuedMouseMessage m);
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern bool GetCurrentInputMessageSource(out InputMessageSource source);
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern short GetAsyncKeyState(int key);

    private static bool MouseEdge(uint message) { return message == WmLeftDown || message == WmLeftUp; }
    private static IntPtr ClickPosition() { return new IntPtr(X | (Y << 16)); }

    // One permit per removed message, usable only during its synchronous dispatch.
    // The label is fixture metadata, never authentication of a sender.
    private sealed class DequeueReceipt
    {
        private readonly IntPtr hwnd;
        private readonly int down, up;
        private QueuedMouseMessage dispatch;
        private bool open, consumed;
        private int count;
        public bool Rejected { get; private set; }
        public bool WithoutDequeue { get; private set; }
        public bool Complete { get { return !Rejected && !open && count == 2; } }

        public DequeueReceipt(IntPtr hwnd, int down, int up)
        {
            this.hwnd = hwnd;
            this.down = down;
            this.up = up;
        }

        public bool Begin(bool removed, QueuedMouseMessage message, IntPtr extra)
        {
            long xy = message.LParam.ToInt64();
            if (Rejected || open || !removed || count >= 2
                || message.Hwnd != hwnd || message.Message != (count == 0 ? WmLeftDown : WmLeftUp)
                || (short)xy != X || (short)(xy >> 16) != Y
                || extra.ToInt64() != (count == 0 ? down : up))
            {
                Rejected = true;
                return false;
            }
            dispatch = message;
            open = true;
            consumed = false;
            return true;
        }

        public void Receive(IntPtr target, uint message, IntPtr wp, IntPtr lp, bool injectedMouse)
        {
            if (!open)
                WithoutDequeue = true;
            if (Rejected || !open || consumed || !injectedMouse || target != dispatch.Hwnd
                || message != dispatch.Message || wp != dispatch.WParam || lp != dispatch.LParam)
            {
                Rejected = true;
                return;
            }
            consumed = true;
        }

        public void Invalidate() { Rejected = true; }

        public bool Close()
        {
            if (!open || !consumed)
                Rejected = true;
            open = false;
            if (!Rejected)
                ++count;
            return !Rejected;
        }
    }

    private sealed class DequeueWindow : Form
    {
        public DequeueReceipt Receipt;
        public int ObservedEdges;

        public DequeueWindow()
        {
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.CenterScreen;
            ShowInTaskbar = false;
            Text = "Urgal generated mouse dequeue";
            ClientSize = new Size(CanvasWidth, CanvasHeight);
        }

        protected override void WndProc(ref Message m)
        {
            if (Receipt != null && MouseEdge((uint)m.Msg))
            {
                ++ObservedEdges;
                InputMessageSource source;
                // IMDT_MOUSE and IMO_INJECTED (ordinary non-UIAccess SendInput).
                bool injected = GetCurrentInputMessageSource(out source) && source.Device == 2 && source.Origin == 2;
                Receipt.Receive(m.HWnd, (uint)m.Msg, m.WParam, m.LParam,
                    injected && GetForegroundWindow() == m.HWnd && GetFocus() == m.HWnd);
            }
            base.WndProc(ref m);
        }
    }

    // Only this self-owned fixture's window is polled. PeekMessage may dispatch
    // synchronous sent messages before returning; they never acquire a permit.
    private static bool DrainMouseWindow(IntPtr hwnd, DequeueReceipt receipt)
    {
        for (int budget = 0; budget < 64; ++budget)
        {
            QueuedMouseMessage message;
            bool removed = PeekMessageW(out message, hwnd, 0, 0, PmRemove);
            if (!removed)
                return receipt == null || !receipt.Rejected;
            IntPtr extra = GetMessageExtraInfo();  // First native call after successful removal.
            if (message.Message == WmQuit)
            {
                if (receipt != null)
                    receipt.Invalidate();
                return false;
            }
            bool edge = receipt != null && MouseEdge(message.Message);
            if (edge && !receipt.Begin(removed, message, extra))
                return false;
            DispatchMessageW(ref message);
            if (edge && !receipt.Close())
                return false;
            if (receipt != null && receipt.Rejected)
                return false;
        }
        return false;  // No empty tail was seen within this drain.
    }

    private static bool OwnsMouseWindow(DequeueWindow form, IntPtr hwnd, uint pid, out NativePoint screen)
    {
        screen = new NativePoint(X, Y);
        uint owner;
        Rect client;
        return hwnd != IntPtr.Zero && form.IsHandleCreated && form.Handle == hwnd
            && IsWindowVisible(hwnd) && !IsIconic(hwnd) && GetForegroundWindow() == hwnd && GetFocus() == hwnd
            && GetWindowThreadProcessId(hwnd, out owner) == GetCurrentThreadId() && owner == pid
            && GetClientRect(hwnd, out client) && client.Left == 0 && client.Top == 0
            && client.Right == CanvasWidth && client.Bottom == CanvasHeight
            && ClientToScreen(hwnd, ref screen) && WindowFromPoint(screen) == hwnd;
    }

    private static Result LiveDequeue()
    {
        if (!Interactive())
            return Result.NotInteractive;
        IntPtr dpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (dpi == IntPtr.Zero)
            return Result.WindowUnverified;
        try
        {
            using (var form = new DequeueWindow())
            using (var proc = Process.GetCurrentProcess())
            {
                uint pid = (uint)proc.Id;
                form.Show();  // No focus forcing, desktop changes or external window.
                IntPtr hwnd = form.Handle;
                NativePoint point;
                var limit = Stopwatch.StartNew();
                while (limit.ElapsedMilliseconds < 900 && !OwnsMouseWindow(form, hwnd, pid, out point))
                {
                    DrainMouseWindow(hwnd, null);
                    Thread.Sleep(20);
                }
                if (!OwnsMouseWindow(form, hwnd, pid, out point) || !Interactive()
                    || !SetCursorPos(point.X, point.Y) || !OwnsMouseWindow(form, hwnd, pid, out point)
                    || !PointerAt(point) || !DrainMouseWindow(hwnd, null))
                    return Result.InputGuardRejected;

                int down = (Guid.NewGuid().GetHashCode() & 0x3fffffff) | 1;
                int up = down | 0x40000000;  // Distinct positive, pointer-sized labels in this fixture.
                var sent = new DequeueReceipt(hwnd, down, up);
                form.Receipt = sent;
                // A real same-thread, nonqueued control, to this window only.
                SendMessageW(hwnd, WmLeftUp, IntPtr.Zero, ClickPosition());
                if (form.ObservedEdges != 1 || !sent.WithoutDequeue || !sent.Rejected || sent.Complete)
                    return Result.ControlProofFailed;
                if (!OwnsMouseWindow(form, hwnd, pid, out point) || !PointerAt(point) || !Interactive()
                    || ((GetAsyncKeyState(1) | GetAsyncKeyState(2) | GetAsyncKeyState(4)) & 0x8000) != 0)
                    return Result.InputGuardRejected;

                var receipt = new DequeueReceipt(hwnd, down, up);
                form.Receipt = receipt;
                var dose = new Input[] { Mouse(LeftDown, down), Mouse(LeftUp, up) };
                int size = Marshal.SizeOf(typeof(Input));
                uint inserted = SendInput(2, dose, size);
                if (inserted != 2)
                {
                    form.Receipt = null;  // Cleanup cannot earn a receipt.
                    if (inserted == 1 && OwnsMouseWindow(form, hwnd, pid, out point) && PointerAt(point))
                        SendInput(1, new Input[] { dose[1] }, size);
                    return Result.InputInjectionFailed;
                }

                limit.Restart();
                while (limit.ElapsedMilliseconds < 900)
                {
                    bool drained = DrainMouseWindow(hwnd, receipt);
                    if (receipt.Rejected || !OwnsMouseWindow(form, hwnd, pid, out point) || !PointerAt(point))
                        return Result.InputUnreceived;
                    if (drained && receipt.Complete)
                        return Result.Verified;
                    Thread.Sleep(10);
                }
                return Result.InputUnreceived;
            }
        }
        finally { SetThreadDpiAwarenessContext(dpi); }
    }

    private static bool PolicyDequeue()
    {
        if (!Selfcheck() || Marshal.SizeOf(typeof(QueuedMouseMessage)) != (IntPtr.Size == 8 ? 48 : 32))
            return false;
        IntPtr hwnd = new IntPtr(1), down = new IntPtr(17), up = new IntPtr(19);
        var press = new QueuedMouseMessage { Hwnd = hwnd, Message = WmLeftDown, LParam = ClickPosition() };
        var release = press;
        release.Message = WmLeftUp;
        var good = new DequeueReceipt(hwnd, 17, 19);
        if (!good.Begin(true, press, down))
            return false;
        good.Receive(hwnd, WmLeftDown, press.WParam, press.LParam, true);
        if (!good.Close() || good.Complete || !good.Begin(true, release, up))
            return false;
        good.Receive(hwnd, WmLeftUp, release.WParam, release.LParam, true);
        if (!good.Close() || !good.Complete || good.Begin(true, release, up))
            return false;
        var foreign = press;
        foreign.Hwnd = new IntPtr(2);
        var wrongPoint = press;
        wrongPoint.LParam = IntPtr.Zero;
        if (new DequeueReceipt(hwnd, 17, 19).Begin(false, press, down)
            || new DequeueReceipt(hwnd, 17, 19).Begin(true, release, up)
            || new DequeueReceipt(hwnd, 17, 19).Begin(true, foreign, down)
            || new DequeueReceipt(hwnd, 17, 19).Begin(true, wrongPoint, down)
            || new DequeueReceipt(hwnd, 17, 19).Begin(true, press, up))
            return false;
        var missing = new DequeueReceipt(hwnd, 17, 19);
        var posted = new DequeueReceipt(hwnd, 17, 19);
        var duplicate = new DequeueReceipt(hwnd, 17, 19);
        var stale = new DequeueReceipt(hwnd, 17, 19);
        if (!missing.Begin(true, press, down) || missing.Close() || !posted.Begin(true, press, down)
            || !duplicate.Begin(true, press, down) || !stale.Begin(true, press, down))
            return false;
        posted.Receive(hwnd, WmLeftDown, press.WParam, press.LParam, false);
        duplicate.Receive(hwnd, WmLeftDown, press.WParam, press.LParam, true);
        duplicate.Receive(hwnd, WmLeftDown, press.WParam, press.LParam, true);
        stale.Receive(hwnd, WmLeftDown, press.WParam, press.LParam, true);
        return !posted.Close() && !duplicate.Close() && stale.Close() && !stale.Begin(true, release, down);
    }

    public static Result RunDequeue(bool selfcheckOnly)
    {
        try
        {
            if (!PolicyDequeue())
                return Result.ControlProofFailed;
            if (selfcheckOnly)
                return Result.SelfcheckPassed;
            return Thread.CurrentThread.GetApartmentState() == ApartmentState.STA
                ? LiveDequeue() : Result.NotInteractive;
        }
        catch (Exception) { return Result.InternalError; }
    }
}
