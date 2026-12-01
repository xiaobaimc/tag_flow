use flutter_rust_bridge::frb;
use std::path::Path;

use lofty::config::{ParseOptions, ParsingMode, WriteOptions};
use lofty::file::{AudioFile, FileType, TaggedFile, TaggedFileExt};
use lofty::picture::{MimeType, Picture, PictureType};
use lofty::probe::Probe;
use lofty::tag::{Accessor, ItemKey, Tag, TagExt, TagType};

#[derive(Default, Debug)]
#[frb(non_opaque)]
pub struct AudioTagReadOptions {
    /// 是否回传封面原图字节（列表扫描时设为 false，按需展示封面时设为 true）
    pub need_cover: bool,
    /// 是否探测文件是否存在内嵌封面及其字节大小/MIME（不跨 FFI 回传图片字节）
    pub probe_cover_meta: bool,
    pub need_lyrics: bool,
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
    pub lyrics: Option<String>,
    pub duration_ms: Option<u64>,
    pub bitrate: Option<u32>,
    pub sample_rate: Option<u32>,
    pub format: Option<String>,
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
    let want_cover_info = options.need_cover || options.probe_cover_meta;
    if let Ok(probe) = Probe::open(path) {
        if let Ok(file) = probe
            .options(build_parse_options(options, ParsingMode::BestAttempt))
            .read()
        {
            let has_tag = file.primary_tag().is_some() || !file.tags().is_empty();
            let has_cover = !want_cover_info
                || file
                    .primary_tag()
                    .and_then(|t| t.pictures().first())
                    .is_some();

            if has_tag && has_cover {
                return Ok(file);
            }
        }
    }

    Probe::open(path)
        .map_err(|e| e.to_string())?
        .options(build_parse_options(options, ParsingMode::Relaxed))
        .read()
        .map_err(|e| e.to_string())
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

/// 当文件仅含只读附属标签（例如 FLAC 中只有 ID3v2）且尚无主可写标签时，
/// 将可读的基础字段复制到新建的主可写标签中，避免部分补全写入时丢失原有元数据。
fn copy_readable_fields(src: &Tag, dst: &mut Tag) {
    if let Some(v) = src.title() {
        dst.set_title(v.into_owned());
    }
    if let Some(v) = src.artist() {
        dst.set_artist(v.into_owned());
    }
    if let Some(v) = src.album() {
        dst.set_album(v.into_owned());
    }
    if let Some(v) = src.get_string(ItemKey::AlbumArtist) {
        dst.insert_text(ItemKey::AlbumArtist, v.to_string());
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
    if let Some(v) = src.genre() {
        dst.set_genre(v.into_owned());
    }
    if let Some(v) = src.get_string(ItemKey::Composer) {
        dst.insert_text(ItemKey::Composer, v.to_string());
    }
    if let Some(v) = src.comment() {
        dst.set_comment(v.into_owned());
    }
    if let Some(v) = src
        .get_string(ItemKey::Lyrics)
        .or_else(|| src.get_string(ItemKey::UnsyncLyrics))
    {
        write_lyrics_to_tag(dst, v.to_string());
    }
    for pic in src.pictures() {
        dst.push_picture(pic.clone());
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
        if let Some(fallback) = tagged_file.first_tag() {
            copy_readable_fields(fallback, &mut tag);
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
        lyrics: None,
        duration_ms: None,
        bitrate: None,
        sample_rate: None,
        format: Some(format!("{:?}", tagged_file.file_type())),
    };

    if let Some(tag) = tagged_file
        .primary_tag()
        .or_else(|| tagged_file.first_tag())
    {
        info.title = tag.title().map(|s| s.to_string());
        info.artist = tag.artist().map(|s| s.to_string());
        info.album = tag.album().map(|s| s.to_string());
        info.album_artist = tag.get_string(ItemKey::AlbumArtist).map(|s| s.to_string());
        info.year = parse_year_from_tag(tag);
        info.track_number = tag.track().or_else(|| {
            tag.get_string(ItemKey::TrackNumber)
                .and_then(|s| s.split('/').next()?.trim().parse::<u32>().ok())
        });
        info.track_total = tag.track_total();
        info.disc_number = tag.disk();
        info.disc_total = tag.disk_total();
        info.genre = tag.genre().map(|s| s.to_string());
        info.composer = tag.get_string(ItemKey::Composer).map(|s| s.to_string());
        info.comment = tag.comment().map(|s| s.to_string());

        if options.need_cover || options.probe_cover_meta {
            if let Some(pic) = tag
                .pictures()
                .iter()
                .find(|p| p.pic_type() == PictureType::CoverFront)
                .or_else(|| tag.pictures().first())
            {
                let data = pic.data();
                if !data.is_empty() {
                    info.has_cover = true;
                    info.cover_size = Some(data.len() as u64);
                    info.cover_mime = pic.mime_type().map(|m| m.as_str().to_string());
                    if options.need_cover {
                        info.cover = Some(data.to_vec());
                    }
                }
            }
        }

        if options.need_lyrics {
            info.lyrics = tag
                .get_string(ItemKey::Lyrics)
                .or_else(|| tag.get_string(ItemKey::UnsyncLyrics))
                .map(|s| s.to_string());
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
        // 只读附属标签
        assert!(!is_tag_writable_for_file(FileType::Flac, TagType::Id3v2));
        assert!(!is_tag_writable_for_file(FileType::Ape, TagType::Id3v2));
        assert!(!is_tag_writable_for_file(FileType::Mpc, TagType::Id3v2));
        assert!(!is_tag_writable_for_file(FileType::Mpc, TagType::Id3v1));

        // 全部 13 种官方格式的主标签均可写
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
}

