# 0.3.0

- 新增 JBIG2 模式字典、半色调、通用精炼、字典及文本精炼、聚合符号和保留上下文。
- 支持 Huffman 表 B.1–B.15、自定义表段 53、集体位图和符号 ID 码长游程。
- 新增 `decode_jbig2_pages` 和 CLI `--page`、`--all-pages` 导出。多页与全局字典共享资源预算。
- 新增 3 个可运行示例。固定对拍集扩至 45 个流，另记录参考工具差异。[实测结果](docs/INTEROP.md)

# 0.2.0

- 新增 ISO/IEC 14492（JBIG2）核心解码器：支持 Sequential/Random-access 文件与 PDF `JBIG2Globals` 嵌入式段流、MQ 算术解码、Generic Region（模板 0–3 + TPGDON + MMR 复用）、Symbol Dictionary 与 Text Region。
- 新增 PDF `/CCITTFaxDecode` 与 `/JBIG2Decode` `/DecodeParms` 直通适配器（`PdfCcittParams`、`decode_pdf_ccitt`、`PdfJbig2Params`、`decode_pdf_jbig2`）。
- 新增经典多页黑白 TIFF 读写（`decode_tiff_pages`、`encode_tiff_pages`），支持逐页访问（`visit_tiff_pages`）与迭代打包（`encode_tiff_iter`），含 IFD 环路检测与累计资源预算校验。
- 核心库扩展至 `native` / `js` / `wasm-gc` 三后端全量通过（183 项确定性测试，含 74 项畸形与边界用例）。
- 原生 CLI 新增 `jbig2-decode`、`verify` 与 `bench` 命令，并支持 `--page` 多页选择。
- 新增 24 个 JBIG2 公开测试流黄金对拍与 5 个终验示例（累计 10 个可运行示例）。

# 0.1.0 初验

- MH、MR、MMR 裸流双向编解码，支持位序、极性、EOL、RTC 与 EOFB。
- P4 和 Compression 2/3/4 单页单 strip TIFF 读写。
- 原生 `decode`、`encode`、`inspect` 命令与 JSON 报告。
- native、JS 测试及固定 libtiff 差分用例。
