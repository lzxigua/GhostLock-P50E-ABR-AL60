#!/usr/bin/env python3
"""Insert the KSUFIX block into the kernelsu fork's ksu.c.

KSUFIX runs at the very start of kernelsu_lkm_init(), before kernelsu_init():

  * restores selinux_state byte-wise ({disabled=0, checkreqprot=0,
    initialized=1}) because the exploit clears selinux_state.initialized to
    get the module loaded, and the stock SELinux state is never rebuilt;
  * points the boot_id ctl_table.data back at sysctl_bootid's buffer and, when
    the payload passes the original 16 bytes (bootid_lo/bootid_hi, captured
    from /proc before any ghost write), copies them back in.  This is the
    80GT init-bootid.patch behaviour: the exploit's rb_erase write always
    scribbles VALUE+8, so userspace can never restore the bytes itself.

Usage: python ksu_fix_selinux.py <path to kernelsu ksu.c>
"""
import io
import re
import sys

if len(sys.argv) < 2:
    raise SystemExit("usage: ksu_fix_selinux.py <ksu.c>")
path = sys.argv[1]
src = io.open(path, encoding="utf-8", errors="replace").read()

ANCHOR = "static int __init kernelsu_lkm_init(void)"
if ANCHOR not in src:
    raise SystemExit("anchor not found: " + ANCHOR)

# Drop a previous KSUFIX block, then drop the calls we inserted last time.
src = re.sub(r"\n/\* ---- KSUFIX:.*?/\* ---- /KSUFIX ---- \*/\n", "\n", src,
             flags=re.S)
src = re.sub(r"(\nstatic int __init kernelsu_lkm_init\(void\)\s*\n\{\n)"
             r"(\tksu_fix_[a-z_]+\(\);\n)+", r"\1", src)

BLOCK = r'''
/* ---- KSUFIX: restore what the exploit had to break ---------------- */
static unsigned long ksu_selinux_state_va;
static unsigned long ksu_bootid_ctl;
static unsigned long ksu_bootid_buf;
static unsigned long ksu_bootid_lo;
static unsigned long ksu_bootid_hi;
module_param_named(selinux_state_va, ksu_selinux_state_va, ulong, 0);
module_param_named(bootid_ctl, ksu_bootid_ctl, ulong, 0);
module_param_named(bootid_buf, ksu_bootid_buf, ulong, 0);
module_param_named(bootid_lo, ksu_bootid_lo, ulong, 0);
module_param_named(bootid_hi, ksu_bootid_hi, ulong, 0);

static void __init ksu_fix_selinux_state(void)
{
	volatile unsigned char *s = (volatile unsigned char *)ksu_selinux_state_va;

	if (!ksu_selinux_state_va) {
		pr_alert("KSUFIX: selinux_state_va not set\n");
		return;
	}
	pr_alert("KSUFIX: selinux before disabled=%u checkreqprot=%u initialized=%u policycap=%u\n",
		 s[0], s[1], s[2], s[3]);
	s[0] = 0;	/* disabled  = 0 */
	s[1] = 0;	/* checkreqprot = 0 */
	s[2] = 1;	/* initialized = 1 */
	pr_alert("KSUFIX: selinux after  disabled=%u checkreqprot=%u initialized=%u policycap=%u\n",
		 s[0], s[1], s[2], s[3]);
}

static void __init ksu_fix_bootid(void)
{
	if (!ksu_bootid_ctl || !ksu_bootid_buf) {
		pr_alert("KSUFIX: bootid params not set\n");
		return;
	}
	*(unsigned long *)(ksu_bootid_ctl + 8) = ksu_bootid_buf;
	if (ksu_bootid_lo || ksu_bootid_hi) {
		u64 t[2];

		t[0] = ksu_bootid_lo;
		t[1] = ksu_bootid_hi;
		memcpy((void *)ksu_bootid_buf, t, sizeof(t));
		pr_alert("KSUFIX: boot_id ctl.data -> %lx (bytes restored lo=%llx hi=%llx)\n",
			 ksu_bootid_buf,
			 (unsigned long long)ksu_bootid_lo,
			 (unsigned long long)ksu_bootid_hi);
	} else {
		pr_alert("KSUFIX: boot_id ctl.data -> %lx (buffer left as-is)\n",
			 ksu_bootid_buf);
	}
}
/* ---- /KSUFIX ---- */

'''

src = src.replace(ANCHOR, BLOCK.lstrip("\n") + ANCHOR, 1)
src = re.sub(r"(\nstatic int __init kernelsu_lkm_init\(void\)\s*\n\{\n)",
             r"\1\tksu_fix_selinux_state();\n\tksu_fix_bootid();\n", src, count=1)

io.open(path, "w", encoding="utf-8", newline="").write(src)
print("KSUFIX inserted into", path)
