# MoonCSVView · CSV / TSV 终端浏览与筛选

在终端核对订单，按城市查找，再导出配送员需要的订单号和备注。筛选可以用隐藏列，预览会把跨行备注显示为 `\n`，导出时保留字段中的换行、逗号和引号。

[Mooncakes 模块](https://mooncakes.io/docs/1zhouhaoran1/csvview) · [源码与示例](https://github.com/1zhouhaoran1/MoonCSVView) · [公共接口](https://github.com/1zhouhaoran1/MoonCSVView/blob/main/pkg.generated.mbti)

## 0.2.0 新增组合筛选和分组计数

在仓库根目录运行以下命令。命令行支持 Wasm 和原生后端，`moon run cmd/main -- --version` 可查看版本。

```sh
moon run cmd/main -- export examples/orders.csv --where city eq 杭州 --where item eq pen --record-column source --column order --column note
```

筛选杭州的笔类订单，保留原始记录号，得到一条结果。

```csv
source,order,note
4,A103,"blue ""ink"""
```

`--record-column source` 在结果首列写入逻辑记录号。A102 的备注虽然跨行，整条订单仍算一条记录，所以下一条 A103 是第 4 条。表头计作第 1 条，使用 `--no-header` 时第 1 条就是数据。新列名不能与输入列重名，分页和筛选不会让记录重新编号。

### 同时限定多列或数值范围

每个 `--where 列名 操作符 值` 添加一个条件。所有条件和 `--search` 都要满足才算匹配，筛选列可以不出现在结果里。例如，下面的命令会找出数学成绩不低于 90 分、低于 95 分的学生，得到林（91 分）。

```sh
moon run cmd/main -- view examples/scores.tsv --where subject eq math --where score ge 90 --where score lt 95 --column name --column score
```

| 操作符 | 匹配方式 |
| --- | --- |
| `eq`、`ne` | 文本相等、不相等。编号 `001` 和 `1` 保持不同 |
| `contains`、`prefix`、`suffix` | 包含、以指定文字开头、以指定文字结尾 |
| `lt`、`le`、`gt`、`ge` | 十进制小于、小于等于、大于、大于等于 |

文本保留首尾空格，`--ignore-case` 同时作用于文本条件和搜索。`--exact` 只影响 `--search` 和交互搜索。数值比较直接比较数字位，支持正负号和小数点，忽略首尾空白。空值、非数字、科学计数法和含千分位分隔符的单元格不参与数值匹配。传入无效的比较阈值会报错。

### 按筛选条件计数

```sh
moon run cmd/main -- count examples/orders.csv --where city eq 杭州
moon run cmd/main -- count examples/orders.csv --by city
moon run cmd/main -- count examples/scores.tsv --where score ge 90 --by subject --output-format csv
```

第一条只输出 `2`。第二条按城市首次出现的顺序输出下表。第三条按科目统计 90 分及以上的人数，并把 TSV 转为 CSV。

```csv
city,count
杭州,2
上海,2
成都,1
北京,1
```

重复 `--by` 可按多列组合分组，各组按字段原值区分。计数列默认名为 `count`，重名时追加下划线。零匹配时普通计数输出 `0`，分组计数只输出表头。两种方式都会先校验全部记录。普通计数只保留解析批次，分组计数还要保存每个不同的分组及其计数。

## 从订单生成配送清单

用 `view` 核对订单，并选择要交给配送员的列。

```sh
moon run cmd/main -- view examples/orders.csv --limit 3
moon run cmd/main -- view examples/orders.csv --in city --search 杭州 --exact --column order --column note
```

第一条命令中，A102 的备注跨两行，预览时只占一行。第二条命令按城市精确筛选，再按指定顺序显示两列。

```text
order | note
------+------------
A101  | gift, large
A103  | blue "ink"
Rows 1–2 of 2
```

核对后，把结果保存到一个新文件。若同名文件已存在，命令会报错并保留原文件。

```sh
moon run cmd/main -- export examples/orders.csv --in city --search 杭州 --exact --column order --column note --output delivery.csv
```

```csv
order,note
A101,"gift, large"
A103,"blue ""ink"""
```

## 在终端里筛选、跳转和保存

```sh
moon run cmd/main -- browse examples/orders.csv --limit 2 --in city --exact --column order --column note
```

输入 `/杭州`，按回车查看结果，再输入 `w 杭州清单.tsv`，最后输入 `q`。保存会使用当前筛选条件和列顺序，包含所有匹配记录和表头。页码、显示宽度和省略号不会改变文件内容。

| 输入 | 操作 |
| --- | --- |
| `n` 或回车、`p` | 下一页、上一页 |
| `first`、`last` | 首页、末页 |
| `g 41` | 跳到包含第 41 条匹配记录的页，记录从 1 开始计数 |
| `/文字`、`/` | 替换搜索词并返回首页、清除搜索词 |
| `where item eq pen` | 临时添加条件并返回首页 |
| `filters` | 查看启动时的条件、临时条件和搜索词 |
| `undo` | 撤销最近添加的临时条件，保留启动时的 `--where` |
| `w 文件路径` | 保存到新文件，路径可含空格，无需加引号 |
| `q` | 退出 |

在交互命令中，带空格的列名可用双引号括起，例如 `where "full name" eq Ada Lovelace`。操作符后第一个空格之后的内容都是值，不需要再加引号。`/` 只清除搜索词。条件输入有误时，当前结果和已有条件会保留。

默认浏览会缓存输入和筛选结果，保存时使用缓存。处理大文件可加 `--rescan`，翻页、查找和保存都会重新读取文件。此时若源文件发生变化，结果也可能变化。浏览时标准输入留给键盘命令。

## 成绩表、管道和格式转换

```sh
moon run cmd/main -- export examples/scores.tsv --in subject --search math --exact --column name --column score --output-format csv
moon run cmd/main -- browse examples/orders.csv --rescan --limit 2 --in item --column order
moon run cmd/main -- export examples/orders.csv --stream --search tea --in item --column order
moon run cmd/main -- --help
```

第一条将 TSV 转为 CSV，只输出 Ada（96 分）和林（91 分）。第二条可以用 `/tea` 按商品查找。第三条按批次写出订单号。

- **输入** 支持 UTF-8 和文件开头的 BOM。`.tsv` 文件自动按制表符解析，其他文件默认使用逗号。`--tsv` 可手动指定制表符。`view`、`count` 和 `export` 可用 `-` 读取标准输入。`--no-header` 把第一条当作数据，生成 `c1`、`c2` 等列名。
- **查找** 默认在任意字段中查找子串。`--in` 限定原始列，`--ignore-case` 按小写文本比较，`--exact` 匹配整个字段并保留空格。`--exact --search ""` 可查找空字段。重复使用 `--column` 指定输出顺序。引用缺失列或重名列会报错。
- **分页** `--offset` 从 0 开始跳过匹配记录，`--limit` 每页 1 到 1000 条，默认 20。`--width` 限制单元格宽度，范围 4 到 200，默认 28。复杂组合字符的宽度为近似值。`view` 仅保留当前页、解析批次和未完成记录，仍扫描到末尾以统计总数并校验列数。
- **校验** 引号错误报告从 1 开始的逻辑记录号和列号，跨行字段算在同一条记录内。列数错误报告预期值与实际值。参数错误退出码为 2，数据或文件错误为 1。诊断信息写入标准错误流。

### 选择导出方式

| 方式 | 何时可见 | 内存和磁盘 |
| --- | --- | --- |
| `export` | 校验完成后写入标准输出 | 暂存编码后的匹配结果 |
| `export --stream` | 逐批写入标准输出，遇到后续错误时已有输出无法撤回 | 保留当前批次和未完成记录 |
| `export --output 文件` 或交互命令 `w 文件` | 写入同目录临时文件，校验及写入成功后改为目标文件名 | 需要足够的磁盘空间，不覆盖已有文件 |

文件输出默认按目标的 `.csv` 或 `.tsv` 扩展名决定格式。其他扩展名以及标准输出沿用输入格式。`--output-format csv` 或 `--output-format tsv` 可覆盖默认值。输出使用 UTF-8 和 CRLF 记录分隔符。导出保留单元格原值，包括电子表格软件可能当作公式的文本。

`--output` 写文件时始终分批暂存，搭配 `--stream` 仍会等到校验完成才生成目标文件。异常退出可能留下 `文件名.csvview.part`，重试时不会覆盖它。需要保留已有文件时请使用 `--output`，直接用 shell 的 `>` 重定向可能提前清空目标文件。

## 在 MoonBit 项目中复用

```sh
moon add 1zhouhaoran1/csvview
```

在调用方的 `moon.pkg` 导入 `"1zhouhaoran1/csvview"`。以下测试将跨块的引号字段还原成一条记录，并按未输出的城市列筛选。

```mbt
///|
test "scan a delivery list" {
  let scan = @csvview.Scanner(
    columns=["order", "note"],
    filters=[
      @csvview.Filter("city", Eq, "杭州"),
      @csvview.Filter("note", Contains, "gift"),
    ],
    record_column="source",
  )
  let rows = scan.feed("order,city,note\nA101,杭州,\"gift,")
  rows.append(scan.feed(" large\"\nA102,上海,fragile"))
  rows.append(scan.finish())
  assert_eq(scan.header(), Some(["source", "order", "note"]))
  assert_eq(rows, [["2", "A101", "gift, large"]])
  assert_eq(scan.matched(), 1)
}
```

`Scanner.feed` 接收已解码的字符串，返回本批次选中的数据行。表头由 `header()` 单独提供。读到末尾必须调用一次 `finish()`，以处理最后一条记录和未闭合引号。传入 `offset`、`limit` 后，`matched()` 仍包含窗口外的匹配记录。发生错误后应丢弃当前扫描器。

只需解析记录时可以用 `Decoder`、`parse` 和 `encode`。已有表格可以用 `selector` 绑定列名，再调用 `matches` 或 `project`。`select`、`selector` 和 `Scanner` 都支持 `filters` 和 `record_column`。构造数值条件时，非法阈值会抛出 `FilterError`。解析和选列错误可按 `CsvError` 的 `InvalidQuote`、`WidthMismatch`、`UnknownColumn` 等类型匹配。

## 验证

已使用 MoonBit 1.0.0-rc1 验证。核心库支持 Wasm、Wasm GC、JS 和原生后端。下列对照脚本只使用 Python 3 标准库，日常使用无需 Python。

```sh
moon check --target all --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

对照脚本用 Python `csv` 逐字段检查 240 条固定种子的随机 CSV / TSV 记录，用 `Decimal` 和 `Counter` 核对数值比较与分组。另测 1 万行文件、跨块 UTF-8、两种浏览模式下的筛选与撤销、文件末尾错误和并发创建同名文件。

在 Windows 上验证原生 Release 构建并复测大文件，其他系统请使用本机可执行文件路径。

```powershell
moon test --target native --deny-warn
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/main/main.exe
python tests/benchmark_cli.py --binary ./_build/native/release/build/cmd/main/main.exe
```

基准脚本默认生成 25 万条模拟订单。浏览时每页 20 条，依次看首页、下一页、上一页，再搜索 Berlin。导出时核对全部 5 万个匹配订单号，并另测组合筛选计数和按城市、商品分组。每种模式运行三次，报告耗时中位数，Windows 上还报告峰值工作集的中位数。

## 参考与许可

使用 MoonBit 独立实现。格式参考 [RFC 4180](https://www.rfc-editor.org/rfc/rfc4180) 和 [Python csv](https://docs.python.org/3/library/csv.html)，终端工作流参考 [csvlens](https://github.com/YS-L/csvlens)。项目采用 [Apache-2.0](LICENSE)。
