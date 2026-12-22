#!/usr/bin/env python3
"""What usage apps cost while nobody looks at them.

    ./Scripts/measure-idle.py 10 Notchlet CodexBar OpenUsage

Measures every app at once for that many minutes, so all of them see the same
Mac. Start them well before: the first minutes are spent reading logs. Needs no
password and changes nothing.

An app is its own process plus every helper macOS holds it responsible for,
which is where a web view does its work. The numbers are the kernel's own
counters per process, the ones Activity Monitor shows:

    CPU       processor time over real time, 100% is one core
    Memory    the footprint, averaged over the run
    Wakeups   how often a sleeping core was woken, per second
"""
import ctypes
import subprocess
import sys
import time

SAMPLE_SECONDS = 2

libc = ctypes.CDLL(None)
FIELDS = """user system idle_wakeups interrupt_wakeups pageins wired resident footprint start exit
child_user child_system child_idle_wakeups child_interrupt_wakeups child_pageins child_elapsed""".split()


class Usage(ctypes.Structure):
    """rusage_info_v1 from <sys/resource.h>."""

    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in FIELDS]


class Timebase(ctypes.Structure):
    _fields_ = [("numerator", ctypes.c_uint32), ("denominator", ctypes.c_uint32)]


timebase = Timebase()
libc.mach_timebase_info(ctypes.byref(timebase))


def seconds(ticks):
    return ticks * timebase.numerator / timebase.denominator / 1e9


def usage(pid):
    result = Usage()
    return result if libc.proc_pid_rusage(pid, 1, ctypes.byref(result)) == 0 else None


def processes(app_pids):
    """Every running process of each app, by app."""
    running = [int(pid) for pid in subprocess.check_output(["ps", "-axo", "pid="], text=True).split()]
    owners = {pid: name for name, pid in app_pids.items()}
    found = {name: [] for name in app_pids}
    for pid in running:
        name = owners.get(libc.responsibility_get_pid_responsible_for_pid(pid))
        if name:
            found[name].append(pid)
    return found


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    minutes, names = float(sys.argv[1]), sys.argv[2:]
    app_pids = {}
    for name in names:
        pids = subprocess.run(["pgrep", "-x", name], capture_output=True, text=True).stdout.split()
        if len(pids) != 1:
            sys.exit(f"{name} should be running once, found {len(pids)}")
        app_pids[name] = int(pids[0])

    # What was already used before the run does not count.
    first = {pid: usage(pid) for pids in processes(app_pids).values() for pid in pids}
    last = {name: {} for name in names}
    footprints = {name: [] for name in names}
    start = time.monotonic()
    while (elapsed := time.monotonic() - start) < minutes * 60:
        time.sleep(SAMPLE_SECONDS)
        for name, pids in processes(app_pids).items():
            now = {pid: found for pid in pids if (found := usage(pid))}
            last[name].update(now)
            footprints[name].append(sum(found.footprint for found in now.values()))
    elapsed = time.monotonic() - start

    print(f"{elapsed / 60:.0f} minutes")
    print(f"{'App':<16}{'CPU':>9}{'Memory':>10}{'Wakeups/s':>12}{'Processes':>11}")
    for name in names:
        def used(*fields):
            # Finished helpers are counted by the process that started them.
            return sum(
                getattr(found, field) - (getattr(first[pid], field) if first.get(pid) else 0)
                for pid, found in last[name].items()
                for field in fields
            )

        cpu = seconds(used("user", "system", "child_user", "child_system")) / elapsed
        wakeups = used("interrupt_wakeups", "child_interrupt_wakeups") / elapsed
        memory = sum(footprints[name]) / len(footprints[name]) / 1e6
        print(f"{name:<16}{cpu:>8.2%}{memory:>7.0f} MB{wakeups:>12.2f}{len(last[name]):>11}")


main()
