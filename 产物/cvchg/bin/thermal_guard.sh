#!/system/bin/sh
# 一加 15T (PLZ110) 充电温控护栏 v2
# 温控语义对齐 oplus-votable：单一可信传感器（battery/temp）+ 明确滞回 + 1s 采样。
# 参数与 oplus-votable 同名，便于对照：
#   thermal-limit-c=42 / thermal-gap-c=2 / thermal-vote-ma=1000  -> 这里取更保守的 41.5 / 1.5 / 1500
# 设计约束：
#   * 只在 cvchg 已接管（PPS_CURR 或 UFCS_CURR force_active=1）时动作，否则完全不碰节点；
#   * 只压电流上限，不做禁充/不动接管状态；拔线自动复位；
#   * 主判据只用 battery/temp；usb_therm / batt_m_temp 仅记录，不触发；
#   * 读温失败：记录告警但绝不锁流（避免传感器抖动导致反复降流）。
V=/proc/oplus-votable
LOG=/data/adb/modules/cvchg/logs/thermal-guard.log
MODDIR=/data/adb/modules/cvchg
GRD_LIMIT=450      # 45.0C 触发（0.1C，对齐原厂 cool_down 风格）
GRD_GAP=20         # 2.0C 滞回 -> 43.0C 解除
GRD_CAP_MA=2000    # 限流值（与原厂 cool_down 42C 档一致）
GUARD_LOCK=$MODDIR/logs/.thermal_guard.lock
mkdir -p "${GUARD_LOCK%/*}" 2>/dev/null
# 单实例原子锁：mkdir 本身原子，已存在说明有实例在跑
if ! mkdir "$GUARD_LOCK" 2>/dev/null; then
    owner=$(cat "$GUARD_LOCK/pid" 2>/dev/null)
    if [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null; then exit 0; fi
    rm -rf "$GUARD_LOCK" 2>/dev/null
    mkdir "$GUARD_LOCK" 2>/dev/null || exit 0
fi
echo $$ > "$GUARD_LOCK/pid"
trap "rm -rf \"$GUARD_LOCK\"" EXIT
trap "exit 0" HUP INT TERM
held=0
aux_max=0
while :; do
    if [ -f "$MODDIR/disable" ]; then sleep 30; continue; fi
    # 辅传感器仅观测
    aux_max=0
    for z in /sys/class/thermal/thermal_zone*; do
        case "$(cat "$z/type" 2>/dev/null)" in
            usb_therm|batt_m_temp)
                t=$(cat "$z/temp" 2>/dev/null)
                case "$t" in ''|*[!0-9]*) continue ;; esac
                [ "$t" -gt "$aux_max" ] && aux_max=$t
                ;;
        esac
    done
    b=$(cat /sys/class/power_supply/battery/temp 2>/dev/null)
    on=$(cat /sys/class/power_supply/usb/online 2>/dev/null)
    eng=0
    [ "$(cat $V/PPS_CURR/force_active 2>/dev/null)" = "1" ] && eng=1
    [ "$(cat $V/UFCS_CURR/force_active 2>/dev/null)" = "1" ] && eng=1
    ts=$(date +%H:%M:%S)
    if [ "$on" = "1" ] && [ "$eng" = "1" ]; then
        case "$b" in
            ''|*[!0-9]*)
                if [ "$held" = "1" ]; then
                    held=0
                    echo "$ts GUARD_SENSOR_ERROR aux=${aux_max} -> release (fail-open)" >> "$LOG"
                fi
                sleep 1
                continue
                ;;
        esac
        if [ "$held" = "0" ]; then
            if [ "$b" -ge "$GRD_LIMIT" ]; then
                held=1
                echo "$ts GUARD_ON batt=${b} aux=${aux_max} cap=${GRD_CAP_MA}mA" >> "$LOG"
                for n in PPS_CURR UFCS_CURR; do
                    cv=$(cat $V/$n/force_val 2>/dev/null)
                    case "$cv" in ''|*[!0-9]*) continue ;; esac
                    [ "$cv" -gt "$GRD_CAP_MA" ] && echo "$GRD_CAP_MA" > $V/$n/force_val 2>/dev/null
                done
            fi
        else
            if [ "$b" -ge "$GRD_LIMIT" ]; then
                for n in PPS_CURR UFCS_CURR; do
                    [ -w $V/$n/force_val ] && echo "$GRD_CAP_MA" > $V/$n/force_val 2>/dev/null
                done
            elif [ "$b" -le $((GRD_LIMIT - GRD_GAP)) ]; then
                held=0
                echo "$ts GUARD_OFF batt=${b} aux=${aux_max} -> cvchg resumes" >> "$LOG"
            fi
        fi
    elif [ "$held" = "1" ] && [ "$on" != "1" ]; then
        held=0
        echo "$ts GUARD_RESET unplugged" >> "$LOG"
    fi
    sleep 1
done
