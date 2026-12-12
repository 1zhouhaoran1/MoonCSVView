# MoonCSVView · CSV / TSV 终端浏览与筛选

不用打开电子表格，就能预览 CSV 或 TSV、按列查找订单和导出需要的字段。带引号的逗号、跨行备注和中文都会按记录处理，终端预览不会把一个单元格拆成多条记录。

## 运行示例

模块 `1zhouhaoran1/csvview`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令，输出重定向请使用新路径。

```sh
moon run cmd/main -- view examples/orders.csv --limit 3
moon run cmd/main -- browse examples/orders.csv --limit 2
moon run cmd/main -- export examples/orders.csv --in city --search 杭州 --column order --column note
moon run cmd/main -- view examples/scores.tsv --column name --column score
moon run cmd/main -- browse examples/orders.csv --rescan --limit 2 --in item --column order
moon run cmd/main -- export examples/orders.csv --stream --search tea --in item --column order
```

交互浏览时依次输入 `n`、`p`、`/tea`、`q`，可以翻页、返回、筛选和退出。第三条导出订单 A101 和 A103，只保留订单号和备注两列。 第五条启用低内存翻页，输入 `/tea` 可以仅按商品名查找并只显示订单号。第六条将所有匹配的订单号分批写到标准输出。

## 行为与边界

- `.tsv` 自动采用制表符。`--tsv` 可手动指定，`--no-header` 生成 `c1`、`c2` 等列名，`view` 和 `export` 支持以 `-` 读取标准输入。输入应为 UTF-8，可带 BOM。
- `--in` 指定搜索列，`--ignore-case` 忽略大小写，重复 `--column` 可自定义输出顺序。先筛选再投影，查找字段可从结果中省略。`--offset` 从 0 开始，`--width` 控制每列展示宽度。`export` 导出所有匹配记录和表头。
- `view` 逐块读取，保留当前窗口和未读完的记录，扫描到结尾以得到精确总数并检查列宽。`browse` 默认把文件和筛选结果留在内存中。加 `--rescan` 后每次翻页或搜索都会重新读取文件，可降低大文件的内存占用。`browse` 的标准输入留给键盘命令。
- 普通 `export` 会完整读取并校验后再输出。`export --stream` 分批导出，适合大文件。文件尾部有错误时，前面的记录可能已经写出。需要完整结果时请检查退出码并先写入新的临时文件。
- 每条记录的列数须一致。预览会转义换行和控制字符，复杂组合字符的显示宽度采用近似值。导出保留原有字段值，包括可能被表格软件当作公式的文本。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

基于 Python 标准库 `csv` 和固定种子生成 240 条含换行、制表符、引号和多语言字符的记录。验证脚本还比较缓存与重读模式的交互输出、超长跨块字段、流式导出、列投影和格式错误。只需 Python 3。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

要对照 Windows 原生可执行文件，可再运行以下两条命令。其他系统使用本机生成的可执行文件路径。

```powershell
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/main/main.exe
```

## 参考与许可

格式参考 [RFC 4180](https://www.rfc-editor.org/rfc/rfc4180) 和 [Python csv](https://docs.python.org/3/library/csv.html)。终端工作流参考 [csvlens](https://github.com/YS-L/csvlens)。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
