#!/usr/bin/env python3
"""Match upstream (tiann v3.3.0) manager behaviour on 5.4:

upstream setuid_hook.c does NOT disable the manager's seccomp filter, it only
whitelists __NR_reboot in the kernel's action cache (a 5.9+ feature).  The
backslashxx 5.4 fork instead calls disable_seccomp() for the manager path.

This patch removes the disable_seccomp() call for the manager branch only, so
the manager keeps its filter (UI shows "filter mode") while still receiving the
driver fd from zygote's setresuid().

usage: ksu_keep_seccomp_mgr.py <hook/setuid_hook.c>
"""
import io
import sys

OLD = """install_ksu_fd:
\tpr_info("install fd for manager: %d\\n", new_uid);
\tksu_install_fd();

kill_seccomp:
\tdisable_seccomp();
\tset_thread_flag(TIF_KSU_MANAGED); // sucompat fast-path
\treturn;
"""

NEW = """install_ksu_fd:
\tpr_info("install fd for manager: %d\\n", new_uid);
\tksu_install_fd();
\t// upstream (v3.3.0) keeps the manager's seccomp filter and only whitelists
\t// __NR_reboot in the kernel action cache (5.9+).  5.4 has no action cache,
\t// so we simply leave the filter untouched: the manager works off the
\t// inherited driver fd, exactly like upstream does.
\tset_thread_flag(TIF_KSU_MANAGED); // sucompat fast-path
\treturn;

kill_seccomp:
\tdisable_seccomp();
\tset_thread_flag(TIF_KSU_MANAGED); // sucompat fast-path
\treturn;
"""


def main(path):
    src = io.open(path, encoding="utf-8").read()
    if "MARK: keep manager seccomp" in src:
        print("already patched")
        return 0
    if OLD not in src:
        print("PATTERN NOT FOUND")
        return 1
    src = src.replace(OLD, NEW, 1)
    src = src.replace("install_ksu_fd:", "install_ksu_fd: // MARK: keep manager seccomp", 1)
    io.open(path, "w", encoding="utf-8", newline="\n").write(src)
    print("patched: manager path no longer calls disable_seccomp()")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
