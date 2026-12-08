#!/usr/bin/env python3
"""Double-fork + setsid so the binary outlives the launching shell/session."""
import os
import sys


def main() -> int:
    if len(sys.argv) < 3:
        print("usage: detach-exec.py <logfile> <binary> [args...]", file=sys.stderr)
        return 2
    log_path = sys.argv[1]
    bin_path = sys.argv[2]
    extra = sys.argv[3:]

    pid = os.fork()
    if pid > 0:
        # Intermediate child PID; real process is the grandchild after setsid.
        print(pid)
        return 0

    os.setsid()
    pid2 = os.fork()
    if pid2 > 0:
        os._exit(0)

    sys.stdout.flush()
    sys.stderr.flush()
    logf = open(log_path, "a", buffering=1)
    os.dup2(logf.fileno(), 1)
    os.dup2(logf.fileno(), 2)
    os.execv(bin_path, [bin_path] + extra)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
