[English](README.md) | 中文

# 华为 P50 Pro 提权 PoC：GhostLock (CVE-2026-43499)

针对 **华为 P50 Pro (JAD-AL00)** 的本地提权 exploit，利用 CVE-2026-43499
（内核 `rtmutex` `remove_waiter` 路径上的 use-after-free），并附带一套把
KernelSU 以 LKM 方式加载的完整方案。

移植自 [GhostLock-H80GT](https://github.com/yakidango-official/GhostLock-H80GT)
（荣耀 80 GT）。链、加载器与构建流程沿用 80 GT 的布局，只改 P50 Pro 真正需要
改的地方（见[与 80 GT 的差异](#与-80-gt-的差异)）。

| 固件 | 内核 | 机型 | 状态 |
|---|---|---|---|
| 3.0.0.205 | 5.4.86-qgki-g46da5ebe7e3c-dirty | P50 Pro | ✅ 实机验证 |
| 4.0.0.132 | 5.4.86-qgki-g0b6800e4a3c5-dirty | P50 Pro | ✅ 实机验证 |
| 4.2.0.211 | 5.4.86-qgki-g89b2dfc9cd7e-dirty | P50 Pro | ✅ 实机验证 |
| 4.2.0.183 | 5.4.86-qgki-gc527d92b6c87-dirty | **P50E** (ABR-AL60) | ✅ 实机验证 |

manifest 之外的固件会被拒绝执行（内核字符串必须逐字匹配）。

P50E 的移植记录——两个偏移为什么变、随包 `kernelsu.ko` 到底要求哪个版本的
管理器、以及 `--escalate` 为什么本身就跑不通——见
[docs/abr-al60-4.2.0.183.md](docs/abr-al60-4.2.0.183.md)。

> ⚠️ **警告**
>
> - 仅限**自己设备**上的安全研究。
> - **风险自负。** 本软件不提供任何担保（见 [LICENSE](LICENSE)）。理论上跑一遍
>   不该把手机变砖或丢数据，但仍建议先备份；跑本代码或使用它给出的 root 权限
>   造成的一切后果由你承担，与作者无关。
> - exploit 通过 UAF 修改内核内存，失败通常需要重启清理。
> - **Root 就是对设备的完全控制，请谨慎使用。**

## 仓库结构

```
exploit/     链的源码（Android arm64）+ 构建脚本
  src/         P50 Pro 链：futex UAF、perf KASLR、sysctl boot_id 劫持、
               任意读写、cred/SELinux/sig_enforce 写入、进程内模块加载器
  hm3/         鸿蒙 3 那份链的快照（单 target 布局）
  build.py     构建脚本（zig cc，静态 aarch64-linux-musl）
ksu/          自编 kernelsu.ko 的配方（厂商内核树 + 设备 config）
  patches/     P50 Pro 模块需要的四处源码补丁
release/      发布包脚本：setup.sh、run.sh、manifest、加载模板
```

## 用法

发布包一个压缩包覆盖全部受支持固件：从 Releases 下载、解压、运行

```sh
./setup.sh            # 电脑 + adb：识别内核、选对应 exploit、起链，
                      # 失败自动重试
```

没有电脑时，把包解到手机上，用 Shizuku 的 `rish` 跑同一个脚本：

```sh
sh /sdcard/ghostlock/run.sh
```

脚本会用当前内核字符串去对 manifest：verified 的直接跑，已知但未验证的会先
确认，其它一律拒绝。

从源码构建：

```sh
# 1. exploit（需要 zig；产物在 build/ 下）
cd exploit && python build.py build/ghostlock_hm4

# 2. kernelsu.ko —— 见 ksu/README.md，配方是
#    ksu/vm_build_ksu_hm42.sh + ksu/config_hm42.txt
```

### 为什么必须等 uptime ≥ 360 秒

假 waiter 被种在内核栈上，几十微秒后才开火。中间要是插进来一个 tick 或抢占，
waiter 的 `lock` 字段就被写脏；随后 `rt_mutex_adjust_prio_chain()` 会在
`raw_spin_trylock(&lock->wait_lock)` 上关中断无限自旋，那颗 CPU 就废了。
开机后的前几分钟（dexopt、后台编译、系统服务）窗口几乎必坏；360 秒是速度与
稳定性的折中，`KS_MINUP=560 sh setup.sh` 更稳，200 秒基本必死。

## 为什么要自己编 .ko、自己写加载器

- `CONFIG_MODULE_SIG_FORCE=y`：运行时的 `sig_enforce` 会拦下未签名模块，链在
  加载前把它改成 0。
- `CONFIG_MODULE_FORCE_LOAD` 是关的，而模块引用了 ~210 个厂商**未导出**的符号
  （`selinux_state`、`do_mount` 等）。进程内加载器把每个 `SHN_UNDEF` 符号改成
  `SHN_ABS` 并写入运行时地址（链接地址 + KASLR slide），同时把 `__versions`
  的 `sh_size` 清 0，`check_version()` 就没有东西可比。**不需要**伪造
  `/proc/kallsyms` 的 bind-mount，也不需要 `magiskpolicy`。
- `struct module` 与 task/cred 的布局是华为定制的，鸿蒙 3 与鸿蒙 4.x 的模块是
  两次独立编译；`ksu/` 里的配方能复现 4.x 那份。

## 与 80 GT 的差异

1. **载体**：300 轮重植 + 50 µs 用户态窗口，看到窗口立刻开火；不用 `tgkill`，
   开火前不 `usleep`。
2. **开火门槛**：强制 uptime ≥ 360 秒（80 GT 没有门槛，它靠失败后立刻重启兜底，
   P50 上重启代价太高）。
3. **模块加载**：由链自己在进程内完成（ktab + `SHN_ABS` 改写），不用
   `load_ko` + 假 kallsyms。
4. **模块起来后不再碰内核**：去掉两次 `ksu4-window-open` walk，ksud 四个阶段
   完全由外部 `su` 驱动。
5. **CPU 轮换**：第 n 次尝试绑到 `GHOST_CPU=n-1`，脏 `wait_lock` 只废一个核。
6. **失败自动重启**：`su -c reboot` → 内核域 `gl_cmd` → `svc power reboot`
   → `setprop` → `adb reboot`，按 uptime 下降判定。
7. **管理器认领**用 `mkappid`（华为的 appid 是 `userId % 100000`）。

## 验证状态

完整链（UAF → KASLR → 任意读写 → cred → SELinux 窗口 → sig_enforce →
KernelSU 起来、enforcing 与 boot_id 复原）在真机 P50 Pro 上对上述三个固件都
验证过。成功时 `/proc/modules` 出现 `kernelsu … Live`，`su -c id` 落在
`u:r:ksu:s0`，管理器显示「工作中 [越狱模式]」。

残留在所难免（与 80 GT 一样，没有厂商签名私钥就消不掉）：`/proc/modules` 的
`(OE)` 标记，以及 dmesg 里的
`module verification failed: signature and/or required key missing`。

## 致谢

- [yakidango-official / GhostLock-H80GT](https://github.com/yakidango-official/GhostLock-H80GT)
- [CyberMeowfia / IonStack](https://github.com/NebuSec/CyberMeowfia)
- [KernelSU](https://github.com/tiann/KernelSU)
- [Magisk](https://github.com/topjohnwu/Magisk)

## 许可

- 本仓库的 exploit 与工具（`exploit/`、顶层文档）采用 **Apache License 2.0**
  （见 [LICENSE](LICENSE)），与上游 IonStack PoC 一致。
- [`ksu/`](ksu/) 下的文件是 **GPL-2.0**（见 [ksu/LICENSE](ksu/LICENSE)），
  派生自 KernelSU 的 `kernel/` 目录。
