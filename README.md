English | [中文](README.zh-CN.md)

# Huawei P50 Pro Privilege Escalation PoC: GhostLock (CVE-2026-43499)

A local privilege escalation exploit for the **Huawei P50 Pro (JAD-AL00)**,
CVE-2026-43499 — a use-after-free in the kernel `rtmutex` `remove_waiter`
path — plus a companion KernelSU kernel-module loading solution.

Ported from [GhostLock-H80GT](https://github.com/yakidango-official/GhostLock-H80GT)
(Honor 80 GT). The chain, the loader and the build flow keep the 80 GT layout;
only what the P50 Pro genuinely needs differs (see
[Differences from the 80 GT port](#differences-from-the-80-gt-port)).

| HarmonyOS | Kernel | Device | Status |
|---|---|---|---|
| 3.0.0.205 | 5.4.86-qgki-g46da5ebe7e3c-dirty | P50 Pro | ✅ verified on a real device |
| 4.0.0.132 | 5.4.86-qgki-g0b6800e4a3c5-dirty | P50 Pro | ✅ verified on a real device |
| 4.2.0.211 | 5.4.86-qgki-g89b2dfc9cd7e-dirty | P50 Pro | ✅ verified on a real device |
| 4.2.0.183 | 5.4.86-qgki-gc527d92b6c87-dirty | **P50E** (ABR-AL60) | ✅ verified on a real device |

Any other kernel string is refused by the manifest (exact match required).

Porting notes for the P50E — including the two anchors that moved, the manager
APK version that the bundled `kernelsu.ko` actually requires, and why
`--escalate` fails upstream — are in
[docs/abr-al60-4.2.0.183.md](docs/abr-al60-4.2.0.183.md).

> ⚠️ **Warning**
>
> - For security research on **your own device** only.
> - **USE AT YOUR OWN RISK.** This software comes with NO warranty of any
> kind (see [LICENSE](LICENSE)). Simply running it should not brick your
> device or lose data in theory, but back up first anyway; whatever
> happens — from running this code or from anything you do with the root
> access it grants — is your responsibility, not the authors'.
> - The exploit modifies kernel memory through a UAF. A failed attempt
> usually needs a reboot to clean up.
> - **Root is full control of the device — use it carefully.**

## Repository layout

```
exploit/     GhostLock PoC source (Android arm64) + build script
  src/         P50 Pro chain: futex UAF, perf KASLR slide, sysctl boot_id
               hijack, arbitrary R/W, cred/SELinux/sig_enforce writes and
               the in-process KernelSU module loader
  hm3/         the HarmonyOS 3 snapshot of the same chain (single-target)
  build.py     builder (zig cc, static aarch64-linux-musl)
ksu/         custom kernelsu.ko recipe (vendor kernel tree + device config)
  patches/     the four source patches the P50 Pro module needs
release/     bundle scripts: setup.sh, run.sh, manifest, loader template
```

## Usage

One prebuilt bundle covers every supported firmware: download it from
Releases, unpack it on the host, and run

```sh
./setup.sh            # PC, with adb: identifies the kernel, picks the
                      # matching exploit, runs the chain, retries when an
                      # attempt fails
```

Without a PC, unpack the bundle on the phone and run the same script from a
Shizuku shell (`rish`) — it detects where it is and does the rest locally:

```sh
sh /sdcard/ghostlock/run.sh
```

The script matches the running kernel against the bundled manifest: verified
firmwares run directly, known-but-untested ones ask for confirmation, anything
else is refused.

Build from source instead:

```sh
# 1. exploit binary (needs zig; outputs build/ghostlock_hm4_vNN)
cd exploit && python build.py build/ghostlock_hm4

# 2. kernelsu.ko — see ksu/README.md; the recipe is
#    ksu/vm_build_ksu_hm42.sh with ksu/config_hm42.txt
```

### Why the chain waits for uptime ≥ 360 s

The fake waiter is planted on a kernel stack and fires a few microseconds
later. If a timer tick or a preemption slips in between, the waiter's `lock`
field is overwritten; `rt_mutex_adjust_prio_chain()` then spins forever on
`raw_spin_trylock(&lock->wait_lock)` with interrupts off, and that CPU is
gone. During the first minutes after boot (dexopt, background compile, system
services) the windows are broken constantly. 360 s is the compromise between
speed and stability; `KS_MINUP=560 sh setup.sh` is safer, 200 s is almost
always fatal.

## Why a custom .ko and loader

- `CONFIG_MODULE_SIG_FORCE=y` — the runtime `sig_enforce` flag blocks
  unsigned modules; the exploit flips it to 0 before loading.
- `CONFIG_MODULE_FORCE_LOAD` is off, and the module imports ~210 symbols the
  vendor kernel does not export (`selinux_state`, `do_mount`, …). The
  in-process loader rewrites every `SHN_UNDEF` symbol to `SHN_ABS` with its
  runtime address (link-time VA + KASLR slide) and zeroes `__versions`, so
  `check_version()` has nothing to compare. There is no fake
  `/proc/kallsyms` bind-mount and no `magiskpolicy` step.
- `struct module` and the task/cred layouts are Huawei-specific. The HM3
  module and the HM4/4.2 module are separate builds; the recipe in `ksu/`
  reproduces the latter.

## Differences from the 80 GT port

1. **Carrier**: 300 replant rounds with a 50 µs user-space window; fire as
   soon as the window is visible — no `tgkill`, no `usleep` before firing.
2. **Firing gate**: uptime ≥ 360 s is mandatory (80 GT has no gate; it falls
   back to an immediate reboot, which is too expensive here).
3. **Module loading**: done in-process by the chain itself (ktab + `SHN_ABS`
   rewrite), not by `load_ko` with a fake kallsyms.
4. **No kernel writes after the module is live**: the two extra
   `ksu4-window-open` walks are gone; the four ksud stages are driven from an
   external `su`.
5. **CPU rotation**: attempt *n* pins to `GHOST_CPU=n-1`, so a dirty
   `wait_lock` only costs one core.
6. **Automatic recovery**: `su -c reboot` → kernel-domain `gl_cmd` →
   `svc power reboot` → `setprop` → `adb reboot`, judged by uptime going
   down.
7. **Manager claim** uses `mkappid` (Huawei reports `userId % 100000`).

## Verification status

Full chain (UAF → KASLR → arbitrary R/W → cred → SELinux window →
sig_enforce → KernelSU live, enforcing and boot_id restored) verified on a
real P50 Pro for all three firmwares above. Successful run shows
`kernelsu … Live` in `/proc/modules`, `su -c id` in `u:r:ksu:s0`, and the
manager on "Working \<LKM\> [Jailbreak mode]".

Known residue (same as 80 GT, cannot be removed without the vendor signing
key): the `(OE)` taint in `/proc/modules` and
`module verification failed: signature and/or required key missing` in dmesg.

## Credits

- [yakidango-official / GhostLock-H80GT](https://github.com/yakidango-official/GhostLock-H80GT)
- [CyberMeowfia / IonStack](https://github.com/NebuSec/CyberMeowfia)
- [KernelSU](https://github.com/tiann/KernelSU)
- [Magisk](https://github.com/topjohnwu/Magisk)

## License

- The exploit and tooling in this repository (`exploit/`, top-level docs) are
  under the **Apache License 2.0** (see [LICENSE](LICENSE)), same as the
  upstream IonStack PoC this port derives from.
- The files under [`ksu/`](ksu/) are **GPL-2.0** (see
  [ksu/LICENSE](ksu/LICENSE)): they derive from KernelSU's `kernel/`
  directory, which is GPL-2.0.
