# 格式与范围说明（0.3.0）

| 输入 | 解码条件 | 编码条件 |
| --- | --- | --- |
| MH 裸流 | 白黑游程交替，支持可选或必需 EOL，带 RTC 或显式行数 | 可写 EOL、RTC 和可选字节填充 |
| MR 裸流 | 按行标签区分 MH 和 2D，第一行必须为 MH | 每隔正整数 K 行写 MH，其余写 2D |
| MMR 裸流 | 用上一行为参考，首行参考为全白，EOFB 或显式行数结束 | 写 Pass、Horizontal、Vertical，可写 EOFB |
| 经典 TIFF | 单页（`decode_tiff_bilevel`）或多页（`decode_tiff_pages`），每页单 strip，II/MM 均可，Compression 2/3/4 | 写 II 单页或多页 IFD 链表，Compression 2/3/4 |
| PBM | 单张 P4，支持头部注释与 CRLF 行尾 | 单张 P4，使用规范化行尾 |
| JBIG2 | 顺序或随机访问的多页文件、嵌入式页面流及可选的 `JBIG2Globals` | 仅解码 |

`black_is_1` 和 `lsb_first` 是裸流或容器对输入样本和压缩字节的约定。
内存位图固定为 MSB-first 和 `1=黑`。TIFF `FillOrder=2` 反转压缩字节
内的位次。`PhotometricInterpretation=0` 对应 WhiteIsZero。

PDF `/CCITTFaxDecode` `/DecodeParms` 由 `PdfCcittParams` 直接映射（默认 `K=0`、`Columns=1728`、`BlackIs1=false`、`EndOfBlock=true`）；`/K < 0` 对应 G4、`/K = 0` 对应 G3 1D、`/K > 0` 对应 G3 2D。PDF `/JBIG2Decode` 由 `PdfJbig2Params` 与 `decode_pdf_jbig2` 直通处理 `JBIG2Globals`。

## JBIG2 常用配置

| 段类型 | 解码行为 | 固定对拍流编号 |
| --- | --- | --- |
| 0 | MQ 或 Huffman 符号字典、原始或 MMR 集体位图、导出子集、链式引用、单符号精炼和多实例聚合 | 16–22、24、36–45 |
| 4/6/7 | 文本条带、四种参考角、转置、符号 ID 码长游程、SBREFINE 和有符号偏移 | 16–22、24、36–45 |
| 16、20/22/23 | 模式集体位图、MMR 或 MQ 模板 0–3、Gray 码位平面、跳过掩码、旋转网格和裁剪 | 25–30 |
| 36/38/39 | 通用区域模板 0–3、AT、TPGDON、MMR 和未知长度的立即区域 | 01–15、20、23–24、31–35 |
| 40/42/43 | 模板 0 的两个 AT 像素、固定模板 1、TPGRON、当前页或前序中间区域参考 | 31–35 |
| 48–52 | 页面信息、页结束、条带结束、文件结束和配置元数据 | 独立文件、条带流 13 |
| 53 | 自定义规范前缀码、低端及高端扩展、OOB。内置表覆盖 B.1–B.15 | 41–45，其中 44 使用段 53 |

区域类型的三个编号依次表示中间、立即、立即无损。中间区域仅供后续精炼使用。当前页参考区域必须位于画布内并使用 REPLACE。网格原点是有符号 8 位小数定点坐标，网格向量为无符号定点数。MMR 位平面以 EOFB 分隔。MQ 位平面共用概率状态，跳过的像素取零。模式组合支持 OR、AND、XOR、XNOR 和 REPLACE。

保留上下文复用要求最后一个引用字典已保留上下文，且编码模式、模板和 AT 坐标相同。解码器复制该字典的概率状态，供各后继字典独立更新。中间区域链、上下文复用和全套标准表另有 MoonBit 回归。[对拍边界与实测记录](INTEROP.md)

`decode_jbig2` 返回第一页，`decode_jbig2_pages` 按页返回全部位图。CLI 的 `jbig2-decode --page N` 从 0 编号，`--all-pages` 把各页 P4 头和栅格连续写入同一文件。单图 P4 读者可用 `--page` 分页导出。

范围外特性包括彩色和灰度压缩、多 strip、分块 TIFF、BigTIFF、CCITT 非压缩扩展、损坏行恢复、完整 PDF 对象树解析、JBIG2 编码及扩展模板。未实现的段类型返回 `Unsupported`。

参考规范包括 [ITU-T T.4](https://www.itu.int/rec/T-REC-T.4-200307-I/en)、
[ITU-T T.6](https://www.itu.int/rec/T-REC-T.6-198811-I/en)、
[ITU-T T.88 / ISO 14492 (JBIG2)](https://www.itu.int/rec/T-REC-T.88-200002-I/en)、
[TIFF 6.0](https://www.itu.int/itudoc/itu-t/com16/tiff-fx/docs/tiff6.pdf) 和
[PDF 32000-1 §7.4.6–7.4.7](https://raw.githubusercontent.com/adobe/dc-acrobat-sdk-docs/master/docs/standards/pdfstandards/pdf/PDF32000_2008.pdf#page=38)。
