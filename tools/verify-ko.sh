#!/bin/sh
# verify-ko.sh — 核验 cvchg.ko 是否能在指定设备上加载
#
# 用法：
#   ./tools/verify-ko.sh <cvchg.ko> [设备标识]
#   设备标识默认 plz110（一加 15T）
#
# 核验项（全部通过才可能被内核接受）：
#   1. .gnu.linkonce.this_module 大小必须等于 0x640 (1600)  —— struct module 布局
#   2. vermagic 必须含 android16-6 且以 -4k 结尾
#   3. 依赖符号的 CRC 必须与 abi/<设备>-abi.txt 完全一致
#
# 退出码：0 全部通过，1 任一失败
# SPDX-License-Identifier: GPL-2.0

set -u

KO="${1:-}"
DEV="${2:-plz110}"
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ABI_FILE="$HERE/../abi/$DEV-abi.txt"

[ -n "$KO" ] || { echo "用法: $0 <cvchg.ko> [设备标识]" >&2; exit 1; }
[ -f "$KO" ] || { echo "错误: 找不到 $KO" >&2; exit 1; }
[ -f "$ABI_FILE" ] || { echo "错误: 找不到 ABI 指纹 $ABI_FILE" >&2; exit 1; }

FAIL=0
ok()  { echo "  [OK]   $*"; }
bad() { echo "  [FAIL] $*"; FAIL=1; }
note(){ echo "  [NOTE] $*"; }

echo "== 核验 $KO =="
echo "   ABI 指纹: $ABI_FILE"
echo

# ---------- 1. struct module 大小 ----------
EXPECT_SIZE=0x640
GOT_RAW=$(readelf -SW "$KO" 2>/dev/null |
	awk '/\.gnu\.linkonce\.this_module/ && !/rela/ {print $6}' | head -1)
if [ -z "$GOT_RAW" ]; then
	bad "读不到 .gnu.linkonce.this_module 节"
else
	# 纯字符串归一化比较，避免 POSIX sh 不支持 16# 前缀算术
	GOT_NORM=$(printf '%s' "$GOT_RAW" | tr 'A-F' 'a-f' | sed 's/^0x//; s/^0*//')
	EXPECT_NORM=$(printf '%s' "$EXPECT_SIZE" | tr 'A-F' 'a-f' | sed 's/^0x//; s/^0*//')
	if [ "$GOT_NORM" = "$EXPECT_NORM" ]; then
		ok "struct module 大小 = 0x$GOT_NORM (1600 字节)"
	else
		bad "struct module 大小 = 0x$GOT_NORM，期望 0x$EXPECT_NORM"
		note "0x600 是一加13/6.6 内核的值，差 64 字节会让 insmod 报 Exec format error"
	fi
fi

# ---------- 2. vermagic ----------
VM=$(strings -a "$KO" 2>/dev/null | grep -m1 '^vermagic=')
if [ -z "$VM" ]; then
	bad "读不到 vermagic"
else
	echo "         $VM"
	case "$VM" in
		*android16-6*) ok "KMI = android16-6" ;;
		*)             bad "KMI 不是 android16-6" ;;
	esac
	case "$VM" in
		*-4k\ *) ok "LOCALVERSION = -4k" ;;
		*)       bad "缺少 -4k 后缀（CONFIG_LOCALVERSION 不符）" ;;
	esac
	EXPECT_VM=$(grep -m1 '^vermagic' "$ABI_FILE" | sed 's/^vermagic *= *//')
	if [ -n "$EXPECT_VM" ]; then
		if [ "$VM" = "vermagic=$EXPECT_VM" ]; then
			ok "vermagic 与设备完全一致"
		else
			note "vermagic 与设备不完全一致（commit 号不同属正常，KMI 相同即可）"
			echo "         设备: vermagic=$EXPECT_VM"
		fi
	fi
fi

# ---------- 3. 符号 CRC ----------
echo
echo "   -- 符号 CRC 比对 --"
GOT_CRC=$(python3 - "$KO" <<'PYEOF'
import struct, sys
try:
    d = open(sys.argv[1], 'rb').read()
except Exception:
    sys.exit(0)
if d[:4] != b'\x7fELF':
    sys.exit(0)
e_shoff     = struct.unpack_from('<Q', d, 0x28)[0]
e_shentsize = struct.unpack_from('<H', d, 0x3A)[0]
e_shnum     = struct.unpack_from('<H', d, 0x3C)[0]
e_shstrndx  = struct.unpack_from('<H', d, 0x3E)[0]
shstr_off   = struct.unpack_from('<Q', d, e_shoff + e_shstrndx * e_shentsize + 0x18)[0]
for i in range(e_shnum):
    b = e_shoff + i * e_shentsize
    no = struct.unpack_from('<I', d, b)[0]
    end = d.index(b'\0', shstr_off + no)
    if d[shstr_off + no:end].decode('latin1') != '__versions':
        continue
    off  = struct.unpack_from('<Q', d, b + 0x18)[0]
    size = struct.unpack_from('<Q', d, b + 0x20)[0]
    for j in range(size // 64):
        e = d[off + j * 64: off + (j + 1) * 64]
        crc = struct.unpack_from('<Q', e, 0)[0]
        nm = e[8:64].split(b'\0')[0].decode('latin1')
        if nm:
            print('%08x\t%s' % (crc, nm))
    break
PYEOF
)

if [ -z "$GOT_CRC" ]; then
	bad "读不到 __versions 节（未启用 CONFIG_MODVERSIONS？）"
else
	EXPECT_CRC=$(sed -n '/## 符号 CRC 表/,/^## /p' "$ABI_FILE" |
		grep -E '^0x[0-9a-f]{8}' | sed 's/^0x//')
	MISS=0
	while read -r ecrc ename; do
		[ -n "${ename:-}" ] || continue
		gcrc=$(printf '%s\n' "$GOT_CRC" | awk -F'\t' -v n="$ename" '$2==n {print $1; exit}')
		if [ -z "$gcrc" ]; then
			note "符号 $ename 未被此模块引用（可忽略）"
			MISS=$((MISS + 1))
		elif [ "$gcrc" = "$ecrc" ]; then
			ok "$ename  CRC=0x$gcrc"
		else
			bad "$ename  CRC=0x$gcrc  期望 0x$ecrc"
		fi
	done <<EOF
$EXPECT_CRC
EOF
	[ "$MISS" -gt 0 ] && note "$MISS 个符号未被引用，通常是模块没调用它们，属正常"
fi

echo
if [ "$FAIL" -eq 0 ]; then
	echo "== 结论: 通过 —— 这个 ko 可以在 $DEV 上加载 =="
	exit 0
else
	echo "== 结论: 失败 —— 请勿刷入，insmod 会被内核拒绝 =="
	exit 1
fi