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
