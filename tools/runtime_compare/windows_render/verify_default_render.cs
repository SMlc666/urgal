using System;
using System.Runtime.InteropServices;

public static class UrgalRenderEndpoint
{
    private static readonly Guid Enumerator = new Guid("bcde0395-e52f-467c-8e3d-c4579291692e");
    private static readonly Guid EnumeratorIid = new Guid("a95664d2-9614-4f35-a746-de8db63617e6");
    private static readonly Guid FriendlyName = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0");
    [StructLayout(LayoutKind.Sequential)]
    private struct Key { public Guid Fmt; public uint Id; }
    [StructLayout(LayoutKind.Explicit, Size=24)]
    private struct Value {
        [FieldOffset(0)] public ushort Kind;
        [FieldOffset(8)] public IntPtr Pointer;
    }

    [DllImport("ole32.dll")] private static extern int CoInitializeEx(IntPtr ignored, uint model);
    [DllImport("ole32.dll")] private static extern void CoUninitialize();
    [DllImport("ole32.dll")] private static extern int CoCreateInstance(ref Guid clsid, IntPtr outer,
        uint context, ref Guid id, out IntPtr result);
    [DllImport("ole32.dll")] private static extern int PropVariantClear(ref Value v);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Endpoint(IntPtr obj, int flow, int role, out IntPtr result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Id(IntPtr obj, out IntPtr result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int State(IntPtr obj, out uint result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Store(IntPtr obj, uint access, out IntPtr result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Read(IntPtr obj, ref Key key, out Value result);

    private static T Bind<T>(IntPtr obj, int method) where T : class
    {
        return (T)(object)Marshal.GetDelegateForFunctionPointer(
            Marshal.ReadIntPtr(Marshal.ReadIntPtr(obj), method * IntPtr.Size), typeof(T));
    }

    private static string CableId(IntPtr enumeration, int role)
    {
        IntPtr device = IntPtr.Zero, store = IntPtr.Zero, id = IntPtr.Zero;
        Value value = new Value();
        try {
            if (Bind<Endpoint>(enumeration, 4)(enumeration, 0, role, out device) != 0 || device == IntPtr.Zero)
                return null;
            uint state;
            if (Bind<State>(device, 6)(device, out state) != 0 || state != 1)
                return null;
            if (Bind<Store>(device, 4)(device, 0, out store) != 0 || store == IntPtr.Zero)
                return null;
            Key key = new Key { Fmt=FriendlyName, Id=14 };
            if (Bind<Read>(store, 5)(store, ref key, out value) != 0 || value.Kind != 31 ||
                value.Pointer == IntPtr.Zero) return null;
            string name = Marshal.PtrToStringUni(value.Pointer);
            if (name == null || !name.StartsWith("CABLE Input", StringComparison.OrdinalIgnoreCase) ||
                name.IndexOf("VB-Audio", StringComparison.OrdinalIgnoreCase) < 0) return null;
            if (Bind<Id>(device, 5)(device, out id) != 0 || id == IntPtr.Zero)
                return null;
            return Marshal.PtrToStringUni(id);
        } finally {
            if (id != IntPtr.Zero) Marshal.FreeCoTaskMem(id);
            PropVariantClear(ref value);
            if (store != IntPtr.Zero) Marshal.Release(store);
            if (device != IntPtr.Zero) Marshal.Release(device);
        }
    }

    public static bool BothDefaultRolesAreCable()
    {
        int init = CoInitializeEx(IntPtr.Zero, 0);
        if (init < 0 && init != unchecked((int)0x80010106u)) return false;
        IntPtr enumeration = IntPtr.Zero;
        try {
            Guid cls = Enumerator, iid = EnumeratorIid;
            if (CoCreateInstance(ref cls, IntPtr.Zero, 1, ref iid, out enumeration) != 0 ||
                enumeration == IntPtr.Zero) return false;
            string console = CableId(enumeration, 0);
            string multimedia = CableId(enumeration, 1);
            return !String.IsNullOrEmpty(console) &&
                String.Equals(console, multimedia, StringComparison.OrdinalIgnoreCase);
        } finally {
            if (enumeration != IntPtr.Zero) Marshal.Release(enumeration);
            if (init >= 0) CoUninitialize();
        }
    }
}
