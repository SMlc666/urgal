using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

// No assets, arbitrary targets, display switches, or emitted screen contents.
public static class UrgalDesktopCanary
{
    private const int CanvasWidth = 640, CanvasHeight = 480;
    private const int X = CanvasWidth / 2, Y = CanvasHeight / 2;
    private const uint LeftDown = 0x0002, LeftUp = 0x0004;
    private const int WmKeyDown = 0x0100, WmKeyUp = 0x0101, WmSysKeyDown = 0x0104, WmSysKeyUp = 0x0105;
    private const ushort ScanL = 0x26;
    private const int VirtualL = 0x4c;
    private const uint ScanCode = 0x0008, ReleaseKey = 0x0002;
    private static readonly Point[] Probes = {
        new Point(64, 64), new Point(576, 64),
        new Point(64, 416), new Point(576, 416)
    };
    private static readonly int[] Before = { 0xd53943, 0x28a657, 0x315bc8, 0xf2b834 };
    private static readonly int[] After = { 0x713db4, 0x21aeb8, 0xf07d36, 0x416844 };

    public enum Result {
        SelfcheckPassed, Verified, NotInteractive, WindowUnverified, BaselineUnverified,
        InputGuardRejected, InputInjectionFailed, InputUnreceived, AfterUnverified,
        ControlProofFailed, InternalError
    }

    private enum Marker { Unverified, Before, After }
    private enum Proof { BaselineMissing, InputMissing, InputUnexpected, AfterMissing, Verified }

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X, Y;
        public NativePoint(int x, int y) { X = x; Y = y; }
    }

    // MOUSEINPUT is the widest member of Win32 INPUT's union on x86/x64.
    // The natural UIntPtr alignment is required for the x64 layout.
    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput
    {
        public int Dx, Dy;
        public uint MouseData, Flags, Time;
        public UIntPtr Extra;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardInput
    {
        public ushort VirtualKey, Scan;
        public uint Flags, Time;
        public UIntPtr Extra;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputPayload
    {
        [FieldOffset(0)] public MouseInput Mouse;
        [FieldOffset(0)] public KeyboardInput Keyboard;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Input { public uint Type; public InputPayload Payload; }

    [StructLayout(LayoutKind.Sequential)]
    private struct UserObjectFlags { public int Inherit, Reserved; public uint Flags; }

    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] private static extern IntPtr GetProcessWindowStation();
    [DllImport("user32.dll")] private static extern IntPtr GetThreadDesktop(uint id);
    [DllImport("user32.dll")] private static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] private static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "GetUserObjectInformationW", ExactSpelling = true)]
    private static extern bool DesktopName(IntPtr handle, int selector, StringBuilder buffer,
                                           uint size, out uint needed);
    [DllImport("user32.dll", EntryPoint = "GetUserObjectInformationW", ExactSpelling = true)]
    private static extern bool StationFlags(IntPtr handle, int selector, out UserObjectFlags flags,
                                            uint size, out uint needed);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern IntPtr GetFocus();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr window, ref NativePoint point);
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(NativePoint point);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out NativePoint point);
    [DllImport("user32.dll")] private static extern IntPtr GetMessageExtraInfo();
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int virtualKey);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint MapVirtualKeyW(uint code, uint mapType);
    [DllImport("user32.dll")] private static extern uint SendInput(uint count, Input[] inputs, int elementBytes);

    private sealed class Fixture : Form
    {
        private readonly int token;
        private readonly bool keyOnly;
        public bool Armed, Unexpected;
        public int Downs, Ups;
        public Fixture(Point location, int inputToken, bool keyboard)
        {
            token = inputToken;
            keyOnly = keyboard;
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            ShowInTaskbar = false;
            Text = "Urgal synthetic desktop canary";
            ClientSize = new Size(CanvasWidth, CanvasHeight);
            Location = location;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.UserPaint, true);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            int[] palette = Ups == 1 ? After : Before;
            for (int i = 0; i < palette.Length; ++i)
            {
                using (SolidBrush fill = new SolidBrush(Color.FromArgb(unchecked((int)0xff000000) | palette[i])))
                    e.Graphics.FillRectangle(fill, i % 2 * X, i / 2 * Y, X, Y);
            }
        }

        protected override void WndProc(ref Message m)
        {
            const int MouseDown = 0x0201, MouseUp = 0x0202;
            if (keyOnly && (m.Msg == WmKeyDown || m.Msg == WmKeyUp || m.Msg == WmSysKeyDown || m.Msg == WmSysKeyUp))
            {
                bool down = m.Msg == WmKeyDown;
                bool match = Armed && GetForegroundWindow() == Handle && GetFocus() == Handle &&
                             ExpectedL(m.Msg, m.WParam.ToInt64(), unchecked((uint)m.LParam.ToInt64()),
                                       GetMessageExtraInfo().ToInt64(), token);
                if (!match || (down ? Downs != 0 || Ups != 0 : Downs != 1 || Ups != 0))
                    Unexpected = true;
                else if (down)
                    ++Downs;
                else
                {
                    ++Ups;
                    Invalidate();
                }
            }
            else if (keyOnly && ((m.Msg == 0x0008 && (Armed || Downs != 0)) ||
                                m.Msg == MouseDown || m.Msg == MouseUp))
                Unexpected = true;  // Lost focus or unexpected mouse input in the key-only fixture.
            else if (m.Msg == MouseDown || m.Msg == MouseUp)
            {
                long xy = m.LParam.ToInt64();
                bool match = Armed && GetMessageExtraInfo().ToInt64() == token &&
                             (short)xy == X && (short)(xy >> 16) == Y &&
                             GetForegroundWindow() == Handle && GetFocus() == Handle;
                if (!match || (m.Msg == MouseDown ? Downs != 0 || Ups != 0 : Downs != 1 || Ups != 0))
                    Unexpected = true;
                else if (m.Msg == MouseDown)
                    ++Downs;
                else
                {
                    ++Ups;
                    Invalidate();
                }
            }
            base.WndProc(ref m);
        }
    }

    private static bool Interactive()
    {
        const int UoiFlags = 1, UoiName = 2;
        const uint WsfVisible = 1, DesktopReadObjects = 1;
        if (!Environment.UserInteractive)
            return false;
        using (Process p = Process.GetCurrentProcess())
            if (p.SessionId <= 0)
                return false;
        IntPtr station = GetProcessWindowStation(), thread = GetThreadDesktop(GetCurrentThreadId());
        UserObjectFlags flags;
        uint needed;
        if (station == IntPtr.Zero || thread == IntPtr.Zero ||
            !StationFlags(station, UoiFlags, out flags, (uint)Marshal.SizeOf(typeof(UserObjectFlags)), out needed) ||
            (flags.Flags & WsfVisible) == 0)
            return false;
        IntPtr input = OpenInputDesktop(0, false, DesktopReadObjects);
        if (input == IntPtr.Zero)
            return false;
        try
        {
            var a = new StringBuilder(128);
            var b = new StringBuilder(128);
            return DesktopName(thread, UoiName, a, 256, out needed) &&
                   DesktopName(input, UoiName, b, 256, out needed) &&
                   a.Length != 0 && String.Equals(a.ToString(), b.ToString(), StringComparison.Ordinal);
        }
        finally { CloseDesktop(input); }
    }

    private static bool Guard(Fixture form, IntPtr hwnd, uint owner, Rectangle placement, bool requireInputDesktop)
    {
        uint pid;
        Rect client, outer;
        var origin = new NativePoint(0, 0);
        var end = new NativePoint(CanvasWidth, CanvasHeight);
        if ((requireInputDesktop && !Interactive()) ||
            hwnd == IntPtr.Zero || !form.IsHandleCreated || form.Handle != hwnd ||
            GetForegroundWindow() != hwnd || GetFocus() != hwnd || !IsWindowVisible(hwnd) || IsIconic(hwnd) ||
            GetWindowThreadProcessId(hwnd, out pid) != GetCurrentThreadId() || pid != owner ||
            !GetClientRect(hwnd, out client) || client.Left != 0 || client.Top != 0 ||
            client.Right != CanvasWidth || client.Bottom != CanvasHeight ||
            !GetWindowRect(hwnd, out outer) || outer.Left != placement.Left || outer.Top != placement.Top ||
            outer.Right != placement.Right || outer.Bottom != placement.Bottom ||
            !ClientToScreen(hwnd, ref origin) || !ClientToScreen(hwnd, ref end) ||
            origin.X != placement.Left || origin.Y != placement.Top ||
            end.X != placement.Right || end.Y != placement.Bottom)
            return false;
        if (WindowFromPoint(new NativePoint(origin.X + X, origin.Y + Y)) != hwnd)
            return false;
        foreach (Point probe in Probes)
            // Bracket every pixel of each 3x3 screen sample.
            for (int dx = -1; dx <= 1; ++dx)
                for (int dy = -1; dy <= 1; ++dy)
                    if (WindowFromPoint(new NativePoint(origin.X + probe.X + dx, origin.Y + probe.Y + dy)) != hwnd)
                        return false;
        return true;
    }

    private static bool PaintMatches(int[] reads, int[] expected)
    {
        if (reads.Length != expected.Length * 9)
            return false;
        for (int i = 0; i < reads.Length; ++i)
            if (reads[i] != expected[i / 9])
                return false;
        return true;
    }

    private static Marker Classify(int[] reads)
    {
        return PaintMatches(reads, Before) ? Marker.Before :
               PaintMatches(reads, After) ? Marker.After : Marker.Unverified;
    }

    private static Marker ReadScreen(Fixture form, IntPtr hwnd, uint owner, Rectangle placement)
    {
        if (!Guard(form, hwnd, owner, placement, true))
            return Marker.Unverified;
        var reads = new int[Probes.Length * 9];
        int i = 0;
        // These are independent screen reads, not DrawToBitmap or PrintWindow.
        // Raw pixel bytes stay only in memory and are never emitted.
        using (var patch = new Bitmap(3, 3, PixelFormat.Format32bppRgb))
        using (Graphics graphics = Graphics.FromImage(patch))
        {
            foreach (Point probe in Probes)
            {
                graphics.CopyFromScreen(placement.X + probe.X - 1, placement.Y + probe.Y - 1,
                                        0, 0, new Size(3, 3), CopyPixelOperation.SourceCopy);
                for (int y = 0; y < 3; ++y)
                    for (int x = 0; x < 3; ++x)
                        reads[i++] = patch.GetPixel(x, y).ToArgb() & 0xffffff;
            }
        }
        return Guard(form, hwnd, owner, placement, true) ? Classify(reads) : Marker.Unverified;
    }

    private static Proof Verify(Marker initial1, Marker initial2, int downs, int ups, bool unexpected,
                                Marker next1, Marker next2)
    {
        if (initial1 != Marker.Before || initial2 != Marker.Before)
            return Proof.BaselineMissing;
        if (unexpected || downs > 1 || ups > 1)
            return Proof.InputUnexpected;
        if (downs != 1 || ups != 1)
            return Proof.InputMissing;
        return next1 == Marker.After && next2 == Marker.After ? Proof.Verified : Proof.AfterMissing;
    }

    private static Marker Pattern(Fixture form, IntPtr hwnd, uint owner, Rectangle placement, Marker want)
    {
        var limit = Stopwatch.StartNew();
        while (limit.ElapsedMilliseconds < 1400)
        {
            Application.DoEvents();
            if (form.IsDisposed || form.Unexpected)
                break;
            Marker actual = ReadScreen(form, hwnd, owner, placement);
            if (actual == want)
                return actual;
            Thread.Sleep(25);
        }
        return Marker.Unverified;
    }

    private static bool PointerAt(NativePoint expected)
    {
        NativePoint observed;
        return GetCursorPos(out observed) && expected.X == observed.X && expected.Y == observed.Y;
    }

    private static Input Mouse(uint flags, int token)
    {
        return new Input { Type = 0, Payload = new InputPayload {
            Mouse = new MouseInput { Flags = flags, Extra = new UIntPtr((uint)token) }
        } };
    }

    private static bool ExpectedL(int message, long vk, uint bits, long packetToken, int token)
    {
        if ((message != WmKeyDown && message != WmKeyUp) || vk != VirtualL || packetToken != token)
            return false;
        uint expected = 1u | ((uint)ScanL << 16);
        if (message == WmKeyUp)
            expected |= 0xc0000000u;  // Previous state and transition bits.
        return (bits & 0xe1ffffffu) == expected;
    }

    private static bool LReady()
    {
        // Do not change layout or release an unrelated held key.
        if (MapVirtualKeyW(ScanL, 1u) != VirtualL)  // MAPVK_VSC_TO_VK
            return false;
        foreach (int key in new int[] { VirtualL, 0x10, 0x11, 0x12, 0x5b, 0x5c })
            if ((GetAsyncKeyState(key) & 0x8000) != 0)
                return false;
        return true;
    }

    private static Input Keyboard(bool up, int token)
    {
        return new Input { Type = 1, Payload = new InputPayload {
            Keyboard = new KeyboardInput { Scan = ScanL, Flags = ScanCode | (up ? ReleaseKey : 0u),
                Extra = new UIntPtr((uint)token) }
        } };
    }

    private static Result ScreenAndInput(bool keyOnly)
    {
        if (!Interactive())
            return Result.NotInteractive;
        // Preserve the process/session configuration; DPI awareness is scoped
        // to this thread solely to get physical screen coordinates.
        IntPtr previousDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (previousDpi == IntPtr.Zero)
            return Result.WindowUnverified;
        try
        {
            Screen primary = Screen.PrimaryScreen;
            if (primary == null)
                return Result.WindowUnverified;
            Rectangle desktop = primary.Bounds;
            if (desktop.Width < CanvasWidth || desktop.Height < CanvasHeight)
                return Result.WindowUnverified;
            var placement = new Rectangle(desktop.Left + (desktop.Width - CanvasWidth) / 2,
                                          desktop.Top + (desktop.Height - CanvasHeight) / 2, CanvasWidth, CanvasHeight);
            uint owner;
            using (Process p = Process.GetCurrentProcess())
                owner = (uint)p.Id;
            int token = Guid.NewGuid().GetHashCode() & 0x7fffffff;
            token = token != 0 ? token : 1;
            using (var form = new Fixture(placement.Location, token, keyOnly))
            {
                if (!Interactive())
                    return Result.NotInteractive;
                form.Show();  // Do not force focus, switch desktops, or use TopMost.
                IntPtr hwnd = form.Handle;
                var windowTime = Stopwatch.StartNew();
                while (windowTime.ElapsedMilliseconds < 900 && !Guard(form, hwnd, owner, placement, true))
                {
                    Application.DoEvents();
                    Thread.Sleep(20);
                }
                if (!Guard(form, hwnd, owner, placement, true))
                    return Result.WindowUnverified;
                Marker baseline1 = Pattern(form, hwnd, owner, placement, Marker.Before);
                Thread.Sleep(35);
                Marker baseline2 = Pattern(form, hwnd, owner, placement, Marker.Before);
                if (baseline1 != Marker.Before || baseline2 != Marker.Before)
                    return Result.BaselineUnverified;
                if (Verify(baseline1, baseline2, form.Downs, form.Ups, form.Unexpected, Marker.After, Marker.After)
                    != Proof.InputMissing)
                    return Result.ControlProofFailed;  // Omit input even with a hypothetical matching after image.

                var point = new NativePoint(placement.Left + X, placement.Top + Y);
                if (keyOnly)
                {
                    if (!Guard(form, hwnd, owner, placement, true) || !LReady() ||
                        !Guard(form, hwnd, owner, placement, true))
                        return Result.InputGuardRejected;
                }
                else if (!Guard(form, hwnd, owner, placement, true) || !SetCursorPos(point.X, point.Y) ||
                    !Guard(form, hwnd, owner, placement, true) || !PointerAt(point) ||
                    WindowFromPoint(point) != hwnd || GetForegroundWindow() != hwnd || GetFocus() != hwnd)
                    return Result.InputGuardRejected;
                form.Armed = true;
                int size = Marshal.SizeOf(typeof(Input));
                var pair = keyOnly
                    ? new Input[] { Keyboard(false, token), Keyboard(true, token) }
                    : new Input[] { Mouse(LeftDown, token), Mouse(LeftUp, token) };
                uint sent = SendInput((uint)pair.Length, pair, size);
                if (sent != pair.Length)
                {
                    // Never send a second down. Best-effort release only
                    // if the first event was inserted and ownership still holds.
                    if (sent == 1 && (keyOnly || PointerAt(point)) && Guard(form, hwnd, owner, placement, true))
                        SendInput(1, new Input[] { pair[1] }, size);
                    return Result.InputInjectionFailed;
                }

                var inputTime = Stopwatch.StartNew();
                while (inputTime.ElapsedMilliseconds < 900 && form.Ups == 0 && !form.Unexpected)
                {
                    Application.DoEvents();
                    if (!Guard(form, hwnd, owner, placement, true))
                        return Result.InputGuardRejected;
                    Thread.Sleep(20);
                }
                form.Armed = false;
                if (form.Unexpected || form.Downs != 1 || form.Ups != 1)
                    return Result.InputUnreceived;
                Marker after1 = Pattern(form, hwnd, owner, placement, Marker.After);
                Thread.Sleep(35);
                Marker after2 = Pattern(form, hwnd, owner, placement, Marker.After);
                if (Verify(baseline1, baseline2, form.Downs, form.Ups, form.Unexpected, after1, after2)
                    != Proof.Verified)
                    return Result.AfterUnverified;
                // Replay of one old *physical* sample must fail, despite the real,
                // token-tagged click and the other verified fresh after reading.
                if (Verify(baseline1, baseline2, form.Downs, form.Ups, false, baseline1, after2)
                    != Proof.AfterMissing ||
                    Verify(baseline1, baseline2, form.Downs, form.Ups, false, after1, baseline2)
                    != Proof.AfterMissing)
                    return Result.ControlProofFailed;
                return Result.Verified;
            }
        }
        finally { SetThreadDpiAwarenessContext(previousDpi); }
    }

    private static int[] Expand(int[] src)
    {
        var cells = new int[36];
        for (int i = 0; i < cells.Length; ++i)
            cells[i] = src[i / 9];
        return cells;
    }

    private static bool Selfcheck()
    {
        var stale = Expand(Before);
        var fresh = Expand(After);
        Marker start = Classify(stale), end = Classify(fresh);
        fresh[1] ^= 1;
        return Marshal.SizeOf(typeof(Input)) == (IntPtr.Size == 8 ? 40 : 28) &&
               start == Marker.Before && end == Marker.After && Classify(fresh) == Marker.Unverified &&
               Verify(start, start, 1, 1, false, end, end) == Proof.Verified &&
               Verify(start, start, 0, 0, false, end, end) == Proof.InputMissing &&
               Verify(start, start, 1, 1, false, start, end) == Proof.AfterMissing &&
               Verify(start, start, 1, 1, false, end, start) == Proof.AfterMissing &&
               Verify(Marker.Unverified, start, 1, 1, false, end, end) == Proof.BaselineMissing &&
               Verify(start, Marker.Unverified, 1, 1, false, end, end) == Proof.BaselineMissing &&
               Verify(start, start, 2, 1, false, end, end) == Proof.InputUnexpected &&
               Verify(start, start, 1, 1, true, end, end) == Proof.InputUnexpected;
    }

    private static bool KeyboardSelfcheck()
    {
        if (IntPtr.Size != 4 && IntPtr.Size != 8)
            return false;
        bool x64 = IntPtr.Size == 8;
        uint press = 1u | ((uint)ScanL << 16);
        return Marshal.SizeOf(typeof(Input)) == (x64 ? 40 : 28) &&
               Marshal.SizeOf(typeof(InputPayload)) == (x64 ? 32 : 24) &&
               Marshal.OffsetOf(typeof(Input), "Payload").ToInt32() == (x64 ? 8 : 4) &&
               Marshal.OffsetOf(typeof(InputPayload), "Mouse").ToInt32() == 0 &&
               Marshal.OffsetOf(typeof(InputPayload), "Keyboard").ToInt32() == 0 &&
               Marshal.SizeOf(typeof(MouseInput)) == (x64 ? 32 : 24) &&
               Marshal.OffsetOf(typeof(MouseInput), "Extra").ToInt32() == (x64 ? 24 : 20) &&
               Marshal.SizeOf(typeof(KeyboardInput)) == (x64 ? 24 : 16) &&
               Marshal.OffsetOf(typeof(KeyboardInput), "Flags").ToInt32() == 4 &&
               Marshal.OffsetOf(typeof(KeyboardInput), "Time").ToInt32() == 8 &&
               Marshal.OffsetOf(typeof(KeyboardInput), "Extra").ToInt32() == (x64 ? 16 : 12) &&
               ExpectedL(WmKeyDown, VirtualL, press, 7, 7) &&
               ExpectedL(WmKeyUp, VirtualL, press | 0xc0000000u, 7, 7) &&
               !ExpectedL(WmKeyDown, VirtualL + 1, press, 7, 7) &&
               !ExpectedL(WmKeyDown, VirtualL, press, 8, 7) &&
               !ExpectedL(WmKeyDown, VirtualL, press + 1u, 7, 7) &&
               !ExpectedL(WmKeyDown, VirtualL, press | 0x01000000u, 7, 7) &&
               !ExpectedL(WmKeyDown, VirtualL, press | 0x40000000u, 7, 7) &&
               !ExpectedL(WmKeyUp, VirtualL, press, 7, 7) &&
               !ExpectedL(WmSysKeyDown, VirtualL, press, 7, 7);
    }

    public static Result Run(bool selfcheckOnly)
    {
        return Run(selfcheckOnly, false);
    }

    public static Result Run(bool selfcheckOnly, bool keyOnly)
    {
        try
        {
            if (!Selfcheck() || (keyOnly && !KeyboardSelfcheck()))
                return Result.ControlProofFailed;
            if (selfcheckOnly)
                return Result.SelfcheckPassed;
            if (Thread.CurrentThread.GetApartmentState() != ApartmentState.STA)
                return Result.NotInteractive;
            return ScreenAndInput(keyOnly);
        }
        catch (Exception)
        {
            return Result.InternalError;
        }
    }
}
