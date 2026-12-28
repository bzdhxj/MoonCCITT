# AI 辅助记录

## 0.3.0

AI 辅助完成 T.88 段解码、标准表数据核对、测试流生成、三后端回归、CLI 和文档。
人工复核重点包括精炼参考坐标、跨段资源预算、Huffman 前缀及外部工具的差异样本。
自动对拍和差异记录见 [INTEROP.md](docs/INTEROP.md)。

## 初验（0.1.0）
使用 AI 辅助实现 MoonBit 位流和 CCITT 状态机、PBM/单页 TIFF、CLI、回归用例、
互操作脚本、CI 和使用说明。自动检查覆盖码表全部入口、行推进、边界算术、
容器位序与极性；外部对拍使用固定版本 libtiff 4.7.0 与 16 页公开扫描语料。

## 终验（0.2.0）
使用 AI 辅助实现 JBIG2（ISO/IEC 14492）核心解码器（MQ 算术解码、Annex A
整数解码、Generic Region 模板 0–3/TPGDON/MMR、Symbol Dictionary 与 Text Region）、
多页黑白 TIFF、PDF `/CCITTFaxDecode` & `/JBIG2Decode` 参数直通适配、CLI
`jbig2-decode`/`verify`/`bench` 命令、63 项畸形与边界安全回归、10 个示例及
三后端（`native` / `js` / `wasm-gc`）验证。

所有核心行为均经过三后端 167 项全量单元测试、libtiff 4.7.0（96 次像素哈希）
与 Artifex jbig2dec（24 个 JBIG2 流 100% 逐像素哈希）外部黄金对拍验证。
