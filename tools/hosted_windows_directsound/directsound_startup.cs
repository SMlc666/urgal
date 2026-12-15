using System;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;

// Asset-free Win32 x86 fixture. No original, assets, endpoint IDs, playback, or output samples.
public static class UrgalDirectSoundStartup
{
    private enum Gate { Create, Priority, Primary3d, GetFormat, GetCaps, Listener }
    private static readonly Gate[] Order = { Gate.Create, Gate.Priority, Gate.Primary3d,
        Gate.GetFormat, Gate.GetCaps, Gate.Listener };
    private static readonly string[] Names = { "directsound_create", "cooperative_priority",
        "primary_3d_buffer", "primary_get_format", "primary_get_caps", "listener_query" };

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    private struct BufferDesc
    {
        public uint Size, Flags, Bytes, Reserved;
        public IntPtr Format;
        public Guid Algorithm;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 2)]
    private struct WaveFormat
    {
        public ushort Tag, Channels;
        public uint SamplesPerSecond, AverageBytes;
        public ushort BlockAlign, BitsPerSample, ExtraSize;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    private struct BufferCaps
    {
        public uint Size, Flags, Bytes, UnlockRate, CpuOverhead;
    }

    private static readonly Guid ListenerIid = new Guid("279afa84-4981-11ce-a521-0020af0be560");
    private static readonly Guid EnumeratorClsid = new Guid("bcde0395-e52f-467c-8e3d-c4579291692e");
    private static readonly Guid EnumeratorIid = new Guid("a95664d2-9614-4f35-a746-de8db63617e6");

    [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] private static extern uint GetCurrentProcessId();
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWow64Process(IntPtr process, [MarshalAs(UnmanagedType.Bool)] out bool wow);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern IntPtr CreateWindowExW(uint ex, string klass, string text, uint style,
        int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr arg);
    [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr hwnd, uint relation);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyWindow(IntPtr hwnd);
    [DllImport("dsound.dll", ExactSpelling = true)]
    private static extern int DirectSoundCreate(IntPtr guid, out IntPtr sound, IntPtr outer);
    [DllImport("ole32.dll", ExactSpelling = true)]
    private static extern int CoInitializeEx(IntPtr reserved, uint apartment);
    [DllImport("ole32.dll", ExactSpelling = true)]
    private static extern void CoUninitialize();
    [DllImport("ole32.dll", ExactSpelling = true)]
    private static extern int CoCreateInstance(ref Guid clsid, IntPtr outer, uint context, ref Guid iid, out IntPtr obj);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Query(IntPtr self, ref Guid iid, out IntPtr result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate uint Release(IntPtr self);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Priority(IntPtr self, IntPtr hwnd, uint level);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int CreateBuffer(IntPtr self, ref BufferDesc descriptor, out IntPtr result, IntPtr outer);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int GetFormat(IntPtr self, out WaveFormat format, uint capacity, IntPtr bytesWritten);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int GetCaps(IntPtr self, ref BufferCaps capabilities);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int GetDefaultEndpoint(IntPtr self, int flow, int role, out IntPtr endpoint);

    private static T Method<T>(IntPtr obj, int slot) where T : class
    {
        if (obj == IntPtr.Zero) throw new InvalidOperationException();
        IntPtr table = Marshal.ReadIntPtr(obj);
        if (table == IntPtr.Zero) throw new InvalidOperationException();
        IntPtr ptr = Marshal.ReadIntPtr(table, slot * IntPtr.Size);
        if (ptr == IntPtr.Zero) throw new InvalidOperationException();
        return (T)(object)Marshal.GetDelegateForFunctionPointer(ptr, typeof(T));
    }

    private static void ReleaseOwned(ref IntPtr obj)
    {
        IntPtr held = obj;
        obj = IntPtr.Zero;
        if (held != IntPtr.Zero) Method<Release>(held, 2)(held);
    }

    private static void ExpectObject(int hr, ref IntPtr obj)
    {
        // A non-NULL pointer returned on failure is not a verified reference.
        if (hr < 0 && obj != IntPtr.Zero)
        {
            obj = IntPtr.Zero;
            throw new InvalidOperationException();
        }
        if (hr >= 0 && obj == IntPtr.Zero) throw new InvalidOperationException();
    }

    private static BufferDesc AuthoredPrimary()
    {
        return new BufferDesc { Size = 36, Flags = 0x91, Bytes = 0, Reserved = 0,
            Format = IntPtr.Zero, Algorithm = Guid.Empty };
    }

    private sealed class NativeGates : IDisposable
    {
        private IntPtr hwnd, ds, buffer, listener;
        public NativeGates()
        {
            // Own a hidden, enabled, top-level Win32 fixture. Never Show/Activate/Focus.
            hwnd = CreateWindowExW(0, "STATIC", null, 0x80000000u, 0, 0, 640, 480,
                IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
            try
            {
                VerifyWindow();
            }
            catch
            {
                if (hwnd != IntPtr.Zero) DestroyWindow(hwnd);
                hwnd = IntPtr.Zero;
                throw;
            }
        }
        private void VerifyWindow()
        {
            uint owner;
            if (hwnd == IntPtr.Zero || GetAncestor(hwnd, 2) != hwnd || IsWindowVisible(hwnd) ||
                GetWindowThreadProcessId(hwnd, out owner) != GetCurrentThreadId() ||
                owner != GetCurrentProcessId()) throw new InvalidOperationException();
        }
        public int Call(Gate gate)
        {
            int hr;
            switch (gate)
            {
                case Gate.Create:
                    hr = DirectSoundCreate(IntPtr.Zero, out ds, IntPtr.Zero);
                    ExpectObject(hr, ref ds);
                    return hr;
                case Gate.Priority:
                    VerifyWindow();
                    return Method<Priority>(ds, 6)(ds, hwnd, 2); // DSSCL_PRIORITY
                case Gate.Primary3d:
                    BufferDesc desc = AuthoredPrimary();
                    hr = Method<CreateBuffer>(ds, 3)(ds, ref desc, out buffer, IntPtr.Zero);
                    ExpectObject(hr, ref buffer);
                    return hr;
                case Gate.GetFormat:
                    WaveFormat ignored;
                    return Method<GetFormat>(buffer, 5)(buffer, out ignored, 18, IntPtr.Zero);
                case Gate.GetCaps:
                    BufferCaps caps = new BufferCaps { Size = 20 };
                    return Method<GetCaps>(buffer, 3)(buffer, ref caps);
                case Gate.Listener:
                    Guid iid = ListenerIid;
                    hr = Method<Query>(buffer, 0)(buffer, ref iid, out listener);
                    ExpectObject(hr, ref listener);
                    return hr;
                default:
                    throw new InvalidOperationException();
            }
        }
        public void Dispose()
        {
            try { ReleaseOwned(ref listener); }
            finally
            {
                try { ReleaseOwned(ref buffer); }
                finally
                {
                    try { ReleaseOwned(ref ds); }
                    finally
                    {
                        IntPtr held = hwnd; hwnd = IntPtr.Zero;
                        if (held != IntPtr.Zero && !DestroyWindow(held)) throw new InvalidOperationException();
                    }
                }
            }
        }
    }

    private static void Require(bool pass)
    {
        if (!pass) throw new InvalidOperationException();
    }

    private static string Hex(int hr)
    {
        return "0x" + unchecked((uint)hr).ToString("X8", CultureInfo.InvariantCulture);
    }

    private static string Gates(Func<Gate, int> call, IDictionary<string, string> receipt)
    {
        for (int i = 0; i < Order.Length; i++) receipt[Names[i]] = "not_run";
        for (int i = 0; i < Order.Length; i++)
        {
            int hr = call(Order[i]);
            receipt[Names[i]] = Hex(hr);
            // Native checks every dispositive HRESULT except priority; a
            // priority failure may still cause a *later* buffer failure.
            if (hr < 0 && Order[i] != Gate.Priority) return Names[i];
        }
        return "all_probed_gates_passed";
    }

    private static void Endpoints(IDictionary<string, string> receipt)
    {
        receipt["com_init"] = receipt["endpoint_enumerator"] = receipt["default_render_console"] =
            receipt["default_render_multimedia"] = "not_run";
        int hr = CoInitializeEx(IntPtr.Zero, 2); // STA; independent of the already released DS fixture.
        receipt["com_init"] = Hex(hr);
        if (hr < 0) return;
        IntPtr enumerator = IntPtr.Zero;
        try
        {
            Guid clsid = EnumeratorClsid, iid = EnumeratorIid;
            hr = CoCreateInstance(ref clsid, IntPtr.Zero, 1, ref iid, out enumerator);
            receipt["endpoint_enumerator"] = Hex(hr);
            ExpectObject(hr, ref enumerator);
            if (hr < 0) return;
            for (int role = 0; role < 2; role++) // eConsole=0 / eMultimedia=1
            {
                IntPtr endpoint = IntPtr.Zero;
                try
                {
                    hr = Method<GetDefaultEndpoint>(enumerator, 4)(enumerator, 0, role, out endpoint);
                    receipt[role == 0 ? "default_render_console" : "default_render_multimedia"] = Hex(hr);
                    ExpectObject(hr, ref endpoint);
                }
                finally { ReleaseOwned(ref endpoint); }
            }
        }
        finally
        {
            try { ReleaseOwned(ref enumerator); }
            finally { CoUninitialize(); }
        }
    }

    public static bool SelfCheck()
    {
        try
        {
            BufferDesc desc = AuthoredPrimary();
            Require(desc.Size == 36 && desc.Flags == 0x91 && desc.Bytes == 0 && desc.Reserved == 0 &&
                desc.Format == IntPtr.Zero && desc.Algorithm == Guid.Empty);
            Require(Marshal.SizeOf(typeof(BufferDesc)) == 36 && Marshal.SizeOf(typeof(WaveFormat)) == 18 &&
                Marshal.SizeOf(typeof(BufferCaps)) == 20);
            Require(Marshal.OffsetOf(typeof(BufferDesc), "Format").ToInt32() == 16 &&
                Marshal.OffsetOf(typeof(BufferDesc), "Algorithm").ToInt32() == 20);
            int bad = unchecked((int)0x88780078u);
            Require(Hex(bad) == "0x88780078");
            for (int fail = -1; fail < Order.Length; fail++)
            {
                int found = fail, calls = 0;
                var fake = new Dictionary<string, string>();
                string result = Gates(delegate(Gate gate)
                {
                    Require(calls < Order.Length && gate == Order[calls]);
                    return calls++ == found ? bad : 1; // also verifies SUCCEEDED(S_FALSE)
                }, fake);
                bool stops = fail >= 0 && Order[fail] != Gate.Priority;
                Require(result == (stops ? Names[fail] : "all_probed_gates_passed"));
                Require(calls == (stops ? fail+1 : Order.Length));
                for (int i = 0; i < Order.Length; i++)
                    Require(fake[Names[i]] == (i == fail ? Hex(bad) : i < calls ? Hex(1) : "not_run"));
            }
            return true;
        }
        catch { return false; }
    }

    public static string Execute()
    {
        var receipt = new SortedDictionary<string, string>(StringComparer.Ordinal);
        bool wow;
        Require(IntPtr.Size == 4 && IsWow64Process(GetCurrentProcess(), out wow) && wow && SelfCheck());
        using (var api = new NativeGates())
            receipt["first_checked_failure"] = Gates(api.Call, receipt);
        Endpoints(receipt);
        var fields = new List<string>();
        foreach (var pair in receipt) fields.Add(pair.Key + "=" + pair.Value);
        return String.Join(" ", fields.ToArray());
    }
}
