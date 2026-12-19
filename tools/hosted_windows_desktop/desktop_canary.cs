using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

// No assets, arbitrary targets, display switches, or emitted screen contents.
public static class UrgalDesktopCanary
{
    private const string ChildTitle = "Urgal WGC child ";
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
    private static readonly int[] AfterSecond = { 0x3a62ad, 0xad7b26, 0x429974, 0xb33f63 };

    public enum Result {
        SelfcheckPassed, Verified, NotInteractive, WindowUnverified, BaselineUnverified,
        InputGuardRejected, InputInjectionFailed, InputUnreceived, AfterUnverified,
        ControlProofFailed, InternalError, CaptureUnavailable, CaptureClockUnverified,
        ChildCaptureOwnershipLost, ChildCaptureReadRefused,
        // Increasing progress through an otherwise readable post-key sample.
        ChildCaptureNoFrame, ChildCapturePaintUnverified,
        ChildCaptureSourceStale, ChildCaptureReadOrderUnverified, ChildCaptureFixedCropsUnverified
    }

    private enum Marker { Unverified, Before, After, AfterSecond }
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
    [DllImport("kernel32.dll")] private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll")] private static extern bool GetProcessTimes(
        IntPtr process, out long creation, out long exit, out long kernel, out long user);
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
        private readonly bool clockWitness, captioned;
        private bool secondPaint;
        public long Release;
        public bool Armed, Unexpected;
        public int Downs, Ups;
        public Fixture(Point location, int inputToken, bool keyboard, bool wgc, string title = null)
        {
            token = inputToken;
            keyOnly = keyboard;
            clockWitness = wgc;
            AutoScaleMode = AutoScaleMode.None;
            captioned = title != null;
            FormBorderStyle = captioned ? FormBorderStyle.FixedSingle : FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            ShowInTaskbar = false;
            Text = title ?? "Urgal synthetic desktop canary";
            ClientSize = new Size(CanvasWidth, CanvasHeight);
            Location = location;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.UserPaint, true);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            int[] palette = secondPaint ? AfterSecond : Ups == 1 ? After : Before;
            if (captioned)
            {
                e.Graphics.Clear(Color.FromArgb(16, 16, 16));
                // Independent fixture coordinates; the shifted +1 column stays dark.
                using (var score = new SolidBrush(Color.FromArgb(unchecked((int)0xff000000) | palette[0])))
                    e.Graphics.FillRectangle(score, 97, 360, 38, 20);
                using (var staff = new SolidBrush(Color.FromArgb(unchecked((int)0xff000000) | palette[1])))
                    e.Graphics.FillRectangle(staff, 190, 345, 118, 82);
            }
            for (int i = 0; i < palette.Length; ++i)
            {
                using (SolidBrush fill = new SolidBrush(Color.FromArgb(unchecked((int)0xff000000) | palette[i])))
                    if (captioned) e.Graphics.FillRectangle(fill, Probes[i].X - 1, Probes[i].Y - 1, 3, 3);
                    else e.Graphics.FillRectangle(fill, i % 2 * X, i / 2 * Y, X, Y);
            }
        }

        public long AdvanceWgcPaint()
        {
            long commit = Now100ns();
            secondPaint = true;
            Invalidate();
            return commit;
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
                    if (clockWitness)
                        Release = Now100ns();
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

    private static bool Interactive(uint gui = 0)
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
                   a.Length != 0 && String.Equals(a.ToString(), b.ToString(), StringComparison.Ordinal) &&
                   (gui == 0 || (DesktopName(GetThreadDesktop(gui), UoiName, b, 256, out needed) &&
                                String.Equals(a.ToString(), b.ToString(), StringComparison.Ordinal)));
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
               PaintMatches(reads, After) ? Marker.After :
               PaintMatches(reads, AfterSecond) ? Marker.AfterSecond : Marker.Unverified;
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

    // Fixed-function bridge for the fixture or its single generated sibling launch.
    private sealed class WgcReader : IDisposable
    {
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate IntPtr OpenCapture(IntPtr window);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl, CharSet = CharSet.Unicode)]
        private delegate IntPtr OpenChild(IntPtr process, long born, IntPtr window, uint gui,
                                          [MarshalAs(UnmanagedType.LPWStr)] string title);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate int OwnedChild(IntPtr capture);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate int ReadCapture(IntPtr capture, out long source100ns, out long readQpc,
                                         [Out] int[] colors, UIntPtr count);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate int ReadPinned(IntPtr capture, out long source100ns, out long readQpc);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate void CloseCapture(IntPtr capture);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern IntPtr LoadLibraryExW(string fullPath, IntPtr file, uint flags);
        [DllImport("kernel32.dll", CharSet = CharSet.Ansi, ExactSpelling = true)]
        private static extern IntPtr GetProcAddress(IntPtr module, string name);
        [DllImport("kernel32.dll")] private static extern bool FreeLibrary(IntPtr module);

        private IntPtr library, handle;
        private ReadCapture read;
        private CloseCapture close;
        private OwnedChild childOwned;

        private Delegate Export(string name, Type type)
        {
            IntPtr address = GetProcAddress(library, name);
            if (address == IntPtr.Zero)
                throw new InvalidOperationException();
            return Marshal.GetDelegateForFunctionPointer(address, type);
        }

        public static WgcReader Open(string path, IntPtr hwnd, IntPtr process = default(IntPtr),
                                     long born = 0, uint gui = 0, string title = null)
        {
            var capture = new WgcReader();
            try
            {
                // Use the uniquely built helper and restrict dependency search.
                capture.library = LoadLibraryExW(System.IO.Path.GetFullPath(path), IntPtr.Zero, 0x900);
                if (capture.library != IntPtr.Zero)
                {
                    capture.read = (ReadCapture)capture.Export("UrgalWgcRead", typeof(ReadCapture));
                    capture.close = (CloseCapture)capture.Export("UrgalWgcClose", typeof(CloseCapture));
                    if (process == IntPtr.Zero)
                        capture.handle = ((OpenCapture)capture.Export("UrgalWgcOpen", typeof(OpenCapture)))(hwnd);
                    else
                    {
                        capture.childOwned = (OwnedChild)capture.Export("UrgalWgcChildOwned", typeof(OwnedChild));
                        capture.handle = ((OpenChild)capture.Export("UrgalWgcOpenChild", typeof(OpenChild)))(
                            process, born, hwnd, gui, title);
                    }
                    if (capture.handle != IntPtr.Zero)
                        return capture;
                }
            }
            catch (Exception) { /* Return a bounded status, not native state. */ }
            capture.Dispose();
            return null;
        }

        public bool RefusesGeneratedAsStock(IntPtr hwnd, IntPtr process, long born, uint gui, string title)
        {
            var stockOpen = (OpenChild)Export("UrgalWgcOpenPinnedSr01", typeof(OpenChild));
            var stockRead = (ReadPinned)Export("UrgalWgcReadPinnedSr01", typeof(ReadPinned));
            IntPtr wrong = stockOpen(process, born, hwnd, gui, title);
            if (wrong != IntPtr.Zero)
            {
                close(wrong);
                return false;
            }
            long source, readDone;
            return stockRead(handle, out source, out readDone) == -1;
        }

        public bool ChildOwned(uint gui)
        {
            return childOwned != null && Interactive(gui) && childOwned(handle) == 1;
        }

        public int Read(out WgcFrame frame)
        {
            frame = new WgcFrame();
            int n = Probes.Length * 9;
            var colors = new int[childOwned == null ? n : n * 2];
            long source, readQpc;
            int result = read(handle, out source, out readQpc, colors, new UIntPtr((uint)colors.Length));
            if (result > 0)
            {
                if ((result & ~6) != 1 || (childOwned == null && result != 1)) return -1;
                var patch = colors;
                if (childOwned != null)
                {
                    patch = new int[n];
                    Array.Copy(colors, patch, n);
                }
                frame = new WgcFrame(source, Qpc100ns(readQpc, Stopwatch.Frequency), Classify(patch));
                if (childOwned != null)
                {
                    Array.Copy(colors, n, patch, 0, n);
                    frame.Shifted = Classify(patch);
                    frame.FixedCropsVerified = result == 7; // both rectangles match and both +1 shifts fail
                }
                return 1;
            }
            return result;
        }

        public void Dispose()
        {
            if (handle != IntPtr.Zero)
            {
                close(handle);
                handle = IntPtr.Zero;
            }
            if (library != IntPtr.Zero)
            {
                FreeLibrary(library);
                library = IntPtr.Zero;
            }
        }
    }

    private struct WgcFrame
    {
        public readonly long Source, ReadCompleted;
        public readonly Marker Paint;
        public Marker Shifted;
        public bool FixedCropsVerified;
        public WgcFrame(long source, long read, Marker paint)
        {
            Source = source;
            ReadCompleted = read;
            Paint = paint;
            Shifted = Marker.Unverified;
            FixedCropsVerified = false;
        }
    }

    // WGC SystemRelativeTime is QPC time expressed in 100 ns TimeSpan units.
    // Keep the sample source and the independent native read-complete QPC separate.
    private static long Qpc100ns(long ticks, long frequency)
    {
        if (ticks <= 0 || frequency <= 0)
            return 0;
        decimal units = (decimal)ticks * 10000000m / frequency;
        return units > Int64.MaxValue ? 0 : (long)units;
    }

    private static long Now100ns()
    {
        return Qpc100ns(Stopwatch.GetTimestamp(), Stopwatch.Frequency);
    }

    // Keep one extra 100 ns unit clear of either endpoint's quantization.
    private static bool Later(long next, long previous)
    {
        return previous >= 0 && next > previous && next - previous >= 2;
    }

    private static Result CheckCaptureSample(WgcFrame frame, Marker expected, long after)
    {
        if (frame.Paint != expected) return Result.ChildCapturePaintUnverified;
        if (!Later(frame.Source, after)) return Result.ChildCaptureSourceStale;
        if (!Later(frame.ReadCompleted, frame.Source)) return Result.ChildCaptureReadOrderUnverified;
        return Result.Verified;
    }

    private static bool Fresh(WgcFrame frame, Marker expected, long after)
    {
        return CheckCaptureSample(frame, expected, after) == Result.Verified;
    }

    private static bool WgcOrder(WgcFrame before, long submit, long release, WgcFrame first,
                                 long secondPaint, WgcFrame second)
    {
        return Fresh(before, Marker.Before, 0) && Later(submit, before.ReadCompleted) &&
               Later(release, submit) && Fresh(first, Marker.After, release) &&
               Later(secondPaint, first.ReadCompleted) && Fresh(second, Marker.AfterSecond, secondPaint);
    }

    private static bool WgcPattern(WgcReader capture, Fixture form, IntPtr hwnd, uint owner,
                                   Rectangle placement, Marker expected, long after, out WgcFrame frame)
    {
        var limit = Stopwatch.StartNew();
        while (limit.ElapsedMilliseconds < 1600)
        {
            Application.DoEvents();
            if (form.IsDisposed || form.Unexpected || !Guard(form, hwnd, owner, placement, true))
                break;
            int status = capture.Read(out frame);
            if (status < 0 || !Guard(form, hwnd, owner, placement, true))
                break;
            if (status == 1 && Fresh(frame, expected, after))
                return true;
            Thread.Sleep(10);
        }
        frame = new WgcFrame();
        return false;
    }

    private static bool WgcSelfcheck()
    {
        var before = new WgcFrame(20, 24, Marker.Before);
        var first = new WgcFrame(40, 44, Marker.After);
        var second = new WgcFrame(60, 64, Marker.AfterSecond);
        return Qpc100ns(5, 3) == 16666666 && Qpc100ns(0, 3) == 0 && Qpc100ns(5, 0) == 0 &&
            Qpc100ns(Int64.MaxValue, 1) == 0 && Classify(Expand(AfterSecond)) == Marker.AfterSecond &&
            CheckCaptureSample(first, Marker.After, 32) == Result.Verified &&
            CheckCaptureSample(before, Marker.After, 32) == Result.ChildCapturePaintUnverified &&
            CheckCaptureSample(first, Marker.After, 39) == Result.ChildCaptureSourceStale &&
            CheckCaptureSample(new WgcFrame(40, 41, Marker.After), Marker.After, 32) ==
                Result.ChildCaptureReadOrderUnverified &&
            WgcOrder(before, 28, 32, first, 52, second) &&
            !WgcOrder(before, 24, 32, first, 52, second) &&
            !WgcOrder(before, 28, 0, first, 52, second) &&
            !WgcOrder(before, 28, 32, new WgcFrame(0, 44, Marker.After), 52, second) &&
            !WgcOrder(before, 28, 32, new WgcFrame(31, 44, Marker.After), 52, second) &&
            !WgcOrder(before, 28, 32, new WgcFrame(33, 44, Marker.After), 52, second) &&
            !WgcOrder(before, 28, 32, new WgcFrame(40, 39, Marker.After), 52, second) &&
            !WgcOrder(before, 28, 32, first, 52, new WgcFrame(40, 64, Marker.AfterSecond)) &&
            !WgcOrder(before, 28, 32, first, 52, new WgcFrame(60, 64, Marker.After));
    }

    private static Result WgcAfter(Fixture form, IntPtr hwnd, uint owner, Rectangle placement,
                                   WgcReader capture, WgcFrame baseline, long submit)
    {
        WgcFrame after1, after2;
        long release = form.Release;
        if (!WgcPattern(capture, form, hwnd, owner, placement, Marker.After, release, out after1))
            return Result.CaptureClockUnverified;
        // Require a different paint after the first observed capture instead of
        // counting the same after-colored frame twice.
        long secondPaint = form.AdvanceWgcPaint();
        if (!WgcPattern(capture, form, hwnd, owner, placement, Marker.AfterSecond, secondPaint, out after2) ||
            !WgcOrder(baseline, submit, release, after1, secondPaint, after2))
            return Result.CaptureClockUnverified;

        // Reject an actual old source stamp even if the age at read completion
        // and the purported content look like a fresh frame. Also exercise a
        // wrong client extent against the live owned HWND guard, without reading it.
        if (WgcOrder(baseline, submit, release, after1, secondPaint,
                     new WgcFrame(after1.Source, after2.ReadCompleted, Marker.AfterSecond)) ||
            Guard(form, hwnd, owner, new Rectangle(placement.X, placement.Y, CanvasWidth + 1,
                                                   CanvasHeight), true))
            return Result.ControlProofFailed;
        return Result.Verified;
    }

    private static Result ScreenAndInput(bool keyOnly, string wgcPath)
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
            using (var form = new Fixture(placement.Location, token, keyOnly, wgcPath != null))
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
                if (wgcPath == null)
                    return CheckGeneratedForm(form, hwnd, owner, placement, keyOnly, token, null);
                using (var capture = WgcReader.Open(wgcPath, hwnd))
                {
                    return capture == null ? Result.CaptureUnavailable :
                        CheckGeneratedForm(form, hwnd, owner, placement, true, token, capture);
                }
            }
        }
        finally { SetThreadDpiAwarenessContext(previousDpi); }
    }

    private static Result CheckGeneratedForm(Fixture form, IntPtr hwnd, uint owner, Rectangle placement,
                                             bool keyOnly, int token, WgcReader capture)
    {
        Marker baseline1 = Marker.Unverified, baseline2 = Marker.Unverified;
        WgcFrame baseline = new WgcFrame();
        if (capture == null)
        {
            baseline1 = Pattern(form, hwnd, owner, placement, Marker.Before);
            Thread.Sleep(35);
            baseline2 = Pattern(form, hwnd, owner, placement, Marker.Before);
            if (baseline1 != Marker.Before || baseline2 != Marker.Before)
                return Result.BaselineUnverified;
            if (Verify(baseline1, baseline2, form.Downs, form.Ups, form.Unexpected, Marker.After, Marker.After)
                != Proof.InputMissing)
                return Result.ControlProofFailed;
        }
        else if (!WgcPattern(capture, form, hwnd, owner, placement, Marker.Before, 0, out baseline))
            return Result.CaptureClockUnverified;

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
        long submit = capture != null ? Now100ns() : 0;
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
        if (capture != null)
            return WgcAfter(form, hwnd, owner, placement, capture, baseline, submit);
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
            return ScreenAndInput(keyOnly, null);
        }
        catch (Exception)
        {
            return Result.InternalError;
        }
    }
    [STAThread]
    public static int Main(string[] args)
    {
        if (!Interactive()) return 2;
        IntPtr previous = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (previous == IntPtr.Zero) return 2;
        try
        {
            if (args.Length == 1 && args[0] == "--coordinate")
            {
                Console.WriteLine(ChildTest());
                return 0; // Wrapper maps only the fixed enum to a successful run.
            }
            Guid nonce;
            int token;
            if (args.Length != 2 || !Guid.TryParseExact(args[0], "N", out nonce) ||
                !Int32.TryParse(args[1], NumberStyles.None, CultureInfo.InvariantCulture, out token) || token <= 0)
                return 2;
            Screen primary = Screen.PrimaryScreen;
            if (primary == null) return 2;
            Rectangle area = primary.WorkingArea;
            if (area.Width < CanvasWidth + 128 || area.Height < CanvasHeight + 128) return 2;
            var point = new Point(area.Left + (area.Width - CanvasWidth) / 2,
                                  area.Top + (area.Height - CanvasHeight) / 2);
            using (var form = new Fixture(point, token, true, true, ChildTitle + nonce.ToString("N")))
            {
                form.Show(); // No forced focus, desktop or elevation.
                form.Armed = true;
                var timer = Stopwatch.StartNew();
                bool reported = false;
                while (!form.IsDisposed && !form.Unexpected && timer.ElapsedMilliseconds < 12000)
                {
                    Application.DoEvents();
                    if (!reported && !form.Unexpected && form.Downs == 1 && form.Ups == 1)
                    {
                        long release = form.Release;
                        Console.WriteLine(release.ToString(CultureInfo.InvariantCulture));
                        reported = true;
                    }
                    Thread.Sleep(5);
                }
                return 2; // Only the coordinator can issue a passing result.
            }
        }
        catch (Exception) { return 2; }
        finally { SetThreadDpiAwarenessContext(previous); }
    }

    private static Result ChildTest()
    {
        if (RunWgc(true, null) != Result.SelfcheckPassed || !Stopwatch.IsHighResolution)
            return Result.ControlProofFailed;
        string executable = typeof(UrgalDesktopCanary).Assembly.Location;
        string library = Path.Combine(Path.GetDirectoryName(executable), "urgal_wgc_canary.dll");
        string nonce = Guid.NewGuid().ToString("N");
        int token = Math.Max(1, Guid.NewGuid().GetHashCode() & 0x7fffffff);
        using (Process child = Process.Start(new ProcessStartInfo(executable,
            nonce + " " + token.ToString(CultureInfo.InvariantCulture)) {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true }))
        {
            try { return ChildProof(child, library, token, ChildTitle + nonce); }
            finally
            {
                if (!child.HasExited) child.Kill();
                child.WaitForExit(1000);
            }
        }
    }

    private static Result ChildProof(Process child, string library, int token, string title)
    {
        long born, exit, kernel, user;
        if (!GetProcessTimes(child.Handle, out born, out exit, out kernel, out user) || born <= 0)
            return Result.WindowUnverified;
        // Match the passive observer's least-access, non-inheritable capture handle.
        IntPtr process = OpenProcess(0x00101000u, false, (uint)child.Id); // QUERY_LIMITED_INFORMATION | SYNCHRONIZE
        if (process == IntPtr.Zero) return Result.WindowUnverified;
        try { return ChildProofHeld(child, process, born, library, token, title); }
        finally { CloseHandle(process); }
    }

    private static Result ChildProofHeld(Process child, IntPtr process, long born,
                                         string library, int token, string title)
    {
        IntPtr hwnd = IntPtr.Zero;
        uint gui = 0;
        var startup = Stopwatch.StartNew();
        while (!child.HasExited && startup.ElapsedMilliseconds < 3000)
        {
            uint owner;
            hwnd = GetForegroundWindow();
            gui = GetWindowThreadProcessId(hwnd, out owner);
            if (gui != 0 && owner == (uint)child.Id) break;
            gui = 0;
            Thread.Sleep(20);
        }
        if (gui == 0 || !Interactive(gui)) return Result.WindowUnverified;
        string other = title.Substring(0, title.Length - 1) + (title.EndsWith("a", StringComparison.Ordinal) ? "b" : "a");
        using (var wrong = WgcReader.Open(library, hwnd, process, born, gui, other))
            if (wrong != null) return Result.ControlProofFailed;
        using (var capture = WgcReader.Open(library, hwnd, process, born, gui, title))
        {
            if (capture == null) return Result.CaptureUnavailable;
            if (!capture.RefusesGeneratedAsStock(hwnd, process, born, gui, title)) return Result.ControlProofFailed;
            WgcFrame baseline, after;
            if (ChildFrame(capture, gui, Marker.Before, 0, out baseline) != Result.Verified)
                return Result.BaselineUnverified;
            if (!LReady() || !capture.ChildOwned(gui)) return Result.InputGuardRejected;
            var pair = new[] { Keyboard(false, token), Keyboard(true, token) };
            int size = Marshal.SizeOf(typeof(Input));
            long submit = Now100ns();
            uint sent = SendInput(2, pair, size);
            if (sent != 2)
            {
                if (sent == 1 && capture.ChildOwned(gui)) SendInput(1, new[] { pair[1] }, size);
                return Result.InputInjectionFailed;
            }
            // This is the child's accepted key-up timestamp, not the pipe receipt time.
            var line = child.StandardOutput.ReadLineAsync();
            long release;
            if (!line.Wait(1200) ||
                !Int64.TryParse(line.Result, NumberStyles.None, CultureInfo.InvariantCulture, out release) ||
                !Later(release, submit) || !Later(submit, baseline.ReadCompleted))
                return Result.InputUnreceived;
            Result afterStatus = ChildFrame(capture, gui, Marker.After, release, out after);
            if (afterStatus != Result.Verified) return afterStatus;
            if (baseline.Shifted != Marker.Unverified || after.Shifted != Marker.Unverified ||
                Fresh(new WgcFrame(baseline.Source, after.ReadCompleted, Marker.After), Marker.After, release))
                return Result.ControlProofFailed;
            return Result.Verified;
        }
    }

    private static Result ChildFrame(WgcReader capture, uint gui, Marker expected, long after, out WgcFrame frame)
    {
        frame = new WgcFrame();
        Result progress = Result.ChildCaptureNoFrame;
        var limit = Stopwatch.StartNew();
        while (limit.ElapsedMilliseconds < 1800)
        {
            if (!capture.ChildOwned(gui)) return Result.ChildCaptureOwnershipLost;
            int code = capture.Read(out frame);
            if (!capture.ChildOwned(gui)) return Result.ChildCaptureOwnershipLost;
            if (code < 0) return Result.ChildCaptureReadRefused;
            if (code == 1)
            {
                Result sample = CheckCaptureSample(frame, expected, after);
                if (sample == Result.Verified)
                {
                    if (frame.FixedCropsVerified) return sample;
                    sample = Result.ChildCaptureFixedCropsUnverified;
                }
                // Keep the furthest observed qualification, not the last empty read.
                if ((int)sample > (int)progress) progress = sample;
            }
            Thread.Sleep(8);
        }
        return progress;
    }

    public static Result RunWgc(bool selfcheckOnly, string library)
    {
        try
        {
            if (!KeyboardSelfcheck() || !Selfcheck() || !WgcSelfcheck())
                return Result.ControlProofFailed;
            if (selfcheckOnly)
                return Result.SelfcheckPassed;
            if (!Stopwatch.IsHighResolution || Thread.CurrentThread.GetApartmentState() != ApartmentState.STA ||
                String.IsNullOrEmpty(library))
                return Result.CaptureUnavailable;
            return ScreenAndInput(true, library);
        }
        catch (Exception)
        {
            return Result.InternalError;
        }
    }

}
