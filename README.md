# MoonCSVView · CSV / TSV 终端浏览与筛选

不用打开电子表格，就能预览 CSV 或 TSV、按列查找订单和导出需要的字段。带引号的逗号、跨行备注和中文都会按记录处理，终端预览不会把一个单元格拆成多条记录。

## 运行示例

模块 `1zhouhaoran1/csvview`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令。

```sh
moon run cmd/main -- view examples/orders.csv --limit 3
moon run cmd/main -- browse examples/orders.csv --limit 2
moon run cmd/main -- export examples/orders.csv --in city --search 杭州 --column order --column note
moon run cmd/main -- view examples/scores.tsv --column name --column score
```

交互浏览时依次输入 `n`、`p`、`/tea`、`q`，可以翻页、返回、筛选和退出。第三条导出订单 A101 和 A103，只保留订单号和备注两列。

## 行为与边界

- `.tsv` 自动采用制表符。`--tsv` 可手动指定，`--no-header` 生成 `c1`、`c2` 等列名，`view` 和 `export` 支持以 `-` 读取标准输入。输入应为 UTF-8，可带 BOM。
- `--in` 指定搜索列，`--ignore-case` 忽略大小写，重复 `--column` 可自定义输出顺序。先筛选再投影，查找字段可从结果中省略。`--offset` 从 0 开始，`--width` 控制每列展示宽度。`export` 导出所有匹配记录和表头。
- 预览会转义换行和控制字符，单元格宽度对复杂组合字符采用近似值。数据完整载入内存，要求每行列数相同。导出保持字段原值，包含可能被表格软件解释为公式的文本。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

验证脚本以 Python 标准库 `csv` 为对照，用固定种子生成 240 条包含换行、制表符、引号和多语言字符的记录，检查读写、投影、管道输入和翻页。只需 Python 3。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

## 参考与许可

格式参考 [RFC 4180](https://www.rfc-editor.org/rfc/rfc4180) 和 [Python csv](https://docs.python.org/3/library/csv.html)。终端工作流参考 [csvlens](https://github.com/YS-L/csvlens)。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
