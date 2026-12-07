# 推送与编译指引

本仓库已准备好，可直接推到 GitHub 触发自动编译。

## 一、推到自己的 GitHub

当前 remote 已改成占位符 `YOUR_USERNAME`（**不是**上游作者 aapplle 的仓库，避免误推）。

```bash
# 1. 先在 GitHub 网页上新建一个空仓库（不要勾选 README / .gitignore）
#    假设仓库名为 cvchg-15t

# 2. 设置真实 remote
cd op13-cvchg
git remote set-url origin https://github.com/<你的用户名>/cvchg-15t.git

# 3. 推送
git push -u origin main
```

如果之前配过别人的凭据，推送前先确认：

```bash
git remote -v          # 确认 origin 是你自己的仓库
```

## 二、触发编译

1. 打开仓库页面 → **Actions** 标签
2. 左侧选 **Build cvchg.ko for OnePlus 15T (PLZ110)**
3. 右侧 **Run workflow** → 保持默认参数 → 绿色按钮
4. 等待完成（约 20–60 分钟，取决于内核树下载速度）

跑完在 **Artifacts** 里下载 `cvchg-ko-<编号>`，里面是：

- `cvchg-built.ko` —— 编译产物
- `kernel/.config` —— 实际使用的内核配置（排查用）

## 三、结果怎么判断

**成功**：日志末尾会出现

```
== 结论: 通过 —— 这个 ko 可以在 plz110 上加载 ==
```

**失败**：日志会明确指出哪一项不符，例如

```
[FAIL] struct module 大小 = 0x600，期望 0x640
[FAIL] module_layout  CRC=0x4e276f37  期望 0x797f2b3e
```

失败时不会产出可用包，这是刻意的设计——宁可让你看到失败，也不给你一个装上去静默失效的模块。

## 四、拿到 ko 之后

```bash
# 1. 本地核验（可选，CI 已做过）
sh tools/verify-ko.sh cvchg-built.ko plz110

# 2. 替换进模块包
cp cvchg-built.ko 产物/cvchg/bin/cvchg.ko

# 3. 重新打包（注意：zip 根目录必须是模块根，module.prop 在顶层）
cd 产物 && python3 - <<'PY'
import zipfile, os
root, out = 'cvchg', 'cvchg-15T-full.zip'
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if d != 'logs']
        for fn in sorted(fns):
            if fn.endswith(('.bak', '.swp')):
                continue
            full = os.path.join(dp, fn)
            zi = zipfile.ZipInfo(os.path.relpath(full, root))
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = ((os.stat(full).st_mode & 0o777) | 0o100000) << 16
            z.writestr(zi, open(full, 'rb').read())
PY

# 4. 刷入 KernelSU，重启
```

## 五、常见失败与处理

| 现象 | 原因 | 处理 |
|---|---|---|
| clone 失败 / 超时 | 内核树 2.2GB，网络抖动 | 重跑一次 |
| `clang not found` | AOSP clang 拉取失败，回退系统 clang | 一般仍能编译；若报错则在 workflow 里换 `clang-14` |
| `struct module 大小 = 0x620` 之类 | 内核树的 `struct module` 与设备不同 | 说明 17.0.1.200 动过 GKI 基线，需要 17.x 的源码分支 |
| CRC 不匹配 | 符号表与内核版本不符 | 同上；或从 17.0.1.200 的官方 ko 重新提取 `Module.symvers` |
| `modules_prepare` 报错 | 缺少依赖 | 看日志补 `apt-get install` 的包 |

## 六、为什么必须重新编译

| | 一加13（预编译 ko） | 一加 15T（你的机器） |
|---|---|---|
| 内核 | 6.6.118 | 6.12.69 |
| `struct module` | 0x600（1536 字节） | **0x640（1600 字节）** |
| 结果 | —— | `insmod` 直接 `Exec format error` |

差的 64 字节来自 6.6→6.12 新增字段（`build_id`、`btf_base_data_size`、`btf_base_data`）。
这是内核结构体层面的不兼容，**无法绕过**：KernelSU 的 `ksud insmod`、`insmod -f` 都试过，
本机 `CONFIG_MODULE_FORCE_LOAD` 未开启，内核层直接拒绝。

## 七、降级方案（不想编译时）

预编译 ko 装不上的情况下，模块**仍可运行**，只是少了四项内核钩子增强：

- ✅ 可用：用户态恒压闭环、PID 温控、协议接管、过压保护、充电曲线记录
- ❌ 缺少：内核满充票拦截、阶梯末档抬高、WARM 温区 44→50℃ 放宽、UFCS PDO 就绪位自愈

因为脚本里所有钩子都用 `[ -e 节点 ]` 做了保护判断，ko 缺失时自动跳过，不会报错退出。
