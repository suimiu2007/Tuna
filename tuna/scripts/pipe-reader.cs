using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

namespace Autopilot {
    public sealed class PipeReader {
        public readonly ConcurrentQueue<string> Lines = new ConcurrentQueue<string>();
        public Task Done { get; private set; }

        public static PipeReader Start(TextReader reader) {
            var pipe = new PipeReader();
            pipe.Done = Task.Factory.StartNew(() => {
                string line;
                while ((line = reader.ReadLine()) != null) {
                    pipe.Lines.Enqueue(line);
                }
            }, TaskCreationOptions.LongRunning);
            return pipe;
        }
    }

    public sealed class ProcessTree : IDisposable {
        [StructLayout(LayoutKind.Sequential)]
        private struct BasicLimits {
            public long PerProcessUserTime, PerJobUserTime;
            public uint Flags;
            public UIntPtr MinimumWorkingSet, MaximumWorkingSet;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass, SchedulingClass;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct ExtendedLimits {
            public BasicLimits Basic;
            public ulong ReadOperations, WriteOperations, OtherOperations;
            public ulong ReadBytes, WriteBytes, OtherBytes;
            public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemory, PeakJobMemory;
        }

        [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
        private static extern IntPtr CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref ExtendedLimits limits, int size);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool CloseHandle(IntPtr handle);

        private IntPtr handle;
        private ProcessTree(IntPtr handle) { this.handle = handle; }

        public static ProcessTree TryAttach(Process process) {
            var job = CreateJobObject(IntPtr.Zero, null);
            if (job == IntPtr.Zero) return null;
            var limits = new ExtendedLimits();
            limits.Basic.Flags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            try {
                if (SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(typeof(ExtendedLimits))) &&
                    AssignProcessToJobObject(job, process.Handle)) {
                    var tree = new ProcessTree(job);
                    job = IntPtr.Zero;
                    return tree;
                }
                return null;
            } finally {
                if (job != IntPtr.Zero) CloseHandle(job);
            }
        }

        public void Dispose() {
            if (handle == IntPtr.Zero) return;
            CloseHandle(handle);
            handle = IntPtr.Zero;
        }
    }
}
