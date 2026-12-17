using System;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

public static class UrgalRenderEndpoint
{
    private static readonly Guid Enumerator = new Guid("bcde0395-e52f-467c-8e3d-c4579291692e");
    private static readonly Guid EnumeratorIid = new Guid("a95664d2-9614-4f35-a746-de8db63617e6");
    private static readonly Guid FriendlyName = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0");
    private static readonly Guid InterfaceName = new Guid("026e516e-b814-414b-83cd-856d6fef4822");
    // Shell's default-device selection COM interface (not a public SDK API).
    private static readonly Guid Policy = new Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9");
    private static readonly Guid PolicyIid = new Guid("f8679f50-850a-41cf-9c72-430f290290c8");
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
    private delegate int EnumEndpoints(IntPtr obj, int flow, uint mask, out IntPtr result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Count(IntPtr obj, out uint result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int Item(IntPtr obj, uint index, out IntPtr result);
    [UnmanagedFunctionPointer(CallingConvention.StdCall, CharSet=CharSet.Unicode)]
    private delegate int Select(IntPtr obj, [MarshalAs(UnmanagedType.LPWStr)] string id, int role);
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

    private static string Text(IntPtr store, Key key)
    {
        Value value = new Value();
        try {
            if (Bind<Read>(store, 5)(store, ref key, out value) != 0 ||
                value.Kind != 31 || value.Pointer == IntPtr.Zero) return null;
            return Marshal.PtrToStringUni(value.Pointer);
        } finally { PropVariantClear(ref value); }
    }

    private static string ApprovedCable(IntPtr device, ref uint labeled, ref uint adapterMatched, ref uint standard, ref uint multichannel)
    {
        IntPtr store = IntPtr.Zero, id = IntPtr.Zero;
        try {
            if (Bind<Store>(device, 4)(device, 0, out store) != 0 || store == IntPtr.Zero)
                return null;
            var name = Text(store, new Key { Fmt=FriendlyName, Id=14 });
            var adapter = Text(store, new Key { Fmt=InterfaceName, Id=2 });
            if (name != null && name.IndexOf("CABLE", StringComparison.OrdinalIgnoreCase) >= 0) labeled++;
            bool vendorAdapter = String.Equals(adapter, "VB-Audio Virtual Cable", StringComparison.OrdinalIgnoreCase)
                || String.Equals(adapter, "VB-Audio Point", StringComparison.OrdinalIgnoreCase);
            if (vendorAdapter) adapterMatched++;
            if (name == null || !vendorAdapter) return null;
            // The pinned INF publishes CABLE Input and CABLE In 16 Ch.
            // Windows may append its own adapter display suffix (including
            // instance numbers); only inspect the endpoint label before it.
            string label = name.Split('(')[0].Trim();
            label = Regex.Replace(label, @"^\d+\s*-\s*", "");
            label = Regex.Replace(label, @"\s+", " ");
            if (String.Equals(label, "CABLE In 16 Ch", StringComparison.OrdinalIgnoreCase)) {
                multichannel++;
                return null;
            }
            // Windows renames the standard pin, but the signed driver exposes
            // exactly two vendor render endpoints on this fresh runner.
            if (label.Length == 0 ||
                Regex.IsMatch(label, @"\b16\s*Ch", RegexOptions.IgnoreCase))
                return null;
            standard++;
            if (Bind<Id>(device, 5)(device, out id) != 0 || id == IntPtr.Zero)
                return null;
            return Marshal.PtrToStringUni(id);
        } finally {
            if (id != IntPtr.Zero) Marshal.FreeCoTaskMem(id);
            if (store != IntPtr.Zero) Marshal.Release(store);
        }
    }

    private static string CableId(IntPtr enumeration, int role)
    {
        IntPtr device = IntPtr.Zero;
        try {
            if (Bind<Endpoint>(enumeration, 4)(enumeration, 0, role, out device) != 0 ||
                device == IntPtr.Zero) return null;
            uint state;
            if (Bind<State>(device, 6)(device, out state) != 0 || state != 1)
                return null;
            uint labeled = 0, adapterMatched = 0, standard = 0, multichannel = 0;
            return ApprovedCable(device, ref labeled, ref adapterMatched, ref standard, ref multichannel);
        } finally {
            if (device != IntPtr.Zero) Marshal.Release(device);
        }
    }

    public static string SelectOneActiveCable(out string counts)
    {
        counts = "unavailable";
        int init = CoInitializeEx(IntPtr.Zero, 0);
        if (init < 0 && init != unchecked((int)0x80010106u)) return "com_unavailable";
        IntPtr enumeration = IntPtr.Zero, collection = IntPtr.Zero, policy = IntPtr.Zero;
        try {
            Guid cls = Enumerator, iid = EnumeratorIid;
            if (CoCreateInstance(ref cls, IntPtr.Zero, 1, ref iid, out enumeration) != 0 ||
                enumeration == IntPtr.Zero) return "enumerator_unavailable";
            if (Bind<EnumEndpoints>(enumeration, 3)(enumeration, 0, 0xf, out collection) != 0 ||
                collection == IntPtr.Zero) return "render_collection_unavailable";
            uint size;
            if (Bind<Count>(collection, 3)(collection, out size) != 0 || size > 64)
                return "render_count_unavailable";
            string only = null;
            uint inactive = 0, active = 0, labeled = 0, adapterMatched = 0, standard = 0, multichannel = 0;
            for (uint i=0; i<size; i++) {
                IntPtr device = IntPtr.Zero;
                try {
                    if (Bind<Item>(collection, 4)(collection, i, out device) != 0 || device == IntPtr.Zero)
                        return "render_device_unavailable";
                    uint state;
                    if (Bind<State>(device, 6)(device, out state) != 0) return "render_state_unavailable";
                    if (state == 1) active++;
                    string port = ApprovedCable(device, ref labeled, ref adapterMatched, ref standard, ref multichannel);
                    if (String.IsNullOrEmpty(port)) continue;
                    if (state != 1) { inactive++; continue; }
                    if (only != null) return "cable_ambiguous";
                    only = port;
                } finally {
                    if (device != IntPtr.Zero) Marshal.Release(device);
                }
            }
            counts = String.Format("total={0} active={1} cable_label={2} vendor_adapter={3} standard_label={4} multichannel_label={5}", size, active, labeled, adapterMatched, standard, multichannel);
            if (only == null) return inactive != 0 ? "cable_inactive" : size == 0 ? "no_render_endpoints" : "no_cable_match";
            if (adapterMatched != 2 || multichannel != 1 || standard != 1)
                return "unexpected_vendor_endpoint_pair";
            if (OnlyCableIsDefault(enumeration, only)) return "already_default";
            cls = Policy;
            iid = PolicyIid;
            if (CoCreateInstance(ref cls, IntPtr.Zero, 1, ref iid, out policy) != 0 || policy == IntPtr.Zero)
                return "selector_unavailable";
            // Called only on the one exact, active VB render device in a disposable job.
            var select = Bind<Select>(policy, 13);
            int result = select(policy, only, 0);
            if (result < 0) return "select_console_failed_" + result.ToString("x8");
            result = select(policy, only, 1);
            if (result < 0) return "select_multimedia_failed_" + result.ToString("x8");
            return "selected";
        } finally {
            if (policy != IntPtr.Zero) Marshal.Release(policy);
            if (collection != IntPtr.Zero) Marshal.Release(collection);
            if (enumeration != IntPtr.Zero) Marshal.Release(enumeration);
            if (init >= 0) CoUninitialize();
        }
    }

    private static bool OnlyCableIsDefault(IntPtr enumeration, string expected)
    {
        return String.Equals(CableId(enumeration, 0), expected, StringComparison.OrdinalIgnoreCase) &&
               String.Equals(CableId(enumeration, 1), expected, StringComparison.OrdinalIgnoreCase);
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
