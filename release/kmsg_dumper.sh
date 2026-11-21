#!/system/bin/sh
# kmsg_dumper.sh <rundir>
# Same job as 80GT's ksu/tools/kmsg_dumper.c: capture the kernel ring right
# after the chain hands the module to init_module. The SELinux unknown-SID
# spam that follows an aborted load wraps the ring in well under a minute,
# so the dump has to happen within a second or two of "ksu: params=".
RD=${1:-/data/local/tmp}
LOG=$RD/gl.log
OUT=$RD/dm_load.txt
rm -f "$OUT" "$OUT.late"
i=0
while [ $i -lt 900 ]; do
  if grep -aq 'ksu: params=' "$LOG" 2>/dev/null; then
    sleep 1
    dmesg > "$OUT" 2>/dev/null
    sleep 3
    dmesg > "$OUT.late" 2>/dev/null
    echo "kmsg_dumper: captured $(wc -l < "$OUT" 2>/dev/null) lines"
    exit 0
  fi
  i=$((i + 1))
  sleep 1
done
echo "kmsg_dumper: timeout (no init_module in the chain log)"
