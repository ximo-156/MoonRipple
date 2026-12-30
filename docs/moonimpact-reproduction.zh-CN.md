# MoonImpact 十二月赛复现指南

共享库发生变化时，怎样找出需要重跑的测试？先用仓库中的四包工作区检查选择依据，再用一个独立的八模块工作区验证选测能否发现全量测试捕获的故障。

## 1. 构建指定版本

在 Linux 或 macOS 上准备 Git、Python 3.9+、系统 C 编译器和 [MoonBit 工具链](https://www.moonbitlang.com/download)（`moonc >= 1.0.0-rc3`）。Windows 用户可以在 WSL 的 Linux 发行版中执行。首次构建需要联网获取 Mooncakes 索引和[项目依赖](<../moon.mod>)。第 1 至 3 步无需 Node.js。下列预期结果依据历史 rc1 实验，尚未在 rc3 上复验。

[十二月验收指南](<hackathon-2026-december.md>)列出九项要求。验收以 **2026-12-31 23:59** 的公开仓库快照为准，安排在 **2027 年 1 月第一周**；审核通过者无需再填表。下列历史提交仅供对照。

**使用候选源码包时**，解压后进入含有 `moon.mod` 的 `MoonRipple` 目录，跳过下面的 Git 命令，直接从 `moon version --all` 开始。包中已包含依赖边计数修复。

**使用公开仓库时**，在空目录执行下面的命令。默认检出公开分支的最新提交，可能与候选包不同。要对照 [0.3.3](https://github.com/ximo-156/MoonRipple/commit/49b332709c2d33a81673877d65371a189ae5af3f)，先设置 `REV=49b332709c2d33a81673877d65371a189ae5af3f`。

```sh
git clone https://github.com/ximo-156/MoonRipple.git
cd MoonRipple
git checkout --detach "${REV:-HEAD}"
git rev-parse HEAD
```

在源码根目录打开终端，依次执行构建和演示命令。后面的步骤会用到本终端中设置的 `BIN`。

```sh
moon version --all
python3 tests/check_toolchain_test.py
python3 tests/check_toolchain.py
moon update
moon check --target native
moon test --target native
moon build --target native
BIN="$PWD/_build/native/debug/build/cmd/impact/impact.exe"
```

## 2. 改动同一个库，哪些包会运行？

`--file` 声明相对于[示例工作区](<../examples/workspace-demo/moon.work>)的改动路径，无需编辑文件。先输出 JSON 计划，再分别执行选测和全量回退。

```sh
"$BIN" plan --file shared/shared.mbt --format json examples/workspace-demo
"$BIN" plan --file shared/shared.mbt --run examples/workspace-demo
"$BIN" plan --file moon.work --run examples/workspace-demo
```

| 步骤 | 应观察到的结果 |
| --- | --- |
| 仅规划 | `advisory` 为 `true`，`strategy` 为 `related`。`inventory` 有四个包，`tests` 只有 `app`、`app/testonly` 和 `shared`。此时尚未运行测试。 |
| 执行选测 | 一次 `moon test` 运行三个包，3 项通过。`isolated` 和共享库没有已声明的依赖关系。 |
| 声明工作区清单变化 | `strategy` 为 `full`，原因包含 `global-input-changed: moon.work`。工作区成员可能变化，运行器不带包过滤器，4 项通过。 |

在第一步的 `traces` 中，`shared` 是改动所属包。[包图算法](<../impact_moonbit.mbt#L833-L913>)沿反向依赖做广度优先遍历，记录首次到达每个包的父边，只选择含测试的包。对照 [CLI 回归断言](<../tests/impact_integration.py#L521-L546>)，可以核对两条路径的最后一条边。

- `shared → app` 标为 `imports`，对应[普通导入](<../examples/workspace-demo/app/moon.pkg>)。
- `shared → app/testonly` 标为 `test-imports`，对应[测试专用导入](<../examples/workspace-demo/app/testonly/moon.pkg>)。这个包仅在[测试](<../examples/workspace-demo/app/testonly/observe_test.mbt>)中调用共享库，忽略测试导入就会漏选。

历史版本 0.3.3（`49b3327`）将这两条边按被导入的包合并计数，显示 `counts.edges = 1`。当前源码[按全图导入边求和](<../impact_moonbit.mbt#L1019>)，应显示 `2`，选中的包不变。该修复在[变更日志](<../CHANGELOG.zh-CN.md>)中列为未发布，不能由[本地版本号](<../moon.mod>)推断 Mooncakes 已包含修复。可在构建后执行 `python3 tests/impact_integration.py --binary "$BIN"` 检查当前版本的 CLI 输出。

## 3. 让测试失败，核对选测有没有漏掉用例

[真实运行器回归](<../tests/impact_moonbit_smoke.py>)会新建临时工作区，用 `moon test --outline` 核对含测试的包，再把共享库的返回值从 `42` 改为 `41`。测试代码和清单保持原样。每次使用新的报告目录，便于保留原始输出。

```sh
OUT=$(mktemp -d) &&
  python3 tests/impact_moonbit_smoke.py --binary "$BIN" --report "$OUT/smoke.json" &&
  printf 'Report: %s\n' "$OUT/smoke.json"
```

| 阶段 | 直接全量运行 | MoonImpact 选测 | MoonImpact 全量回退 |
| --- | --- | --- | --- |
| 修改前 | 8 项通过 | 7 项通过 | 未运行 |
| 修改后 | 8 项中有 6 项失败 | 7 项中相同的 6 项失败 | 8 项中相同的 6 项失败 |
| 按原始字节恢复后 | 8 项通过 | 7 项通过 | 未运行 |

脚本逐项比较失败用例的标识，包括同行内联测试、两种文档测试和三种插值字节串场景。故障期间两次 MoonImpact 执行都应退出 `1`。所有断言通过后，脚本打印 `PASS` 并退出 `0`，报告中 `status` 为 `passed`，`restored` 为 `true`。这次对照只覆盖上述样例。未声明的依赖可能无法从清单推断，实际项目仍需定期跑完整套件。

## 4. 可选演示：用真实 Vitest 验证样式表依赖

准备好 Node.js、pnpm 和已安装的 Vitest。将 `VITEST_DIR` 设为包含 `vitest.mjs` 的绝对目录。脚本在临时目录中复制[演示项目](<../examples/impact-demo/README.zh-CN.md>)，不会安装依赖或修改原项目。

```sh
python3 tests/impact_vitest_smoke.py --binary "$BIN" \
  --vitest-dir "${VITEST_DIR:?请先设置 Vitest 安装目录}"
```

12 月 13 日用 Node.js 22.22.0、pnpm 10.24.0 和 Vitest 3.2.6 复测通过。`src/theme.css` 由测试直接读取，MoonImpact 通过 `read-root` 选中 `test/theme.test.ts`，1 项通过。同一示例中，`vitest related` 输出 `No test files found`。

`src/fees.ts` 变更选中两个测试文件，3 项通过。将计费函数改为恒定返回 `0` 后，选测的 3 项中有 2 项失败，全量回退的 4 项中也有 2 项失败。[脚本](<../tests/impact_vitest_smoke.py#L64-L86>)检查了选测列表、策略和退出码，未逐项比较失败用例标识。

## 2026 年 12 月 13 日的本地复验

在 Debian 12 x86-64 上使用 `moon 0.1.20261126` 和 `moonc v1.0.0-rc1+3c0520448`，分别验证了 `49b3327` 和基于该提交的边数修复版。两版均通过 589 项原生测试、53 项 MoonImpact CLI 测试、15 项 C 桥接测试、6 项语料验证脚本测试和 6 项本仓库稳定性检查。原生检查和构建有警告，均为 0 个错误。

把新增断言单独应用到旧实现，工作区报告 `1` 条边，预期 `2` 条。[菱形依赖图](<../impact_moonbit_diversity_wbtest.mbt#L33-L61>)报告 `3` 条，预期 `4` 条。应用修复后，即使只改动菱形顶端的包、仅选中该包，报告仍能正确统计全图的 `4` 条边。

[实测摘要](<../tests/results/moonimpact-smoke-2026-12-13.json>)保留了基线提交、修复涉及的源码及测试文件的 Git 对象 ID、二进制 SHA-256、工作区依赖链和故障用例标识。`workspace_demo` 对应第 2 步，`smoke` 对应第 3 步。两版的故障对照结果逐项一致，摘要只列一份共同结果。要查看每次运行的原始输出，按第 3 步生成完整报告。

`js_verification` 记录了用修复版源码重新构建后进行的第 4 步和独立的外部项目检查。在 [wot-lynx-ui 固定提交](https://github.com/ximo-156/wot-lynx-ui/tree/192557ad41ac95b3d09be9cfe8b510e6872bc2da) 上，[稳定性脚本](<../tests/impact_stability.py>)的变更输入抽样、异常输入和 Git 输入检查通过。运行在第 4 项中断，6 项中只有 3 项有结果。该脚本只检查计划，不运行外部项目的测试。

## 十二月改动与依据

[十一月基线](https://github.com/ximo-156/MoonRipple/tree/012d2a8bdac223359240b339fd6361013d049a8f)已支持跨模块选测。十二月的改动集中在测试发现和解释选测原因，具体版本见[变更日志](<../CHANGELOG.zh-CN.md>)。

| 实现提交 | 行为变化 | 如何核对 |
| --- | --- | --- |
| [12 月 4 日 · 1abc8bf](https://github.com/ximo-156/MoonRipple/commit/1abc8bfec1ee7b8a62c88565a7ef36bc94d79a04) | 识别同一行分号后的测试，以及不同长度、大小写和空白形式的文档围栏。 | [测试发现回归](<../impact_moonbit_inventory_wbtest.mbt#L38-L86>) |
| [12 月 8 日 · fff558b](https://github.com/ximo-156/MoonRipple/commit/fff558b5b69dbf298ef2e4b101a0c0988a461d81) | 修复插值字节串中嵌套引号与括号遮蔽后续测试的问题。 | [下游包选测回归](<../impact_moonbit_inventory_wbtest.mbt#L115-L149>)和第 3 步的故障对照 |
| [12 月 12 日 · a74ba01](https://github.com/ximo-156/MoonRipple/commit/a74ba01f1aa92eb7b9d496daa68bb48b609c0804) | 区分普通导入和 `for "test"`、`for "wbtest"` 测试导入，保留原有选测集合。 | 第 2 步中两条不同的依赖边 |

可继续查看[测试发现逻辑](<../impact_moonbit_inventory.mbt>)、[插值字节串的词法处理](<../moonbit_lex.mbt#L161-L198>)、[CLI 全量与选测分支](<../cmd/impact/main.mbt#L141-L175>)、[完整测试说明](<../tests/README.zh-CN.md>)及[第三方许可声明](<../THIRD_PARTY_NOTICES.zh-CN.md>)。
