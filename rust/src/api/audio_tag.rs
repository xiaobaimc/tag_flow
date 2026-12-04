use flutter_rust_bridge::frb;
use std::io::Cursor;
use std::path::Path;

use chardetng::EncodingDetector;
use encoding_rs::{Encoding, GB18030, WINDOWS_1252};
use image::codecs::jpeg::JpegEncoder;
use image::imageops::FilterType;
use image::{DynamicImage, GenericImageView, ImageFormat, ImageReader};
use lofty::config::{ParseOptions, ParsingMode, WriteOptions};
use lofty::file::{AudioFile, FileType, TaggedFile, TaggedFileExt};
use lofty::picture::{MimeType, Picture, PictureType};
use lofty::probe::Probe;
use lofty::tag::{Accessor, ItemKey, Tag, TagExt, TagType};

#[derive(Default, Debug)]
#[frb(non_opaque)]
pub struct AudioTagReadOptions {
    /// 是否回传封面字节（列表扫描时设为 false，按需展示封面时设为 true）
    pub need_cover: bool,
    /// 是否探测文件是否存在内嵌封面及其字节大小/MIME（不跨 FFI 回传图片字节）
    pub probe_cover_meta: bool,
    /// 是否回传完整歌词文本
    pub need_lyrics: bool,
    /// 是否仅探测文件是否存在内嵌歌词（不跨 FFI 回传完整歌词文本）
    pub probe_lyrics_meta: bool,
    pub need_audio_props: bool,
}

#[derive(Debug)]
#[frb(non_opaque)]
pub struct AudioTagInfo {
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub year: Option<u32>,
    pub track_number: Option<u32>,
    pub track_total: Option<u32>,
    pub disc_number: Option<u32>,
    pub disc_total: Option<u32>,
    pub genre: Option<String>,
    pub composer: Option<String>,
    pub comment: Option<String>,
    pub has_cover: bool,
    pub cover_size: Option<u64>,
    pub cover: Option<Vec<u8>>,
    pub cover_mime: Option<String>,
    pub has_lyrics: bool,
    pub lyrics: Option<String>,
    pub duration_ms: Option<u64>,
    pub bitrate: Option<u32>,
    pub sample_rate: Option<u32>,
    pub format: Option<String>,
}

/// 封面读取或压缩处理后的图片载荷
#[derive(Debug)]
#[frb(non_opaque)]
pub struct CoverImagePayload {
    pub bytes: Vec<u8>,
    pub mime: String,
    pub width: u32,
    pub height: u32,
}

/// 封面分辨率与体积压缩选项
#[derive(Default, Debug)]
#[frb(non_opaque)]
pub struct CoverProcessOptions {
    /// 最大边长（像素），None 或 0 表示不限制分辨率（仅缩小，不放大）
    pub max_dimension: Option<u32>,
    /// 最大文件体积（字节），None 或 0 表示不限制体积
    pub max_size_bytes: Option<u64>,
    /// JPEG 初始压缩质量（40~98，默认 90）
    pub jpeg_quality: Option<u8>,
}

/// 自动补全模式的部分字段回写请求
#[derive(Default, Debug)]
#[frb(non_opaque)]
pub struct AudioTagWriteRequest {
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub year: Option<u32>,
    pub track_number: Option<u32>,
    pub track_total: Option<u32>,
    pub disc_number: Option<u32>,
    pub disc_total: Option<u32>,
    pub genre: Option<String>,
    pub composer: Option<String>,
    pub comment: Option<String>,
    pub cover: Option<Vec<u8>>,
    pub cover_mime: Option<String>,
    pub lyrics: Option<String>,
    /// 为 false 时仅补全缺失字段；为 true 时覆盖传入的非空字段
    pub overwrite_existing: bool,
}

/// 标签编辑器全量保存请求（允许用户编辑或清空任意标签与封面）
#[derive(Default, Debug)]
#[frb(non_opaque)]
pub struct AudioTagEditorData {
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub year: Option<u32>,
    pub track_number: Option<u32>,
    pub track_total: Option<u32>,
    pub disc_number: Option<u32>,
    pub disc_total: Option<u32>,
    pub genre: Option<String>,
    pub composer: Option<String>,
    pub comment: Option<String>,
    pub lyrics: Option<String>,
    /// 为 true 时按 cover 字段更新封面（cover 为 None 表示移除封面）；为 false 时保留现有封面
    pub update_cover: bool,
    pub cover: Option<Vec<u8>>,
    pub cover_mime: Option<String>,
}

fn build_parse_options(options: &AudioTagReadOptions, mode: ParsingMode) -> ParseOptions {
    ParseOptions::new()
        .parsing_mode(mode)
        .read_tags(true)
        .read_cover_art(options.need_cover || options.probe_cover_meta)
        .read_properties(options.need_audio_props)
}

fn read_tagged_file(path: &Path, options: &AudioTagReadOptions) -> Result<TaggedFile, String> {
    // 直接使用 Relaxed 模式单次解析，兼容非标准帧并避免对无封面/无主标签文件重复解析两遍
    Probe::open(path)
        .map_err(|e| e.to_string())?
        .options(build_parse_options(options, ParsingMode::Relaxed))
        .read()
        .map_err(|e| e.to_string())
}

/// 标签读取优先级：主标签优先，其次现代 UTF-8/Unicode 标签（ID3v2 / Vorbis / MP4 / APE），
/// 将易乱码且截断到 30 字节的 ID3v1 置于最后。
/// 解决 lofty 中 MpegFile / ApeFile 将 id3v1_tag 声明在 ape_tag / id3v2_tag 之前，
/// 导致缺少主标签时 first_tag() 误选 ID3v1 引发乱码的问题。
fn tag_read_priority(primary: TagType, tag_type: TagType) -> u8 {
    if tag_type == primary {
        return 0;
    }
    match tag_type {
        TagType::Id3v2 => 1,
        TagType::VorbisComments => 2,
        TagType::Mp4Ilst => 3,
        TagType::Ape => 4,
        TagType::RiffInfo => 5,
        TagType::AiffText => 6,
        TagType::Id3v1 => 7,
        _ => 8,
    }
}

/// 返回按优先级降序排列的全部已解析标签（索引 0 优先级最高）
fn ordered_tags(tagged_file: &TaggedFile) -> Vec<&Tag> {
    let primary = tagged_file.primary_tag_type();
    let mut tags: Vec<&Tag> = tagged_file.tags().iter().collect();
    tags.sort_by_key(|t| tag_read_priority(primary, t.tag_type()));
    tags
}

// ---- 老旧标签（ID3v1 / Latin-1 ID3v2 / RIFF INFO）编码自动修复 ----

/// 判断字符串是否可能是 lofty 按 ISO-8859-1 逐字节解码产生的乱码候选：
/// 必须包含 >= 0x80 的字符，且全部字符码点 <= 0xFF（若已有 > 0xFF 的真实 Unicode 字符则绝不改动）
fn is_latin1_mojibake_candidate(s: &str) -> bool {
    let mut has_high = false;
    for ch in s.chars() {
        let code = ch as u32;
        if code > 0xFF {
            return false;
        }
        if code >= 0x80 {
            has_high = true;
        }
    }
    has_high
}

fn latin1_str_to_raw_bytes(s: &str) -> Vec<u8> {
    s.chars().map(|c| c as u8).collect()
}

/// 检查原始字节流中是否包含连续两个高字节（>= 0xA1）：
/// 西欧 Latin-1 重音字母（如 Björk / Café / Chloé / Édith）几乎总是孤立夹在 ASCII 之间，
/// 而 GBK/GB18030/Big5/EUC-KR 中文双字节编码大量出现相邻 >= 0xA1 字节对。
fn has_adjacent_high_bytes(bytes: &[u8]) -> bool {
    bytes.windows(2).any(|w| w[0] >= 0xA1 && w[1] >= 0xA1)
}

fn is_cjk_like_char(c: char) -> bool {
    matches!(
        c as u32,
        0x3000..=0x303F
            | 0x3040..=0x30FF
            | 0x3400..=0x4DBF
            | 0x4E00..=0x9FFF
            | 0xAC00..=0xD7AF
            | 0xF900..=0xFAFF
            | 0xFF00..=0xFFEF
    )
}

fn contains_cjk_or_kana_or_hangul(s: &str) -> bool {
    s.chars().any(is_cjk_like_char)
}

fn all_non_ascii_are_cjk(s: &str) -> bool {
    let mut has_cjk = false;
    for c in s.chars() {
        if !c.is_ascii() {
            if !is_cjk_like_char(c) {
                return false;
            }
            has_cjk = true;
        }
    }
    has_cjk
}

fn is_cjk_encoding(enc: &'static Encoding) -> bool {
    enc == GB18030
        || enc == encoding_rs::GBK
        || enc == encoding_rs::BIG5
        || enc == encoding_rs::SHIFT_JIS
        || enc == encoding_rs::EUC_JP
        || enc == encoding_rs::EUC_KR
}

/// 合并单个 Tag 内所有疑似 Latin-1 误解码的文本字段，统一推断其真实遗留编码（None 表示保持原样）
fn detect_tag_legacy_encoding(tag: &Tag) -> Option<&'static Encoding> {
    // 仅对可能包含 Latin-1 原始字节的标签类型执行编码修复；Vorbis / MP4 / APE 规范均为原生 UTF-8
    if !matches!(
        tag.tag_type(),
        TagType::Id3v1 | TagType::Id3v2 | TagType::RiffInfo | TagType::AiffText
    ) {
        return None;
    }

    let mut combined = Vec::new();
    let candidates = [
        tag.title(),
        tag.artist(),
        tag.album(),
        tag.genre(),
        tag.comment(),
    ];
    for text in candidates.into_iter().flatten() {
        if is_latin1_mojibake_candidate(text.as_ref()) {
            if !combined.is_empty() {
                combined.push(b' ');
            }
            combined.extend_from_slice(&latin1_str_to_raw_bytes(text.as_ref()));
        }
    }
    for key in [
        ItemKey::AlbumArtist,
        ItemKey::Composer,
        ItemKey::Lyrics,
        ItemKey::UnsyncLyrics,
    ] {
        if let Some(text) = tag.get_string(key) {
            if is_latin1_mojibake_candidate(text) {
                if !combined.is_empty() {
                    combined.push(b' ');
                }
                combined.extend_from_slice(&latin1_str_to_raw_bytes(text));
            }
        }
    }

    detect_legacy_encoding_from_bytes(&combined)
}

fn detect_legacy_encoding_from_bytes(combined: &[u8]) -> Option<&'static Encoding> {
    if combined.is_empty() {
        return None;
    }

    // 1. 优先检验合法多字节 UTF-8（极少与真实西欧 Latin-1 冲突）
    if std::str::from_utf8(combined).is_ok() {
        return Some(encoding_rs::UTF_8);
    }

    // 2. 使用 chardetng 检测明确的多字节 CJK 编码（GB18030 / GBK / Big5 / Shift-JIS / EUC-JP / EUC-KR）
    let mut detector = EncodingDetector::new();
    detector.feed(combined, true);
    let guessed = detector.guess(None, true);

    if is_cjk_encoding(guessed) {
        let (decoded, had_errors) = guessed.decode_without_bom_handling(combined);
        if !had_errors && contains_cjk_or_kana_or_hangul(&decoded) {
            return Some(guessed);
        }
    }

    // 3. 在信任单字节遗留编码前，优先检查是否为合法 GB18030 中文：
    //    短文本（如仅 2 个汉字的 GBK 标题「晴天」）容易被 chardetng 误判为阿拉伯语/西欧单字节编码；
    //    要求存在连续高字节对（>= 0xA1，排除 Björk / Café 等西欧孤立重音字符）且 GB18030 零错误解码且非 ASCII 全为 CJK
    if has_adjacent_high_bytes(combined) {
        let (decoded, had_errors) = GB18030.decode_without_bom_handling(combined);
        if !had_errors && all_non_ascii_are_cjk(&decoded) {
            return Some(GB18030);
        }
    }

    // 4. 较长文本上的其他非 Latin-1 编码（如俄语 Windows-1251）
    if combined.len() >= 12 && guessed != WINDOWS_1252 && guessed != encoding_rs::UTF_8 {
        let (_, had_errors) = guessed.decode_without_bom_handling(combined);
        if !had_errors {
            return Some(guessed);
        }
    }

    None
}

fn repair_text_with_encoding(raw_str: &str, legacy_encoding: Option<&'static Encoding>) -> String {
    if !is_latin1_mojibake_candidate(raw_str) {
        return raw_str.to_string();
    }

    let raw_bytes = latin1_str_to_raw_bytes(raw_str);

    // 即使 tag 级未整体触发，单字段若恰好是完整多字节 UTF-8（如某帧错标 Latin-1）也优先恢复
    if let Ok(utf8) = std::str::from_utf8(&raw_bytes) {
        return utf8.to_string();
    }

    if let Some(enc) = legacy_encoding {
        let (decoded, had_errors) = enc.decode_without_bom_handling(&raw_bytes);
        if !had_errors {
            return decoded.into_owned();
        }
    }

    raw_str.to_string()
}

fn non_blank_repaired(
    value: Option<&str>,
    legacy_encoding: Option<&'static Encoding>,
) -> Option<String> {
    let raw = value?;
    if raw.trim().is_empty() {
        return None;
    }
    let repaired = repair_text_with_encoding(raw, legacy_encoding);
    if repaired.trim().is_empty() {
        None
    } else {
        Some(repaired)
    }
}

fn detect_mime_type(bytes: &[u8], hint: Option<&str>) -> MimeType {
    if let Some(h) = hint {
        let lower = h.trim().to_ascii_lowercase();
        if lower.contains("png") {
            return MimeType::Png;
        }
        if lower.contains("jpeg") || lower.contains("jpg") {
            return MimeType::Jpeg;
        }
        if lower.contains("bmp") {
            return MimeType::Bmp;
        }
        if lower.contains("gif") {
            return MimeType::Gif;
        }
        if lower.contains("tiff") {
            return MimeType::Tiff;
        }
    }

    if bytes.starts_with(&[0x89, 0x50, 0x4E, 0x47]) {
        MimeType::Png
    } else if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
        MimeType::Jpeg
    } else if bytes.starts_with(b"GIF8") {
        MimeType::Gif
    } else if bytes.starts_with(b"BM") {
        MimeType::Bmp
    } else {
        MimeType::Jpeg
    }
}

fn mime_str_from_format(format: ImageFormat) -> &'static str {
    match format {
        ImageFormat::Png => "image/png",
        ImageFormat::Jpeg => "image/jpeg",
        ImageFormat::Gif => "image/gif",
        ImageFormat::Bmp => "image/bmp",
        ImageFormat::WebP => "image/webp",
        ImageFormat::Tiff => "image/tiff",
        _ => "image/jpeg",
    }
}

fn encode_jpeg(img: &DynamicImage, quality: u8) -> Result<Vec<u8>, String> {
    let rgb = img.to_rgb8();
    let mut out = Vec::new();
    let mut encoder = JpegEncoder::new_with_quality(&mut out, quality.clamp(35, 98));
    encoder.encode_image(&rgb).map_err(|e| e.to_string())?;
    Ok(out)
}

fn encode_png(img: &DynamicImage) -> Result<Vec<u8>, String> {
    let mut out = Vec::new();
    img.write_to(&mut Cursor::new(&mut out), ImageFormat::Png)
        .map_err(|e| e.to_string())?;
    Ok(out)
}

/// 按目标最大边长与体积上限缩放/压缩封面图片（纯内存，不落盘）
#[frb]
pub fn process_cover_image(
    bytes: Vec<u8>,
    options: CoverProcessOptions,
) -> Result<CoverImagePayload, String> {
    if bytes.is_empty() {
        return Err("封面图片字节为空".to_string());
    }

    let reader = ImageReader::new(Cursor::new(&bytes))
        .with_guessed_format()
        .map_err(|e| format!("无法识别图片格式: {e}"))?;
    let detected_format = reader.format().unwrap_or(ImageFormat::Jpeg);
    let (orig_w, orig_h) = reader
        .into_dimensions()
        .map_err(|e| format!("无法读取图片分辨率: {e}"))?;

    let max_dim = options.max_dimension.filter(|&d| d > 0);
    let max_size = options.max_size_bytes.filter(|&s| s > 0);
    let initial_quality = options.jpeg_quality.unwrap_or(90).clamp(40, 98);

    let needs_resize = max_dim.is_some_and(|d| orig_w > d || orig_h > d);
    let needs_compress = max_size.is_some_and(|limit| (bytes.len() as u64) > limit);

    // 未超过任何上限时保持原字节不动，避免无谓重编码损失画质
    if !needs_resize && !needs_compress {
        return Ok(CoverImagePayload {
            bytes,
            mime: mime_str_from_format(detected_format).to_string(),
            width: orig_w,
            height: orig_h,
        });
    }

    let mut img = ImageReader::new(Cursor::new(&bytes))
        .with_guessed_format()
        .map_err(|e| e.to_string())?
        .decode()
        .map_err(|e| format!("解码图片失败: {e}"))?;

    if let Some(d) = max_dim {
        if orig_w > d || orig_h > d {
            img = img.resize(d, d, FilterType::Lanczos3);
        }
    }

    let (mut cur_w, mut cur_h) = img.dimensions();

    // 仅限制了分辨率、未限制体积：PNG 保 PNG，其余统一输出高质量 JPEG
    let Some(limit) = max_size else {
        if detected_format == ImageFormat::Png {
            let png_bytes = encode_png(&img)?;
            return Ok(CoverImagePayload {
                bytes: png_bytes,
                mime: "image/png".to_string(),
                width: cur_w,
                height: cur_h,
            });
        }
        let jpg_bytes = encode_jpeg(&img, initial_quality)?;
        return Ok(CoverImagePayload {
            bytes: jpg_bytes,
            mime: "image/jpeg".to_string(),
            width: cur_w,
            height: cur_h,
        });
    };

    // 同时/单独设置了体积上限：先尝试保留 PNG（若原本就是 PNG 且缩放后已达标），否则转 JPEG 二分质量
    if detected_format == ImageFormat::Png && needs_resize {
        if let Ok(png_bytes) = encode_png(&img) {
            if (png_bytes.len() as u64) <= limit {
                return Ok(CoverImagePayload {
                    bytes: png_bytes,
                    mime: "image/png".to_string(),
                    width: cur_w,
                    height: cur_h,
                });
            }
        }
    }

    // 1. 尝试初始质量 JPEG
    let first_jpg = encode_jpeg(&img, initial_quality)?;
    if (first_jpg.len() as u64) <= limit {
        return Ok(CoverImagePayload {
            bytes: first_jpg,
            mime: "image/jpeg".to_string(),
            width: cur_w,
            height: cur_h,
        });
    }

    // 2. 在 [42, initial_quality - 1] 范围内二分寻找满足体积上限的最高 JPEG 质量
    let min_quality: u8 = 42;
    let mut low = min_quality;
    let mut high = initial_quality.saturating_sub(1).max(min_quality);
    let mut best_fit: Option<Vec<u8>> = None;

    while low <= high {
        let mid = low + (high - low) / 2;
        let candidate = encode_jpeg(&img, mid)?;
        if (candidate.len() as u64) <= limit {
            best_fit = Some(candidate);
            if mid == u8::MAX {
                break;
            }
            low = mid + 1;
        } else {
            if mid == 0 {
                break;
            }
            high = mid - 1;
        }
    }

    if let Some(fit_bytes) = best_fit {
        return Ok(CoverImagePayload {
            bytes: fit_bytes,
            mime: "image/jpeg".to_string(),
            width: cur_w,
            height: cur_h,
        });
    }

    // 3. 若最低质量仍超出体积上限（如超大分辨率 + 极小 KB 限制），按 0.78 倍逐步微缩尺寸直至达标
    let mut current_img = img;
    let mut last_bytes = encode_jpeg(&current_img, min_quality)?;
    for _ in 0..8 {
        let max_side = cur_w.max(cur_h);
        if max_side <= 160 {
            break;
        }
        let next_side = ((max_side as f32) * 0.78).round().max(160.0) as u32;
        current_img = current_img.resize(next_side, next_side, FilterType::Lanczos3);
        let (nw, nh) = current_img.dimensions();
        cur_w = nw;
        cur_h = nh;
        let encoded = encode_jpeg(&current_img, 65)?;
        if (encoded.len() as u64) <= limit {
            return Ok(CoverImagePayload {
                bytes: encoded,
                mime: "image/jpeg".to_string(),
                width: cur_w,
                height: cur_h,
            });
        }
        let low_q = encode_jpeg(&current_img, min_quality)?;
        if (low_q.len() as u64) <= limit {
            return Ok(CoverImagePayload {
                bytes: low_q,
                mime: "image/jpeg".to_string(),
                width: cur_w,
                height: cur_h,
            });
        }
        last_bytes = low_q;
    }

    Ok(CoverImagePayload {
        bytes: last_bytes,
        mime: "image/jpeg".to_string(),
        width: cur_w,
        height: cur_h,
    })
}

/// 生成列表用小缩略图（快速 Triangle 缩放 + JPEG 82），显著降低跨 FFI 与 Dart 内存占用
fn make_thumbnail_payload(raw_bytes: &[u8], max_dim: u32) -> Result<CoverImagePayload, String> {
    let img = ImageReader::new(Cursor::new(raw_bytes))
        .with_guessed_format()
        .map_err(|e| e.to_string())?
        .decode()
        .map_err(|e| e.to_string())?;
    let (w, h) = img.dimensions();
    let resized = if w > max_dim || h > max_dim {
        img.resize(max_dim, max_dim, FilterType::Triangle)
    } else {
        img
    };
    let (rw, rh) = resized.dimensions();
    let jpg = encode_jpeg(&resized, 82)?;
    Ok(CoverImagePayload {
        bytes: jpg,
        mime: "image/jpeg".to_string(),
        width: rw,
        height: rh,
    })
}

/// 仅按需读取音频内嵌封面（跳过音频流属性与歌词解析）；
/// 传入 `max_dimension`（如 `Some(96)`）时在 Rust 侧直接生成小体积 JPEG 缩略图返回，
/// 传入 `None` 时返回原始内嵌封面字节（用于编辑器预览/大图查看）。
#[frb]
pub fn read_audio_cover(
    path: String,
    max_dimension: Option<u32>,
) -> Result<Option<CoverImagePayload>, String> {
    let tagged_file = Probe::open(&path)
        .map_err(|e| e.to_string())?
        .options(
            ParseOptions::new()
                .parsing_mode(ParsingMode::Relaxed)
                .read_tags(true)
                .read_cover_art(true)
                .read_properties(false),
        )
        .read()
        .map_err(|e| e.to_string())?;

    let pic = ordered_tags(&tagged_file).into_iter().find_map(|tag| {
        tag.pictures()
            .iter()
            .find(|p| p.pic_type() == PictureType::CoverFront && !p.data().is_empty())
            .or_else(|| tag.pictures().iter().find(|p| !p.data().is_empty()))
    });

    let Some(pic) = pic else {
        return Ok(None);
    };

    let data = pic.data();
    if let Some(dim) = max_dimension.filter(|&d| d > 0) {
        if let Ok(thumb) = make_thumbnail_payload(data, dim) {
            return Ok(Some(thumb));
        }
    }

    let (width, height) = ImageReader::new(Cursor::new(data))
        .with_guessed_format()
        .ok()
        .and_then(|r| r.into_dimensions().ok())
        .unwrap_or((0, 0));

    let mime = pic
        .mime_type()
        .map(|m| m.as_str().to_string())
        .unwrap_or_else(|| detect_mime_type(data, None).as_str().to_string());

    Ok(Some(CoverImagePayload {
        bytes: data.to_vec(),
        mime,
        width,
        height,
    }))
}

/// 仅按需读取音频内嵌歌词（不读取封面与音频流属性）
#[frb]
pub fn read_audio_lyrics(path: String) -> Result<Option<String>, String> {
    let tagged_file = Probe::open(&path)
        .map_err(|e| e.to_string())?
        .options(
            ParseOptions::new()
                .parsing_mode(ParsingMode::Relaxed)
                .read_tags(true)
                .read_cover_art(false)
                .read_properties(false),
        )
        .read()
        .map_err(|e| e.to_string())?;

    for tag in ordered_tags(&tagged_file) {
        let legacy_enc = detect_tag_legacy_encoding(tag);
        let raw = tag
            .get_string(ItemKey::Lyrics)
            .or_else(|| tag.get_string(ItemKey::UnsyncLyrics));
        if let Some(lyrics) = non_blank_repaired(raw, legacy_enc) {
            return Ok(Some(lyrics));
        }
    }
    Ok(None)
}

fn is_blank(value: Option<&str>) -> bool {
    value.map(|s| s.trim().is_empty()).unwrap_or(true)
}

fn non_empty_trimmed(value: Option<String>) -> Option<String> {
    value.and_then(|s| {
        let trimmed = s.trim();
        if trimmed.is_empty() {
            None
        } else {
            Some(trimmed.to_string())
        }
    })
}

fn parse_year_from_tag(tag: &Tag) -> Option<u32> {
    let raw = tag
        .get_string(ItemKey::Year)
        .or_else(|| tag.get_string(ItemKey::RecordingDate))
        .or_else(|| tag.get_string(ItemKey::ReleaseDate))?;
    let trimmed = raw.trim();
    if trimmed.len() >= 4 {
        if let Ok(y) = trimmed[..4].parse::<u32>() {
            if (1000..=9999).contains(&y) {
                return Some(y);
            }
        }
    }
    trimmed.parse::<u32>().ok()
}

/// 跨标签格式写入歌词：
/// - ID3v2（MP3/WAV/AIFF）在 Lofty 中仅支持 ItemKey::UnsyncLyrics（USLT 帧），不支持 ItemKey::Lyrics
/// - VorbisComments（FLAC/OGG/OPUS）、MP4（©lyr）、APE 支持 ItemKey::Lyrics，失败时回退 UnsyncLyrics
fn write_lyrics_to_tag(tag: &mut Tag, lyrics: String) {
    tag.remove_key(ItemKey::Lyrics);
    tag.remove_key(ItemKey::UnsyncLyrics);

    match tag.tag_type() {
        TagType::Id3v2 => {
            tag.insert_text(ItemKey::UnsyncLyrics, lyrics);
        }
        _ => {
            if !tag.insert_text(ItemKey::Lyrics, lyrics.clone()) {
                tag.insert_text(ItemKey::UnsyncLyrics, lyrics);
            }
        }
    }
}

/// 跨标签格式写入年份：
/// - ID3v2（TDRC）/ MP4（©day）/ RIFF（ICRD）仅映射 ItemKey::RecordingDate
/// - VorbisComments 同时写入 YEAR 与 DATE，兼顾各类播放器与 myune_music_media
fn write_year_to_tag(tag: &mut Tag, year: u32) {
    let year_str = year.to_string();
    match tag.tag_type() {
        TagType::VorbisComments => {
            tag.insert_text(ItemKey::Year, year_str.clone());
            tag.insert_text(ItemKey::RecordingDate, year_str);
        }
        _ => {
            if !tag.insert_text(ItemKey::RecordingDate, year_str.clone()) {
                tag.insert_text(ItemKey::Year, year_str);
            }
        }
    }
}

/// 判断某音频容器是否允许写入指定 TagType（对照 lofty-rs 官方格式表，排除只读附属标签）：
/// - FLAC / APE / MPC 的 ID3v2 为只读
/// - MPC 的 ID3v1 为只读
fn is_tag_writable_for_file(file_type: FileType, tag_type: TagType) -> bool {
    !matches!(
        (file_type, tag_type),
        (FileType::Flac, TagType::Id3v2)
            | (FileType::Ape, TagType::Id3v2)
            | (FileType::Mpc, TagType::Id3v2)
            | (FileType::Mpc, TagType::Id3v1)
    )
}

/// 当文件仅含非主标签（例如 MP3 只有 APEv2+ID3v1，或 FLAC 只有只读 ID3v2）且尚无主可写标签时，
/// 按优先级从低到高将已有可读字段（含编码修复）合并复制到新建的主可写标签中，避免写入时丢失原有元数据或把 ID3v1 乱码带入主标签。
fn copy_readable_fields_from_tags(tags_high_to_low: &[&Tag], dst: &mut Tag) {
    // 逆序（低优先级先写、高优先级后覆盖），确保 APEv2 / ID3v2 覆盖 ID3v1，且 ID3v1 独有字段也能保留
    for src in tags_high_to_low.iter().rev() {
        let legacy_enc = detect_tag_legacy_encoding(src);
        if let Some(v) = non_blank_repaired(src.title().as_deref(), legacy_enc) {
            dst.set_title(v);
        }
        if let Some(v) = non_blank_repaired(src.artist().as_deref(), legacy_enc) {
            dst.set_artist(v);
        }
        if let Some(v) = non_blank_repaired(src.album().as_deref(), legacy_enc) {
            dst.set_album(v);
        }
        if let Some(v) = non_blank_repaired(src.get_string(ItemKey::AlbumArtist), legacy_enc) {
            dst.insert_text(ItemKey::AlbumArtist, v);
        }
        if let Some(y) = parse_year_from_tag(src) {
            write_year_to_tag(dst, y);
        }
        if let Some(v) = src.track() {
            dst.set_track(v);
        }
        if let Some(v) = src.track_total() {
            dst.set_track_total(v);
        }
        if let Some(v) = src.disk() {
            dst.set_disk(v);
        }
        if let Some(v) = src.disk_total() {
            dst.set_disk_total(v);
        }
        if let Some(v) = non_blank_repaired(src.genre().as_deref(), legacy_enc) {
            dst.set_genre(v);
        }
        if let Some(v) = non_blank_repaired(src.get_string(ItemKey::Composer), legacy_enc) {
            dst.insert_text(ItemKey::Composer, v);
        }
        if let Some(v) = non_blank_repaired(src.comment().as_deref(), legacy_enc) {
            dst.set_comment(v);
        }
        if let Some(v) = non_blank_repaired(
            src.get_string(ItemKey::Lyrics)
                .or_else(|| src.get_string(ItemKey::UnsyncLyrics)),
            legacy_enc,
        ) {
            write_lyrics_to_tag(dst, v);
        }
        if !src.pictures().is_empty() {
            while !dst.pictures().is_empty() {
                dst.remove_picture(0);
            }
            for pic in src.pictures() {
                dst.push_picture(pic.clone());
            }
        }
    }
}

fn open_for_write(path: &str) -> Result<TaggedFile, String> {
    let mut tagged_file = Probe::open(path)
        .map_err(|e| e.to_string())?
        .options(
            ParseOptions::new()
                .parsing_mode(ParsingMode::Relaxed)
                .read_tags(true)
                .read_cover_art(true)
                .read_properties(false),
        )
        .read()
        .map_err(|e| e.to_string())?;

    let file_type = tagged_file.file_type();
    let primary_type = file_type.primary_tag_type();
    if !is_tag_writable_for_file(file_type, primary_type) {
        return Err(format!(
            "格式 {:?} 的主标签 {:?} 为只读，不支持写入",
            file_type, primary_type
        ));
    }

    if tagged_file.primary_tag().is_none() {
        let mut tag = Tag::new(primary_type);
        let fallback_tags = ordered_tags(&tagged_file);
        if !fallback_tags.is_empty() {
            copy_readable_fields_from_tags(&fallback_tags, &mut tag);
        }
        tagged_file.insert_tag(tag);
    }

    Ok(tagged_file)
}

#[frb]
pub fn read_audio_tag(path: String, options: AudioTagReadOptions) -> Result<AudioTagInfo, String> {
    let path_ref = Path::new(&path);
    let tagged_file = read_tagged_file(path_ref, &options)?;

    let mut info = AudioTagInfo {
        title: None,
        artist: None,
        album: None,
        album_artist: None,
        year: None,
        track_number: None,
        track_total: None,
        disc_number: None,
        disc_total: None,
        genre: None,
        composer: None,
        comment: None,
        has_cover: false,
        cover_size: None,
        cover: None,
        cover_mime: None,
        has_lyrics: false,
        lyrics: None,
        duration_ms: None,
        bitrate: None,
        sample_rate: None,
        format: Some(format!("{:?}", tagged_file.file_type())),
    };

    // 按优先级遍历所有标签并做字段级互补回退（ID3v2 > Vorbis/MP4 > APE > RIFF/AIFF > ID3v1）
    for tag in ordered_tags(&tagged_file) {
        let legacy_enc = detect_tag_legacy_encoding(tag);

        if info.title.is_none() {
            info.title = non_blank_repaired(tag.title().as_deref(), legacy_enc);
        }
        if info.artist.is_none() {
            info.artist = non_blank_repaired(tag.artist().as_deref(), legacy_enc);
        }
        if info.album.is_none() {
            info.album = non_blank_repaired(tag.album().as_deref(), legacy_enc);
        }
        if info.album_artist.is_none() {
            info.album_artist =
                non_blank_repaired(tag.get_string(ItemKey::AlbumArtist), legacy_enc);
        }
        if info.year.is_none() {
            info.year = parse_year_from_tag(tag);
        }
        if info.track_number.is_none() {
            info.track_number = tag.track().or_else(|| {
                tag.get_string(ItemKey::TrackNumber)
                    .and_then(|s| s.split('/').next()?.trim().parse::<u32>().ok())
            });
        }
        if info.track_total.is_none() {
            info.track_total = tag.track_total();
        }
        if info.disc_number.is_none() {
            info.disc_number = tag.disk();
        }
        if info.disc_total.is_none() {
            info.disc_total = tag.disk_total();
        }
        if info.genre.is_none() {
            info.genre = non_blank_repaired(tag.genre().as_deref(), legacy_enc);
        }
        if info.composer.is_none() {
            info.composer = non_blank_repaired(tag.get_string(ItemKey::Composer), legacy_enc);
        }
        if info.comment.is_none() {
            info.comment = non_blank_repaired(tag.comment().as_deref(), legacy_enc);
        }

        if (options.need_cover || options.probe_cover_meta) && !info.has_cover {
            if let Some(pic) = tag
                .pictures()
                .iter()
                .find(|p| p.pic_type() == PictureType::CoverFront && !p.data().is_empty())
                .or_else(|| tag.pictures().iter().find(|p| !p.data().is_empty()))
            {
                let data = pic.data();
                info.has_cover = true;
                info.cover_size = Some(data.len() as u64);
                info.cover_mime = pic.mime_type().map(|m| m.as_str().to_string());
                if options.need_cover {
                    info.cover = Some(data.to_vec());
                }
            }
        }

        if (options.need_lyrics || options.probe_lyrics_meta) && !info.has_lyrics {
            let raw_lyrics = tag
                .get_string(ItemKey::Lyrics)
                .or_else(|| tag.get_string(ItemKey::UnsyncLyrics));
            if let Some(raw) = raw_lyrics {
                if !raw.trim().is_empty() {
                    info.has_lyrics = true;
                    if options.need_lyrics {
                        info.lyrics = non_blank_repaired(Some(raw), legacy_enc);
                    }
                }
            }
        }
    }

    if options.need_audio_props {
        let props = tagged_file.properties();
        info.duration_ms = Some(props.duration().as_millis() as u64);
        info.sample_rate = props.sample_rate();
        info.bitrate = props.audio_bitrate().or(props.overall_bitrate());
    }

    Ok(info)
}

#[frb]
pub fn write_audio_tag(path: String, request: AudioTagWriteRequest) -> Result<(), String> {
    let mut tagged_file = open_for_write(&path)?;
    let tag = tagged_file
        .primary_tag_mut()
        .ok_or_else(|| "无法创建或读取主标签".to_string())?;

    if let Some(title) = non_empty_trimmed(request.title) {
        if request.overwrite_existing || is_blank(tag.title().as_deref()) {
            tag.set_title(title);
        }
    }

    if let Some(artist) = non_empty_trimmed(request.artist) {
        if request.overwrite_existing || is_blank(tag.artist().as_deref()) {
            tag.set_artist(artist);
        }
    }

    if let Some(album) = non_empty_trimmed(request.album) {
        if request.overwrite_existing || is_blank(tag.album().as_deref()) {
            tag.set_album(album);
        }
    }

    if let Some(album_artist) = non_empty_trimmed(request.album_artist) {
        if request.overwrite_existing || is_blank(tag.get_string(ItemKey::AlbumArtist)) {
            tag.insert_text(ItemKey::AlbumArtist, album_artist);
        }
    }

    if let Some(year) = request.year {
        if request.overwrite_existing || parse_year_from_tag(tag).is_none() {
            write_year_to_tag(tag, year);
        }
    }

    if let Some(track) = request.track_number {
        if request.overwrite_existing || tag.track().is_none() {
            tag.set_track(track);
        }
    }

    if let Some(track_total) = request.track_total {
        if request.overwrite_existing || tag.track_total().is_none() {
            tag.set_track_total(track_total);
        }
    }

    if let Some(disc) = request.disc_number {
        if request.overwrite_existing || tag.disk().is_none() {
            tag.set_disk(disc);
        }
    }

    if let Some(disc_total) = request.disc_total {
        if request.overwrite_existing || tag.disk_total().is_none() {
            tag.set_disk_total(disc_total);
        }
    }

    if let Some(genre) = non_empty_trimmed(request.genre) {
        if request.overwrite_existing || is_blank(tag.genre().as_deref()) {
            tag.set_genre(genre);
        }
    }

    if let Some(composer) = non_empty_trimmed(request.composer) {
        if request.overwrite_existing || is_blank(tag.get_string(ItemKey::Composer)) {
            tag.insert_text(ItemKey::Composer, composer);
        }
    }

    if let Some(comment) = non_empty_trimmed(request.comment) {
        if request.overwrite_existing || is_blank(tag.comment().as_deref()) {
            tag.set_comment(comment);
        }
    }

    if let Some(lyrics) = request.lyrics.filter(|s| !s.trim().is_empty()) {
        let existing_lyrics = tag
            .get_string(ItemKey::Lyrics)
            .or_else(|| tag.get_string(ItemKey::UnsyncLyrics));
        if request.overwrite_existing || is_blank(existing_lyrics) {
            write_lyrics_to_tag(tag, lyrics);
        }
    }

    if let Some(cover_bytes) = request.cover.filter(|b| !b.is_empty()) {
        let has_cover = !tag.pictures().is_empty();
        if request.overwrite_existing || !has_cover {
            let mime = detect_mime_type(&cover_bytes, request.cover_mime.as_deref());
            let picture = Picture::unchecked(cover_bytes)
                .pic_type(PictureType::CoverFront)
                .mime_type(mime)
                .build();
            if request.overwrite_existing {
                tag.remove_picture_type(PictureType::CoverFront);
            }
            tag.push_picture(picture);
        }
    }

    // 仅保存主可写标签，避免对 FLAC/APE/MPC 中附带的只读 ID3v2/ID3v1 执行写入触发 UnsupportedTag
    tag.save_to_path(&path, WriteOptions::default())
        .map_err(|e| e.to_string())
}

#[frb]
pub fn save_audio_tag_editor(path: String, data: AudioTagEditorData) -> Result<(), String> {
    let mut tagged_file = open_for_write(&path)?;
    let tag = tagged_file
        .primary_tag_mut()
        .ok_or_else(|| "无法创建或读取主标签".to_string())?;

    match non_empty_trimmed(data.title) {
        Some(v) => tag.set_title(v),
        None => tag.remove_title(),
    }

    match non_empty_trimmed(data.artist) {
        Some(v) => tag.set_artist(v),
        None => tag.remove_artist(),
    }

    match non_empty_trimmed(data.album) {
        Some(v) => tag.set_album(v),
        None => tag.remove_album(),
    }

    match non_empty_trimmed(data.album_artist) {
        Some(v) => {
            tag.insert_text(ItemKey::AlbumArtist, v);
        }
        None => tag.remove_key(ItemKey::AlbumArtist),
    }

    match data.year {
        Some(y) => write_year_to_tag(tag, y),
        None => {
            tag.remove_key(ItemKey::Year);
            tag.remove_key(ItemKey::RecordingDate);
        }
    }

    match data.track_number {
        Some(v) => tag.set_track(v),
        None => tag.remove_track(),
    }

    match data.track_total {
        Some(v) => tag.set_track_total(v),
        None => tag.remove_track_total(),
    }

    match data.disc_number {
        Some(v) => tag.set_disk(v),
        None => tag.remove_disk(),
    }

    match data.disc_total {
        Some(v) => tag.set_disk_total(v),
        None => tag.remove_disk_total(),
    }

    match non_empty_trimmed(data.genre) {
        Some(v) => tag.set_genre(v),
        None => tag.remove_genre(),
    }

    match non_empty_trimmed(data.composer) {
        Some(v) => {
            tag.insert_text(ItemKey::Composer, v);
        }
        None => tag.remove_key(ItemKey::Composer),
    }

    match non_empty_trimmed(data.comment) {
        Some(v) => tag.set_comment(v),
        None => tag.remove_comment(),
    }

    match data.lyrics.filter(|s| !s.trim().is_empty()) {
        Some(v) => write_lyrics_to_tag(tag, v),
        None => {
            tag.remove_key(ItemKey::Lyrics);
            tag.remove_key(ItemKey::UnsyncLyrics);
        }
    }

    if data.update_cover {
        while !tag.pictures().is_empty() {
            tag.remove_picture(0);
        }
        if let Some(cover_bytes) = data.cover.filter(|b| !b.is_empty()) {
            let mime = detect_mime_type(&cover_bytes, data.cover_mime.as_deref());
            let picture = Picture::unchecked(cover_bytes)
                .pic_type(PictureType::CoverFront)
                .mime_type(mime)
                .build();
            tag.push_picture(picture);
        }
    }

    // 仅保存主可写标签，避免对 FLAC/APE/MPC 中附带的只读 ID3v2/ID3v1 执行写入触发 UnsupportedTag
    tag.save_to_path(&path, WriteOptions::default())
        .map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{Rgb, RgbImage};
    use lofty::properties::FileProperties;

    #[test]
    fn lyrics_and_year_persist_across_tag_types() {
        for tag_type in [
            TagType::Id3v2,
            TagType::VorbisComments,
            TagType::Mp4Ilst,
            TagType::Ape,
        ] {
            let mut tag = Tag::new(tag_type);
            let sample = "[00:01.000]测试歌词行".to_string();
            write_lyrics_to_tag(&mut tag, sample.clone());
            write_year_to_tag(&mut tag, 2024);

            let read_lyrics = tag
                .get_string(ItemKey::Lyrics)
                .or_else(|| tag.get_string(ItemKey::UnsyncLyrics));
            assert_eq!(
                read_lyrics,
                Some(sample.as_str()),
                "lyrics failed for {:?}",
                tag_type
            );
            assert_eq!(
                parse_year_from_tag(&tag),
                Some(2024),
                "year failed for {:?}",
                tag_type
            );
        }
    }

    #[test]
    fn distinguishes_writable_and_read_only_lofty_tags() {
        assert!(!is_tag_writable_for_file(FileType::Flac, TagType::Id3v2));
        assert!(!is_tag_writable_for_file(FileType::Ape, TagType::Id3v2));
        assert!(!is_tag_writable_for_file(FileType::Mpc, TagType::Id3v2));
        assert!(!is_tag_writable_for_file(FileType::Mpc, TagType::Id3v1));

        for ft in [
            FileType::Aac,
            FileType::Ape,
            FileType::Aiff,
            FileType::Flac,
            FileType::Mpeg,
            FileType::Mp4,
            FileType::Mpc,
            FileType::Opus,
            FileType::Vorbis,
            FileType::Speex,
            FileType::Wav,
            FileType::WavPack,
        ] {
            assert!(
                is_tag_writable_for_file(ft, ft.primary_tag_type()),
                "primary tag should be writable for {:?}",
                ft
            );
        }
    }

    #[test]
    fn prefers_apev2_over_id3v1_for_mp3_without_id3v2() {
        // 模拟 lofty MpegFile 字段顺序：tags[0] = Id3v1（GBK 错解为 Latin-1），tags[1] = Ape（UTF-8）
        let (gbk_title, _, _) = GB18030.encode("晴天");
        let mojibake_title: String = gbk_title.iter().map(|&b| b as char).collect();

        let mut id3v1 = Tag::new(TagType::Id3v1);
        id3v1.set_title(mojibake_title);
        id3v1.insert_text(ItemKey::Year, "2003".to_string());

        let mut ape = Tag::new(TagType::Ape);
        ape.set_title("晴天 (APEv2 完整标题)".to_string());
        ape.set_artist("周杰伦".to_string());
        ape.set_album("叶惠美".to_string());

        let tagged_file = TaggedFile::new(
            FileType::Mpeg,
            FileProperties::default(),
            vec![id3v1, ape],
        );

        let ordered = ordered_tags(&tagged_file);
        assert_eq!(ordered[0].tag_type(), TagType::Ape);
        assert_eq!(ordered[1].tag_type(), TagType::Id3v1);

        // open_for_write 合并复制到主标签 ID3v2 时，APEv2 应优先于 ID3v1，且保留 ID3v1 独有的年份
        let mut dst = Tag::new(TagType::Id3v2);
        copy_readable_fields_from_tags(&ordered, &mut dst);
        assert_eq!(dst.title().as_deref(), Some("晴天 (APEv2 完整标题)"));
        assert_eq!(dst.artist().as_deref(), Some("周杰伦"));
        assert_eq!(dst.album().as_deref(), Some("叶惠美"));
        assert_eq!(parse_year_from_tag(&dst), Some(2003));
    }

    #[test]
    fn repairs_gbk_and_utf8_in_id3v1_without_corrupting_real_latin1() {
        // 1. 纯 ID3v1 中的 GBK 中文应被准确修复
        let mut gbk_tag = Tag::new(TagType::Id3v1);
        let to_latin1 = |s: &str| -> String {
            let (bytes, _, _) = GB18030.encode(s);
            bytes.iter().map(|&b| b as char).collect()
        };
        gbk_tag.set_title(to_latin1("晴天"));
        gbk_tag.set_artist(to_latin1("周杰伦"));
        gbk_tag.set_album(to_latin1("叶惠美"));

        let enc = detect_tag_legacy_encoding(&gbk_tag);
        assert!(enc.is_some());
        assert_eq!(
            non_blank_repaired(gbk_tag.title().as_deref(), enc).as_deref(),
            Some("晴天")
        );
        assert_eq!(
            non_blank_repaired(gbk_tag.artist().as_deref(), enc).as_deref(),
            Some("周杰伦")
        );

        // 1b. 仅含单个极短 2 字 GBK 标题（4 字节）时也不能被 chardetng 误判成阿拉伯语等单字节编码
        let mut short_gbk_tag = Tag::new(TagType::Id3v1);
        short_gbk_tag.set_title(to_latin1("晴天"));
        let enc_short = detect_tag_legacy_encoding(&short_gbk_tag);
        assert_eq!(
            non_blank_repaired(short_gbk_tag.title().as_deref(), enc_short).as_deref(),
            Some("晴天")
        );

        // 2. 错标为 Latin-1 的 UTF-8 中文应恢复
        let utf8_as_latin1: String = "七里香".as_bytes().iter().map(|&b| b as char).collect();
        let mut utf8_tag = Tag::new(TagType::Id3v1);
        utf8_tag.set_title(utf8_as_latin1);
        let enc_utf8 = detect_tag_legacy_encoding(&utf8_tag);
        assert_eq!(
            non_blank_repaired(utf8_tag.title().as_deref(), enc_utf8).as_deref(),
            Some("七里香")
        );

        // 3. 真实西欧 Latin-1 重音字符绝不能被误判为 GBK
        let mut euro_tag = Tag::new(TagType::Id3v1);
        euro_tag.set_title("Café".to_string());
        euro_tag.set_artist("Björk".to_string());
        euro_tag.set_album("Chloé & Édith Piaf".to_string());
        let enc_euro = detect_tag_legacy_encoding(&euro_tag);
        assert_eq!(
            non_blank_repaired(euro_tag.title().as_deref(), enc_euro).as_deref(),
            Some("Café")
        );
        assert_eq!(
            non_blank_repaired(euro_tag.artist().as_deref(), enc_euro).as_deref(),
            Some("Björk")
        );
        assert_eq!(
            non_blank_repaired(euro_tag.album().as_deref(), enc_euro).as_deref(),
            Some("Chloé & Édith Piaf")
        );
    }

    #[test]
    fn processes_cover_resolution_and_file_size_limits() {
        // 生成一张带丰富高频纹理的 1200×900 图片（压缩前体积较大）
        let mut img = RgbImage::new(1200, 900);
        for (x, y, pixel) in img.enumerate_pixels_mut() {
            let r = ((x * 7 + y * 13) % 256) as u8;
            let g = ((x * 17 ^ y * 29) % 256) as u8;
            let b = ((x * 31 + y * 3) % 256) as u8;
            *pixel = Rgb([r, g, b]);
        }
        let dyn_img = DynamicImage::ImageRgb8(img);
        let png_bytes = encode_png(&dyn_img).unwrap();
        assert!(png_bytes.len() > 200_000);

        // 1. 仅缩放分辨率到 600px
        let resized = process_cover_image(
            png_bytes.clone(),
            CoverProcessOptions {
                max_dimension: Some(600),
                max_size_bytes: None,
                jpeg_quality: None,
            },
        )
        .unwrap();
        assert_eq!(resized.width, 600);
        assert_eq!(resized.height, 450);

        // 2. 同时限制分辨率 800px 与体积 <= 80 KB
        let compressed = process_cover_image(
            png_bytes.clone(),
            CoverProcessOptions {
                max_dimension: Some(800),
                max_size_bytes: Some(80 * 1024),
                jpeg_quality: Some(90),
            },
        )
        .unwrap();
        assert!(compressed.width <= 800 && compressed.height <= 800);
        assert!(compressed.bytes.len() <= 80 * 1024);
        assert_eq!(compressed.mime, "image/jpeg");

        // 3. 缩略图生成（96×96）体积应极小
        let thumb = make_thumbnail_payload(&png_bytes, 96).unwrap();
        assert_eq!(thumb.width, 96);
        assert_eq!(thumb.height, 72);
        assert!(thumb.bytes.len() < 15 * 1024);
    }
}
