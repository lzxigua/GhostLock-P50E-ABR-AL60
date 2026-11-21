"""Disable the KernelSU throne tracker.

Why: on this 5.4 tree the tracker kthread ends up permanently blocked in
D state on throne_tracker_mutex (observed: pid 11117, stack
__switch_to -> throne_tracker_thread+0x40 -> ret_from_fork).  The mutex
owner is gone, i.e. the lock leaked.  A likely source is update_uid()
(throne_tracker.c:246-249) which does a bare `return;` when
/data/system/packages.list cannot be opened - without releasing the lock.

The tracker only exists to auto-crown the manager; on this device the
manager is crowned manually with CHANGE_MANAGER_UID (mkappid), so the
whole mechanism can be disabled without losing functionality.

The patch keeps the rest of the function reachable at compile time (so no
unused-function warnings and no dead references) and simply returns at the
very beginning.
"""

import io
import sys

path = sys.argv[1]
s = io.open(path, encoding="utf-8", errors="surrogateescape").read()

MARK = "ksu_patch: throne tracker disabled"
if MARK in s:
    print("already patched")
    sys.exit(0)

anchor = "void track_throne(bool prune_only)\n{\n"
if s.count(anchor) != 1:
    print("ANCHOR FAIL count=%d" % s.count(anchor))
    sys.exit(1)

inject = (
    "\t/* %s.\n"
    "\t * The tracker kthread deadlocks on throne_tracker_mutex and the\n"
    "\t * manager is crowned manually via CHANGE_MANAGER_UID, so skip it. */\n"
    "\t(void)prune_only;\n"
    "\treturn;\n"
) % MARK

s = s.replace(anchor, anchor + inject, 1)
io.open(path, "w", encoding="utf-8", errors="surrogateescape", newline="\n").write(s)

lines = s.splitlines()
n = [k for k, l in enumerate(lines) if MARK in l][0]
print("patched, context:")
print("\n".join(lines[max(0, n - 3): n + 6]))
