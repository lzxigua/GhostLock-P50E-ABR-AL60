#!/system/bin/sh
# GhostLock 一键入口。适配：PC adb / Termux+rish（Shizuku）→ shell 身份。
# 放在 /data/local/tmp/ghostlock/ 下，它自己找同级目录的 setup.sh 与 exploits/。
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

say() { echo "$*"; }
die() { echo "[x] $*"; exit 1; }

say "=============================================="
say " GhostLock - HUAWEI P50 Pro (JAD-AL00)"
say "=============================================="

# ---- 0. 已经 root 过就不用打 ----
if [ "$(id -u)" = "0" ]; then
  say "[+] 当前已经是 root，无需再打"
  exit 0
fi

# ---- 1. 内核确认 ----
KREL="$(uname -r)"
say "[*] 内核: $KREL"
case "$KREL" in
  5.4.86-qgki-g89b2dfc9cd7e-dirty) say "[+] 内核匹配 4.2.0.211" ;;
  5.4.86-qgki-g0b6800e4a3c5-dirty) say "[+] 内核匹配 4.0.0.132" ;;
  5.4.86-qgki-g46da5ebe7e3c-dirty) say "[+] 内核匹配 3.0.0.205" ;;
  5.4.86-qgki-*)
      say "[!] 同为 5.4.86-qgki 但不是已验证 build，偏移可能不同" ;;
  *)
      say "[!] 内核不是 5.4.86-qgki 系列，本包不适用" ;;
esac

# ---- 2. 身份检查 ----
UID_NOW="$(id -u)"
CTX="$(cat /proc/self/attr/current 2>/dev/null | tr -d '\000')"
say "[*] uid=$UID_NOW context=$CTX"

if [ "$UID_NOW" != "2000" ]; then
  say ""
  say "[x] 需要 shell 身份 (uid 2000)，当前是 uid $UID_NOW"
  say ""
  say "    /data/local/tmp 的权限是 drwxrwx--x shell shell，"
  say "    非 shell 身份写不进去，exploit 无法落地。"
  say ""
  say "    Termux 里正确的打开方式："
  say "      1. 装 Shizuku (moe.shizuku.privileged.api)"
  say "      2. 用无线调试或 adb 启动 Shizuku"
  say "      3. 在 Termux 里："
  say "           rish"
  say "           cd $HERE && sh run.sh"
  exit 2
fi
say "[+] 身份正确 (shell)"

# ---- 3. 可写性检查 ----
if ! ( : > /data/local/tmp/.gl_wtest ) 2>/dev/null; then
  die "/data/local/tmp 不可写，无法落地 exploit"
fi
rm -f /data/local/tmp/.gl_wtest
say "[+] /data/local/tmp 可写"

# ---- 4. uptime 提示 ----
UP="$(cut -d. -f1 /proc/uptime)"
if [ "$UP" -lt 360 ]; then
  say "[*] 当前 uptime ${UP}s，setup.sh 会等到 360s 再开火（约 $(( (360 - UP) / 60 )) 分钟）"
else
  say "[*] 当前 uptime ${UP}s，可以直接开火"
fi

# ---- 5. 交给 setup.sh ----
[ -f "$HERE/setup.sh" ] || die "找不到 setup.sh（本脚本要和它放在同一目录）"
[ -d "$HERE/exploits" ] || die "找不到 exploits/ 目录"

say ""
say "[*] 开始执行。exploit 是概率性的，失败会自动重启重试（10~15 分钟）。"
say ""
sh "$HERE/setup.sh"
RC=$?

say ""
if grep -q kernelsu /proc/modules 2>/dev/null; then
  say "[+] KernelSU 模块已加载"
else
  say "[-] KernelSU 模块未加载 —— 重跑本脚本或重启后再试"
fi
say "[*] setup.sh 退出码 = $RC"
exit $RC
