# 互操作记录（0.3.0）

## 1. CCITT 与 libtiff 4.7.0 双向对拍

固定版本为 **libtiff 4.7.0**。语料含 16 页美国政府公有领域历史扫描。
来源、选页范围与原 PDF SHA-256 见 [THIRD_PARTY_NOTICES](../THIRD_PARTY_NOTICES)。
固定输入逐页校验见 [SHA256SUMS](../tests/corpus/SHA256SUMS)。

```sh
moon build --target native --release cmd/moonccitt
python tests/libtiff_interop.py <path-to-built-command> --jobs 2
```

每页覆盖 MH、MR 和 MMR。libtiff 通过 `tiffcp` 编码，MoonCCITT 还原 PBM；
反向用 MoonCCITT 编码，`tiff2rgba` 解码并重打包回 PBM 位序，比较宽高与规范化像素 SHA-256。
**96 次双向像素比对全部一致**，G3 1D 与 G4 压缩 strip 逐页字节完全相等。
逐页压缩大小和像素哈希见 [libtiff-4.7.0.csv](../tests/corpus/libtiff-4.7.0.csv)。

## 2. JBIG2 与 Artifex jbig2dec 黄金对拍

固定测试集包含 **45 个项目生成的 T.88 测试流**，其中 4 个带独立全局流。每个输入和全局流均有 SHA-256。[语料清单](../tests/corpus/jbig2/manifest.json)

- Generic Region 模板 0–3（含普通模式、TPGDON 典型预测、自定义 AT 像素）；
- Generic Region MMR 嵌入路径（复用 T.6 G4 核心，含条带未知高度 + `EndOfStripe`）；
- Sequential 与 Random-access 文件组织及全部 5 种组合运算符（OR/AND/XOR/XNOR/REPLACE）；
- Symbol Dictionary + Text Region（多高度类、IAEX 导出子集、链式字典、4 种参考角、转置、多条带、非零 `SBDSOFFSET`）；
- PDF 嵌入式流及独立的 `JBIG2Globals`。
- 25–30 覆盖模式字典、MMR 和 MQ 半色调、旋转和跳过掩码。31–35 覆盖两个精炼模板、TPGRON 和当前页参考。
- 36–40 覆盖文本精炼、参考偏移、字典精炼及双实例聚合。41–45 覆盖 Huffman 文本、原始及 MMR 集体位图、替代码表、段 53 和全局字典。

```sh
moon build --target native --release cmd/moonccitt
python tests/generate_jbig2_corpus.py
git diff --exit-code -- tests/corpus/jbig2
python tests/jbig2_interop.py _build/native/release/build/cmd/moonccitt/moonccitt.exe --require-jbig2dec --report _build/jbig2-interop.csv
```

在 Windows 上编译 Artifex `jbig2dec 0.20` 并将可执行文件放入 PATH。脚本逐流校验输入哈希、尺寸和 P4 栅格，清零每行末尾的无效位后计算像素 SHA-256。参考工具输出诊断时检查失败。固定集 **45/45** 与参考工具及存档哈希一致。[逐流结果](../tests/corpus/jbig2-interop.csv)

## 3. 多页样例与额外回归

另测 Artifex 0.20 发行包中的 T.88 附录 H 三页样例，输入 SHA-256 为 `72f995d9ca340913d0558ce49ea61226c6c6e423b28a63111d537455e944fdcb`。两端 P4 序列均为 962 字节，SHA-256 为 `76b61a82a101995a6ea1746d0a725580b69110d575d672a43b7bdfd9435f12d6`。[原始样例](https://github.com/ArtifexSoftware/jbig2dec/blob/0.20/annex-h.jbig2)

```sh
jbig2dec -t pbm -o ref.pbm annex-h.jbig2
_build/native/release/build/cmd/moonccitt/moonccitt.exe jbig2-decode --input annex-h.jbig2 --all-pages --output pages.pbm
cmp ref.pbm pages.pbm
```

探索性对拍还发现 7 个额外输入无法与该版本取得一致。4 个中间通用区域引用触发参考工具的 NYI 诊断，固定集改用页面参考。另有 2 个默认黑底半色调（AND、XNOR）及 1 个 Huffman 文本内嵌 MQ 精炼的栅格与参考工具不同。固定集使用其他组合运算和替代码表。这 7 个原始情形保留在 MoonBit 测试中，按构造的目标图案断言，未计入 45 份对拍结果。[独立回归](../jbig2_advanced_test.mbt)

另用 PDFium `126.0.6462.0` 交叉验证上述输入。将段流嵌入单页 PDF，按原尺寸关闭图像平滑渲染，用 128 作为灰度阈值重打包为 P4。**7/7** 的尺寸和有效像素与 MoonCCITT 一致。安装 `pypdfium2` 和 Pillow 后可运行下列命令。

```sh
python tests/jbig2_pdfium.py _build/native/release/build/cmd/moonccitt/moonccitt.exe
```
