# mecari-zig

[Google Mecari](https://github.com/google/mecari) 的原生 Zig 推理库和命令行工具。输入日文 UTF-8 文本，输出分词、假名读音，以及可选的音高短语边界和下降位置。直接读取官方 FlatBuffers 模型，运行时只依赖 Zig 标准库。

## 快速使用

使用 Zig 0.17.1 构建。下载脚本依赖 Bash、curl、xz 和 shasum，按 [models-20261212](https://github.com/google/mecari/releases/tag/models-20261212) 下载五个模型，校验解压后的 SHA-256。已有模型时可以直接指定路径。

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

单元测试无需下载模型。集成测试检查真实模型的加载、字节偏移、结果生命周期和错误恢复。最后一条命令使用已构建的 CLI 和五个模型，逐字节对比 162 句原生 C++ 输出，基准文件保存在 `test/golden/`。

在支持上游 Bazel 工具链的主机上，可从本地上游仓库构建对拍程序。脚本从指定提交导出临时目录，保留原仓库不动。

```sh
bash tools/reference.sh ../mecari
python3 tools/compare.py --reference .local/ref --extended
python3 tools/compare.py --reference .local/ref --extended --repeat 5 --rounds 5 --min-speedup 1
```

`--extended` 增加 500 句模板组合和 432 句数字量词组合。可在命令末尾传入自己的逐行 UTF-8 语料文件，或用 `--model prons_pitch` 单独检查某个模型。任何输出差异、计时中的词数不一致，或速度低于指定倍数，都会令命令失败。

## 本机实测

2026-12-15，Apple M3，macOS 27.0.1，单线程。Zig 0.17.1 采用 `ReleaseFast`。基线为 [Mecari 8c688b8](https://github.com/google/mecari/tree/8c688b865ea15adec1c7d8a7454d5dee6aa8ea95) 和 `tools/reference.cc`，使用 Apple Clang 21 原生编译，主要选项为 `-std=c++20 -O3 -DNDEBUG -funsigned-char -fsized-deallocation`。本机没有 Bazel，实测用临时构建目录生成依赖代码并适配 Gloop 平台检查、状态报告和内存分配。上游推理源码保持原样。上面的 Bazel 构建脚本未在此 macOS 环境运行。

五个模型各 1,094 句，5,470 组的表记、读音和可用的片段音高标记全部一致。每次启动先完整预热一遍，然后循环五遍。两版交替先后顺序，各跑五轮，表中为每轮平均耗时的中位数。推理包含规范化、候选生成、路径搜索及对应模型的音高计算。两版都跳过文本输出，Zig 仍构造公开 API 的结果。初始化单独从模型字节已在内存时计时，文件读取和进程启动不计入。

| 模型 | C++ µs/句 | Zig µs/句 | 推理加速 | Zig 句/秒 | C++ 初始化 ms | Zig 初始化 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| readings | 127.06 | 52.36 | 2.43× | 19,099 | 16.85 | 0.69 |
| prons | 134.03 | 52.94 | 2.53× | 18,890 | 17.83 | 0.69 |
| tenji | 139.72 | 52.98 | 2.64× | 18,875 | 4.72 | 0.58 |
| readings_pitch | 352.58 | 174.09 | 2.03× | 5,744 | 21.36 | 1.22 |
| prons_pitch | 380.01 | 166.25 | 2.29× | 6,015 | 21.63 | 1.22 |

词典沿 MARISA LOUDS 位图遍历，权重通过 Elias–Fano 高位定位，再核对低位指纹并读取量化码本。两者共用按 64 位分块的 rank/select 索引，避免展开全部词典节点和浮点权重。实际速度取决于输入长度、脚本、缓存状态和硬件。

## 范围和已知差异

本项目覆盖五个发布模型的推理流程。尚未移植上游的训练、语料对齐与转换工具和 Web 演示。测试集以短句为主，包含大量模板生成的句子。未覆盖的金额、日期、量词组合，以及复杂 Unicode、非拉丁文字转写和生僻外文词可能与 C++ 有差异。外文预测包含英语字母拼读、罗马字转写和嵌入式 G2P 模型的路径搜索，尚缺完整 ICU 转写和上游的受约束回退搜索。

`src/data` 内置文本处理所需的数据。重建四张 Unicode 表可从仓库根目录运行 `python3 tools/tables.py`，需相邻的 `../mecari` 源码、C++20、pkg-config 和 ICU。本次生成使用 Python 3.14.3 的 Unicode 16.0 数据和 ICU 79.1。许可证和来源见 [LICENSE](LICENSE) 和 [NOTICE](NOTICE)。
