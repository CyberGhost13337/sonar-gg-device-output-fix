using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace SonarOutputSettings
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class AudioDeviceEnumerator { }
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioDeviceEnumerator
    {
        void EnumAudioEndpoints(int flow, uint mask, out IntPtr collection);
        void GetDefaultAudioEndpoint(int flow, int role, out IAudioDevice device);
        void GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IAudioDevice device);
        void RegisterEndpointNotificationCallback(IntPtr callback);
        void UnregisterEndpointNotificationCallback(IntPtr callback);
    }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioDevice
    {
        void Activate(ref Guid iid, uint context, IntPtr activation, [MarshalAs(UnmanagedType.IUnknown)] out object instance);
        void OpenPropertyStore(int access, out IntPtr store);
        void GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        void GetState(out uint state);
    }
    [ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")]
    internal class AudioPolicyConfigClient { }

    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioDefaultPolicy
    {
        // Only SetDefaultEndpoint is called. Keep the preceding COM slots in order.
        void GetMixFormat();
        void GetDeviceFormat();
        void ResetDeviceFormat();
        void SetDeviceFormat();
        void GetProcessingPeriod();
        void SetProcessingPeriod();
        void GetShareMode();
        void SetShareMode();
        void GetPropertyValue();
        void SetPropertyValue();
        void SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string endpointId, int role);
    }

    public static class WindowsPlaybackDefault
    {
        internal const int Multimedia = 1;

        public static string Get(int role)
        {
            var enumerator = (IAudioDeviceEnumerator)new AudioDeviceEnumerator();
            IAudioDevice device = null;
            try
            {
                enumerator.GetDefaultAudioEndpoint(0, role, out device);
                string endpointId;
                device.GetId(out endpointId);
                return endpointId;
            }
            finally
            {
                if (device != null) Marshal.ReleaseComObject(device);
                Marshal.ReleaseComObject(enumerator);
            }
        }

        public static void SetMultimedia(string endpointId)
        {
            var policy = (IAudioDefaultPolicy)new AudioPolicyConfigClient();
            try { policy.SetDefaultEndpoint(endpointId, Multimedia); }
            finally { Marshal.ReleaseComObject(policy); }
        }
    }

    public static class SonarApi
    {
        [DllImport("iphlpapi.dll", SetLastError = true)]
        private static extern uint GetExtendedTcpTable(IntPtr table, ref int size, bool order, int family, int tableClass, uint reserved);

        public static string Discover()
        {
            var ids = new HashSet<int>();
            foreach (var process in Process.GetProcessesByName("SteelSeriesSonar"))
            {
                using (process) ids.Add(process.Id);
            }
            if (ids.Count == 0) throw new InvalidOperationException("SteelSeries Sonar is not running.");
            int size = 0;
            GetExtendedTcpTable(IntPtr.Zero, ref size, false, 2, 3, 0);
            IntPtr table = Marshal.AllocHGlobal(size);
            try
            {
                uint result = GetExtendedTcpTable(table, ref size, false, 2, 3, 0);
                if (result != 0) throw new InvalidOperationException("Cannot read TCP listeners: " + result);
                int count = Marshal.ReadInt32(table);
                for (int i = 0; i < count; i++)
                {
                    IntPtr row = IntPtr.Add(table, 4 + i * 24);
                    if (ids.Contains(Marshal.ReadInt32(row, 20)) && Marshal.ReadInt32(row, 4) == 0x0100007f)
                    {
                        int port = (Marshal.ReadByte(row, 8) << 8) | Marshal.ReadByte(row, 9);
                        return "http://127.0.0.1:" + port;
                    }
                }
            }
            finally { Marshal.FreeHGlobal(table); }
            throw new InvalidOperationException("Sonar has no loopback API listener.");
        }
    }
}
