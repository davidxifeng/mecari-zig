# mecari-zig

[Google Mecari](https://github.com/google/mecari) 的原生 Zig 推理库和命令行工具。输入日文 UTF-8 文本，输出分词、假名读音，以及可选的音高短语边界和下降位置。直接读取官方 FlatBuffers 模型。词典查询、候选生成、解码和音高预测均在 Zig 中执行。

## 快速使用

使用 Zig 0.17.1 构建，链接 libc 和 libunibreak。外文模型使用 libunibreak 切分字素簇。macOS 可运行 `brew install pkgconf libunibreak`。Linux 需要提供 `libunibreak` 的开发包和 `pkg-config`。

分析器按需加载 ICU，处理 NFC、NFKC、大小写折叠和外文转写。macOS 使用系统的 libicucore，Linux 需要 libicui18n 运行库。找不到 ICU 时，依赖它的输入会返回 `error.IcuUnavailable`。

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

每行输入独立分析，输出前两列为表记和完整读音。音高模型会追加各片段的读音。小帽号 `^` 表示开始新短语，`>` 表示延续，数字表示该片段第几个音拍后下降，0 表示该片段没有下降。每句以 `EOS` 结束。没有可达路径时，结果为空，命令行只输出 `EOS`。命令行的单行输入缓冲区为 64 KiB。

| 模型 | 「東京」 | 用途 |
| --- | --- | --- |
| `readings`、`readings_pitch` | とうきょう | 注音 |
| `prons`、`prons_pitch` | とーきょー | 口语发音、语音合成前处理 |
| `tenji` | とーきょー | 盲文转换前的假名读音 |

## Web 演示与 HTTP API

准备好上面的五个模型后，在仓库根目录启动服务，打开 [http://127.0.0.1:8080/](http://127.0.0.1:8080/)。

```sh
zig build web -Doptimize=ReleaseSafe
# 也可以直接运行 zig build 安装的二进制，依次指定端口和模型目录
zig-out/bin/mecari-web 9000 ./models
```

页面默认分析「明日は東京に行きます。」。示例库提供 24 句话，可按分类筛选。点击例句会立即分析，点击词元可查看片段、类别、音拍和字节范围。在「模型对比」中可同时查看五种输出。「API 文档」会根据当前输入和模型生成 cURL、Zig 和命令行示例。

网页资源嵌入可执行文件。服务只监听本机回环地址，启动时加载全部模型。浏览器将输入发送给同源 Zig 服务，推理无需 WebAssembly。音调图根据短语起点和下降位置画出高低音示意，无法表示实际语音的基频曲线。

```sh
curl http://127.0.0.1:8080/api/models
curl http://127.0.0.1:8080/api/analyze \
  -H 'Content-Type: application/json' \
  -d '{"text":"東京都に行きます。","model":"readings_pitch"}'
```

- `GET /api/models` 返回模型列表和输入长度上限。每个模型包含 `id`、`output` 和 `has_pitch`。
- `POST /api/analyze` 接收 JSON 对象。`text` 为必填字符串，最多 500 个 Unicode 码点，整个请求体上限为 16 KiB。`model` 可选，默认为 `readings_pitch`，可用值见模型列表。
- 响应包含 `model`、`output`、`has_pitch`、`normalized` 和 `tokens`。词元及片段与下方 Zig API 一致，片段额外包含 `moras` 音拍数组。没有音调时 `accent` 为 `null`。
- 错误以 `{"error":"错误名"}` 返回。请求参数错误为 400，超过长度限制为 413，媒体类型错误为 415，分析错误为 422，缺少 ICU 为 503。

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

- `Model.load` 从当前目录读取模型。有打开的 `std.Io.Dir` 时，可用 `Model.loadFromDir(allocator, io, dir, path)`。两者都由模型持有文件内容。已有内存映射或字节切片时可用 `Model.init(allocator, bytes)`，调用方需保证字节在 `model.deinit()` 前有效且不变。请使用可信模型。
- 多个线程可以共享一个初始化后的只读模型。每个线程各自持有一个 `Analyzer`，并在释放模型前先释放分析器。分析器复用临时内存，下一次调用 `analyze` 时（即使调用失败）或释放分析器后，前一次结果失效。
- `result.normalized[token.start..token.end]` 等于 `token.surface`。偏移以规范化文本的 UTF-8 字节为单位。`token.parts` 保存读音片段，每个片段的 `accent` 可为空。单个数字的词元类型为 `INTEGER`，`INTEGER_OR_DIGIT` 仅用于特征打分。
- 用 `var moras = mecari.Moras.init(pronunciation);` 创建音拍迭代器。对「きょう」调用 `moras.next()` 会依次返回「きょ」「う」和 `null`。用 `{f}` 格式化 `Accent` 可输出与命令行相同的标记，如 `^3`、`>0`。

需要跨调用保留完整结果时，在下一次分析前调用 `result.clone(allocator)`。返回的 `OwnedResult` 持有独立副本，释放分析器和模型之后仍可通过 `saved.value` 读取。

```zig
var saved = try result.clone(allocator);
defer saved.deinit();
_ = try analyzer.analyze("次の文です。");
std.debug.print("{s}\n", .{saved.value.normalized});
```

## 推理范围

对应 [Mecari 8c688b8](https://github.com/google/mecari/tree/8c688b865ea15adec1c7d8a7454d5dee6aa8ea95) 的 `NormalizeAndRewrite`、普通文本 `Analyze` 和音高模型的 `PredictAccents`。支持上述五个模型使用的 MJL0 和 MJLL 格式，节点特征版本为 3，音高特征版本为 2。人工标注约束、训练和语料工具不在本库范围内。Web 演示使用公开的推理结果，未提供上游演示中的候选词图和音调解码格。

| 上游模块 | Zig 源码 |
| --- | --- |
| 推理接口、结果与内存管理 | [root](src/root.zig) |
| 模型加载、词典及量化权重索引 | [model](src/model.zig)、[binary](src/binary.zig)、[trie](src/trie.zig)、[bitmap](src/bitmap.zig)、[hash](src/hash.zig) |
| 输入规范化、字符属性和网址识别 | [text](src/text.zig)、[icu](src/icu.zig)、[url](src/url.zig) |
| 数字切分、数词、日期、时间和金额 | [numeric_spans](src/numeric_spans.zig)、[numbers](src/numbers.zig)、[time](src/time.zig)、[money](src/money.zig) |
| 罗马字解析、外语转写及受约束的 A* 搜索 | [romaji](src/romaji.zig)、[foreign](src/foreign.zig) |
| 词图构造、未知词、量词连读、节点特征与 Viterbi 解码 | [lattice](src/lattice.zig)、[counter](src/counter.zig)、[features](src/features.zig) |
| 音高特征、状态转移和短语解码 | [pitch](src/pitch.zig) |

## 验证

```sh
zig build test
# 集成测试需要先下载模型
zig build integration
```

移植时用五个官方模型与上游 C++ 做了以下对比。

- 133,850 条输入共 669,250 组，标准输出逐字节一致，含分词、读音和两个音高模型的片段读音、短语起点及下降位置。
- 其中 14,413 条另行核对了规范化文本、网址标签、候选、前驱约束、非零特征贡献、节点分数和最终路径。浮点比较的相对容差为 `1e-6`，特征贡献和节点总分的绝对容差分别为 `1e-7` 和 `1e-5`。
- 追加 11,284 条外文、组合符、时间和金额输入，对比输出及无效小数的拒绝行为。两个音高模型还各测了 1,200 条带问号和括号的文本。

这些结果只覆盖所测模型与输入。不同 ICU 版本、未测输入和错误接口仍可能有差异。

`src/data` 内置四张 Unicode 属性表。重建时需相邻的 `../mecari` 源码、C++20 编译器、Python 3、pkg-config 和 ICU 开发包。在仓库根目录运行 `python3 tools/tables.py`。当前表由 ICU 79.1 生成。许可证和来源见 [LICENSE](LICENSE) 和 [NOTICE](NOTICE)。
