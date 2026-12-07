# 15T 内核模块编译结果

**状态：成功（2026-12-08，GitHub Actions 第 12 次运行）**

## 产物

| 项 | 值 |
|---|---|
| 文件 | `产物/cvchg/bin/cvchg.ko`（315,240 字节） |
| `struct module` | 0x640 (1600 字节) ✅ |
| vermagic | `6.12.69-android16-6-o-gd49c9d7602d2-4k SMP preempt mod_unload modversions aarch64` ✅ 与设备逐字一致 |
| 11 个符号 CRC | 全部匹配 ✅ |
| 实机 insmod | 成功，`lsmod` 可见 ✅ |
| 参数节点 | `full_hook` / `ladder_hook` / `warm_hook` / `pdo_hook` / `puc_stat` 等 16 个齐全 ✅ |
| 锚点解析 | `puc_stat` 中 `desc_off=888=0x378`，与 C17 预期一致 ✅ |

## 关键结论

1. **OPPO sm8850 厂商树单独不可编译** —— 缺 `scripts/basic/fixdep.c` 和 `soc-repo`，
   需 repo manifest 组装。改用 GKI `android16-6.12-lts` 树，因 `struct module`
   布局来自 GKI common 而非厂商树。
2. **`struct module` 由 config 决定，与源码版本无关** —— 用设备真实 config 即可得到 0x640。
3. **CRC 必须注入设备真值** —— 从设备 562 个官方 `.ko` 的 `__versions` 提取（5887 个符号）。
4. **vermagic 需三处配合**：`SUBLEVEL=69`、关闭 `LOCALVERSION_AUTO`、
   `LOCALVERSION` 必须显式设为空串（否则 setlocalversion 追加 `+`）。

## 踩过的坑（按出现顺序）

| 报错 | 真因 | 修复 |
|---|---|---|
| `Workflow does not have 'workflow_dispatch' trigger` | heredoc 正文顶格，YAML 解析成顶层键 | 内容缩进 |
| `No rule to make target 'scripts/basic/fixdep.c'` | 厂商树不完整 | 换 GKI 树 |
| `'dwarf.h' file not found` | 缺 libdw-dev | `apt install libdw-dev` |
| `No rule to make target 'protected_module_names_list'` | CONFIG_MODULE_SIG_PROTECT 指向不存在的文件 | 关掉该选项 |
| `No rule to make target 'cvchg.ko'` | 缺 `scripts/module.lds`（由 modules_prepare 生成） | 显式 `make scripts/module.lds` |
| vermagic `6.12.53-...` | GKI 树版本号与设备不同 | `SUBLEVEL=69` + 改 LOCALVERSION |
| vermagic 尾部 `+` | LOCALVERSION 未设置时 setlocalversion 输出 `+` | `export LOCALVERSION=""` |

## 已知现象

- 实机 `rmmod cvchg` 返回 `Device or resource busy`，`lsmod` 显示 `[permanent]`
  （`modules_disabled=0`、`CONFIG_MODULE_UNLOAD=y`、模块有 `cleanup_module`）。
  钩子全关时模块惰性，不影响充电；重启即清除。
