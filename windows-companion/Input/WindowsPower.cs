using System.Runtime.InteropServices;

namespace RemoteLink.Companion.Input;

internal static class WindowsPower
{
    private static int sleepScheduled;

    public static bool TryScheduleSleep()
    {
        if (!OperatingSystem.IsWindows() || !WindowsInput.IsDefaultInputDesktop() ||
            Interlocked.CompareExchange(ref sleepScheduled, 1, 0) != 0)
            return false;

        Console.WriteLine("Power command: sleep accepted; scheduling the Windows sleep request.");
        _ = Task.Run(async () =>
        {
            try
            {
                // Give the authenticated channel time to return the acceptance acknowledgement.
                await Task.Delay(TimeSpan.FromMilliseconds(900));
                if (!WindowsInput.IsDefaultInputDesktop())
                {
                    Console.WriteLine("Power command: sleep was cancelled because Windows is no longer on the interactive desktop.");
                    return;
                }
                if (!SetSuspendState(false, false, false))
                    Console.WriteLine("Power command: Windows did not accept the sleep request.");
            }
            catch (Exception error) when (error is DllNotFoundException or EntryPointNotFoundException)
            {
                Console.WriteLine("Power command: Windows sleep API is unavailable.");
            }
            finally
            {
                Volatile.Write(ref sleepScheduled, 0);
            }
        });
        return true;
    }

    [DllImport("powrprof.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetSuspendState(
        [MarshalAs(UnmanagedType.Bool)] bool hibernate,
        [MarshalAs(UnmanagedType.Bool)] bool forceCritical,
        [MarshalAs(UnmanagedType.Bool)] bool disableWakeEvent);
}
