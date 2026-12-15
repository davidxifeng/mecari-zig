# mecari-zig

[Google Mecari](https://github.com/google/mecari) 的原生 Zig 推理库和命令行工具。输入日文 UTF-8 文本，输出分词、假名读音，以及可选的音高短语边界和下降位置。直接读取官方 FlatBuffers 模型。词典查询、候选生成、解码和音高预测均在 Zig 中执行。

## 快速使用

使用 Zig 0.17.1 构建并链接 libc。遇到需要 Unicode 大小写折叠或转写的未知词时，分析器按需加载 ICU，macOS 使用系统的 libicucore，Linux 需要安装 libicui18n 运行库。没有可用的 ICU 时，这类输入会返回 `error.IcuUnavailable`。每个分析器独立复用自己的 ICU 转写器。

下载脚本依赖 Bash、curl、xz 和 shasum，按 [models-20261212](https://github.com/google/mecari/releases/tag/models-20261212) 下载五个模型，校验解压后的 SHA-256。已有模型时可以直接指定路径。

```sh
zig build -Doptimize=ReleaseFast
bash tools/models.sh
printf '東京都に行きます。\n' | zig-out/bin/mecari models/mecari_readings_pitch.bin
```

```text
東京	とうきょう	とうきょう^3
都	と	と>0
に	に	に>0
行き	いき	いき^0
ます	ます	ます>1
。	sil-m	sil-m
EOS
```

每行输入独立分析，输出前两列为表记和完整读音。音高模型会追加各片段的读音。小帽号 `^` 表示开始新短语，`>` 表示延续，数字表示该片段第几个音拍后下降，0 表示该片段没有下降。每句以 `EOS` 结束。命令行的单行输入缓冲区为 64 KiB。

| 模型 | 「東京」 | 用途 |
| --- | --- | --- |
| `readings`、`readings_pitch` | とうきょう | 注音 |
| `prons`、`prons_pitch` | とーきょー | 口语发音、语音合成前处理 |
| `tenji` | とーきょー | 盲文转换前的假名读音 |

## Zig API

包导出模块 `mecari`。添加包依赖后，在调用方的 `build.zig` 里用 `exe.root_module.addImport("mecari", b.dependency("mecari", .{ .target = target, .optimize = optimize }).module("mecari"))` 导入。

```zig
const std = @import("std");
const mecari = @import("mecari");

pub fn main(init: std.process.Init) !void {
    const allocator = std.heap.page_allocator;
    var model = try mecari.Model.load(allocator, init.io, "models/mecari_readings_pitch.bin");
    defer model.deinit();

    var analyzer = mecari.Analyzer.init(allocator, &model);
    defer analyzer.deinit();
    const result = try analyzer.analyze("東京都に行きます。");
    for (result.tokens) |token| {
        std.debug.print("{s}\t{s}\n", .{ token.surface, token.pronunciation });
    }
}
```

- `Model.load` 持有文件内容。已有内存映射或字节切片时可用 `Model.init(allocator, bytes)`，调用方需保证字节在 `model.deinit()` 前有效且不变。请使用可信模型。
- 多个线程可以共享一个初始化后的只读模型。每个线程各自持有一个 `Analyzer`。它复用临时内存，下一次调用 `analyze` 或释放分析器后，前一次结果失效。需长期保存时请复制所需字段。
- `result.normalized[token.start..token.end]` 等于 `token.surface`。偏移以规范化文本的 UTF-8 字节为单位。`token.parts` 保存读音片段，每个片段的 `accent` 可为空。
- `mecari.Moras{ .rest = pronunciation }` 可迭代音拍。例如「きょう」依次返回「きょ」「う」。

## 验证

```sh
zig build test
zig build integration
python3 tools/compare.py
```

单元测试无需下载模型，包含从上游提取的 79 个默认罗马字转换样例。集成测试使用真实模型检查字节偏移、结果生命周期、错误恢复、特殊表记类型、读音片段和外文转写。最后一条命令使用已构建的 CLI 和五个模型，逐字节对比 525 条固定输入的 C++ 输出，基准文件保存在 `test/golden/`。

固定集包含 40 条早期回归样例（`test/parity.txt`）、从上游测试中提取的输入（`test/upstream.txt`，142 条中有 2 条已在原集合中），以及自然句、金额、分数、网址、多语种文字等（`test/behavior.txt`）。上游测试输入通过完整的纯文本分析入口对拍。

在支持上游 Bazel 工具链的主机上，可从本地上游仓库构建对拍程序。脚本从指定提交导出临时目录，保留原仓库不动。

```sh
bash tools/reference.sh ../mecari
python3 tools/compare.py --reference .local/ref --extended
python3 tools/compare.py --reference .local/ref --extended --repeat 2 --rounds 3 --min-speedup 1
```

`--extended` 增加 500 句模板组合、432 句数字量词组合、400 个合成外文词，以及时间、日期、金额各 75 条。随机种子为 615。可在命令末尾传入自己的逐行 UTF-8 语料文件，或用 `--model prons_pitch` 单独检查某个模型。任何输出差异、计时中的词数不一致，或速度低于指定倍数，都会令命令失败。

## 本机实测

2026-12-15，Apple M3，macOS 27.0.1，单线程。Zig 0.17.1 采用 `ReleaseFast`。基线为 [Mecari 8c688b8](https://github.com/google/mecari/tree/8c688b865ea15adec1c7d8a7454d5dee6aa8ea95) 和 `tools/reference.cc`，使用 Apple Clang 21 原生编译，主要选项为 `-std=c++20 -O3 -DNDEBUG -funsigned-char -fsized-deallocation`。本机没有 Bazel，实测用临时构建目录生成依赖代码并适配 Gloop 平台检查、状态报告和内存分配。上游推理源码保持原样。上面的 Bazel 构建脚本未在此 macOS 环境运行。

五个模型各 2,082 条输入，共 10,410 组。对拍逐字节检查分词表记、完整读音、音高模型的片段读音和标记，以及句尾 EOS。所有输出一致。每次启动先完整预热一遍，然后循环两遍。两版交替先后顺序，各跑三轮，表中为每轮平均耗时的中位数。推理包含规范化、候选生成、路径搜索及对应模型的音高计算。两版都跳过文本输出，Zig 仍构造公开 API 的结果。初始化单独从模型字节已在内存时计时，文件读取和进程启动不计入。

| 模型 | C++ µs/句 | Zig µs/句 | 推理加速 | Zig 句/秒 | C++ 初始化 ms | Zig 初始化 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| readings | 202.98 | 93.20 | 2.18× | 10,730 | 16.43 | 0.73 |
| prons | 185.36 | 92.04 | 2.01× | 10,865 | 16.70 | 0.72 |
| tenji | 96.66 | 38.80 | 2.49× | 25,772 | 4.94 | 0.67 |
| readings_pitch | 385.17 | 209.39 | 1.84× | 4,776 | 23.54 | 1.23 |
| prons_pitch | 382.74 | 199.89 | 1.91× | 5,003 | 22.35 | 1.38 |

词典沿 MARISA LOUDS 位图遍历，权重通过 Elias–Fano 高位定位，再核对低位指纹并读取量化码本。两者共用按 64 位分块的 rank/select 索引，避免展开全部词典节点和浮点权重。实际速度取决于输入长度、脚本、缓存状态和硬件。

## 兼容范围

对拍目标是上游 `NormalizeAndRewrite`、普通文本 `Analyze` 及音高模型 `PredictAccents` 的组合。五个模型共用默认的输入规范化。数字处理会生成相互竞争的日期、时间、分数和比例等候选，货币和时区数据来自模型。外文处理中，罗马字规则、模型预测和 ICU 转写按覆盖情况依次尝试。模型的最高分罗马字路径无法转换时，会进行带约束的回退搜索。逐字母拼读与整词读音可以同时参与打分。

验证范围为上述输入在这五个发布模型上的最终输出。对拍器没有比较每条候选路径、浮点分数、未输出的词典字段或错误码。复杂 Unicode 组合、非常规的数字和网址写法以及不同 ICU 版本仍可能产生差异。Zig 提供自己的 API。上游的人工标注约束、训练、语料对齐与转换工具和 Web 演示不在本库范围内。

`src/data` 内置文本处理所需的数据。重建六张 Unicode 表可从仓库根目录运行 `python3 tools/tables.py`，需相邻的 `../mecari` 源码、C++20、pkg-config 和 ICU。本次生成使用 Python 3.14.3 的 Unicode 16.0 数据和 ICU 79.1。许可证和来源见 [LICENSE](LICENSE) 和 [NOTICE](NOTICE)。
