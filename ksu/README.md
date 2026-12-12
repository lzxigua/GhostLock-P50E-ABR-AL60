# 内核模块构建配方（KernelSU 5.4 fork）

产物 `kernelsu.ko`（随包附带）：
```
567,328 字节   md5 AED86A2C6D96B2284C44A307A2C554C7   KSU_VERSION 32730
```

## 环境

- Linux 主机或 VM（WSL 亦可），NDK/r418 或 clang 12+，GNU make
- 内核树：P50 Pro 4.0 源码树（4.2 没有公开源码）
- 配置：4.2 设备上 `su -c zcat /proc/config.gz` 导出的 `config_hm42.txt`

两者配置差异只有 15 行，且都不落在 KSU 涉及的代码路径上，所以
**同一个 .ko 可以同时用于 4.0 和 4.2**（已实机验证）。

## 构建

```bash
# 参照 vm_build_ksu_hm42.sh 的做法：
#   1. 把 backslashxx 的 5.4 fork 放到 $KERNEL/kernel/KernelSU
#   2. 打 KSUFIX 补丁（selinux_state + boot_id 写回）
#   3. 打 alloc shim 补丁
#   4. 用 config_hm42.txt 配置后编译
make -C <kernel> M=<ksu> ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules
```

`ksu/patches/` 里有四个补丁，但**随包发布的 `kernelsu.ko` 只应用了前三个**：

| 补丁 | 是否用于发布的 .ko |
|---|---|
| `ksu_fix_selinux.py`（KSUFIX） | ✅ 是（字符串里能看到 KSUFIX 日志） |
| `ksu_alloc_shim.py` | ✅ 是 |
| `ksu_no_throne.py` | ✅ 是 |
| `ksu_keep_seccomp_mgr.py` | ❌ **否**（.ko 里没有 `MARK: keep manager seccomp` 标记） |

后果：管理器进程的 `Seccomp` 显示为 `0`（普通 app 如 systemui 是 `2`）。
该补丁的本意是让管理器保留 zygote 继承的 seccomp filter。实际影响有限
（管理器是用户自己的 root 前端），但要复现发布的二进制就得跳过它。

## 管理器 APK（必读）

`.ko` 的 `KSU_VERSION 32730` / `uapi_version 6` 决定了管理器的可接受范围，
**不是"越新越好"**：

| 管理器 | versionCode | uapi | 结果 |
|---|---|---|---|
| 官方 v3.2.5 | 32525 | 2 | 红字满屏，界面不可用 |
| 官方 v3.3.1 | 32680 | 5 | uapi 警告消失，仍提示"需要更新管理器" |
| **fork v3.3.1-50** | **32730** | **6** | **零警告，推荐** |
| 官方 v3.3.2 | 32767 | — | 会翻转成"内核版本过低"，**不要用** |

官方树从未发布过 32730，这个版本来自编 `.ko` 所用的 `backslashxx` fork。
官方 APK 用不同密钥签名，**无法覆盖安装**到 fork 版之上（会报
`INSTALL_FAILED_UPDATE_INCOMPATIBLE`，卸载即丢数据）。

该 fork 仓库目前已私有化/404，APK 只能从镜像流通。装之前至少核对
SHA-256 并扫描 —— 它随后会拿到 root 权限。

**顺序很重要**：先装管理器，再跑 `setup.sh`。否则 `mkappid` 那步拿不到
appid，链会以 `loader rc=1` 结束（root 本身仍然可用，只是管理器没绑定）。
详见 [../docs/abr-al60-4.2.0.183.md](../docs/abr-al60-4.2.0.183.md)。

## 模块参数

loader 会传，缺一不可：

```
bootid_lo bootid_hi selinux_state_va bootid_ctl bootid_buf
```

`release/make-release.py` 里的配对守卫会核对 .ko 字符串，防止两侧漂移。

## 签名

没有华为私钥，模块只能是未签名状态：`/proc/modules` 里带 `(OE)`，
dmesg 有 `module verification failed`。这不影响加载（`sig_enforce=0`），
80GT 同样如此。
