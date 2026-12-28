# API（0.3.0）

可编译的公开签名见 [pkg.generated.mbti](../pkg.generated.mbti)。

| 类型或入口 | 用途 |
| --- | --- |
| `BitImage::new` | 校验宽高与精确数据长度，清理每行末尾填充位 |
| `FaxParams::new` | 指定 `FaxEncoding`、宽高、样本极性、位序和边界标记 |
| `decode_ccitt` / `encode_ccitt` | 裸 CCITT（MH/MR/MMR）编解码，支持可选 `limits=` |
| `decode_tiff_bilevel` / `decode_tiff_pages` | 解析单页或多页经典黑白 TIFF，返回 `TiffPage` 或 `Array[TiffPage]` |
| `visit_tiff_pages` | 逐页回调，返回 `false` 可提前结束。成功时返回已访问页数 |
| `encode_tiff_iter` | 从 `Iter[BitImage]` 逐页编码，返回完整 TIFF 字节 |
| `encode_tiff_bilevel` / `encode_tiff_g4` / `encode_tiff_pages` | 在单页或多页经典 TIFF 中封装 CCITT 数据 |
| `pbm_to_bitimage` / `bitimage_to_pbm` | 在 P4 PBM 和位图之间转换 |
| `PdfCcittParams::new` / `decode_pdf_ccitt` | 直接映射 PDF 32000-1 `/CCITTFaxDecode` `/DecodeParms` 解码裸流 |
| `PdfJbig2Params::new` / `decode_pdf_jbig2` | 直接映射 PDF 32000-1 `/JBIG2Decode` `/DecodeParms`（`JBIG2Globals`） |
| `decode_jbig2` | 解码独立或嵌入式 JBIG2 的第一页，可选 `globals=`、`limits=` |
| `decode_jbig2_pages` | 参数同上，返回 `Result[Array[BitImage], CodecError]`。像素、打包字节和码步按文档累计，任何一页失败均返回错误 |
| `Limits::default` | 65,536 像素宽高、100,000,000 像素、输入和输出各 64 MiB、600,000,000 个编码位/MQ 步数 |

错误返回 `Result[..., CodecError]`：`InvalidParam` 表示调用参数错误，
`LimitExceeded` 表示超过配额，`InvalidCodeword` 与 `UnexpectedEof` 带
从 0 开始的裸流位偏移和行号，`CorruptContainer` 表示容器或段结构错误，
`Unsupported` 表示特性超出支持范围（如 BigTIFF、多 strip/分块 TIFF 或 JBIG2 扩展模板）。
