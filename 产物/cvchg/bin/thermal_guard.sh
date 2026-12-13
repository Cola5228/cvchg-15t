#!/system/bin/sh
# [DISABLED 2026-12-13] 本护栏与 cvchg.sh 主控在 45.0C 同阈值双写同一 force_val 节点，
# 实机日志证实并发写触发主控 WRITE_FAIL 退出，且 GUARD_OFF/GUARD_RESET 不回写恢复值，
# 温度回落后电流锁死 2000mA。闭环温控已交由 cvchg.sh 单一执行。
# 原始文件备份为 thermal_guard.sh.bak.tg，保留仅为历史参考。
# 立即退出，不创建任何锁、不触碰任何节点。
exit 0
