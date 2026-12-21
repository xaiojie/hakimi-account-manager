use chrono::{DateTime, Datelike, Duration, Local, NaiveDate, TimeZone, Timelike, Utc};
use once_cell::sync::Lazy;
use rusqlite::{Connection, OpenFlags};
use serde::Serialize;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Instant, UNIX_EPOCH};

const MAX_POSITIVE_I64: u64 = 0x7fff_ffff_ffff_ffff;

#[derive(Debug, Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenUsageTotals {
    pub input_tokens: u64,
    pub thinking_tokens: u64,
    pub output_tokens: u64,
    pub cache_read_tokens: u64,
    pub cache_write_tokens: u64,
    pub total_tokens: u64,
    pub turn_count: usize,
    pub cache_hit_rate_percent: i32,
}

impl TokenUsageTotals {
    fn finalize(&mut self) {
        self.total_tokens = self
            .input_tokens
            .saturating_add(self.thinking_tokens)
            .saturating_add(self.output_tokens)
            .saturating_add(self.cache_read_tokens)
            .saturating_add(self.cache_write_tokens);
        let denom = self.input_tokens.saturating_add(self.cache_read_tokens);
        self.cache_hit_rate_percent = if denom > 0 {
            ((self.cache_read_tokens as f64 / denom as f64) * 100.0).round() as i32
        } else {
            0
        };
    }

    fn add_turn(&mut self, t: &CachedTurnRecord) {
        self.input_tokens = self.input_tokens.saturating_add(t.input_tokens);
        self.thinking_tokens = self.thinking_tokens.saturating_add(t.thinking_tokens);
        self.output_tokens = self.output_tokens.saturating_add(t.output_tokens);
        self.cache_read_tokens = self.cache_read_tokens.saturating_add(t.cache_read_tokens);
        self.cache_write_tokens = self.cache_write_tokens.saturating_add(t.cache_write_tokens);
        self.turn_count += 1;
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenUsageTrendPoint {
    pub id: String,
    pub label: String,
    pub full_label: String,
    pub input_tokens: u64,
    pub thinking_tokens: u64,
    pub output_tokens: u64,
    pub cache_read_tokens: u64,
    pub cache_write_tokens: u64,
    pub total_tokens: u64,
    pub turn_count: usize,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenUsageHeatmapDay {
    pub id: String,
    pub date_label: String,
    pub total_tokens: u64,
    pub turn_count: usize,
    pub intensity: i32,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenUsageModelRow {
    pub id: String,
    pub model_name: String,
    pub input_tokens: u64,
    pub thinking_tokens: u64,
    pub output_tokens: u64,
    pub cache_read_tokens: u64,
    pub cache_write_tokens: u64,
    pub total_tokens: u64,
    pub turn_count: usize,
    pub share_percent: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenUsageWorkspaceRow {
    pub id: String,
    pub workspace_name: String,
    pub workspace_path: String,
    pub total_tokens: u64,
    pub turn_count: usize,
    pub conversation_count: usize,
    pub share_percent: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenUsageConversationRow {
    pub id: String,
    pub title: String,
    pub workspace_name: String,
    pub source: String,
    pub primary_model: String,
    pub last_modified_ts: i64,
    pub input_tokens: u64,
    pub thinking_tokens: u64,
    pub output_tokens: u64,
    pub cache_read_tokens: u64,
    pub cache_write_tokens: u64,
    pub total_tokens: u64,
    pub turn_count: usize,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenUsageDashboardSnapshot {
    pub range: String,
    pub source_filter: String,
    pub granularity: String,
    pub totals: TokenUsageTotals,
    pub conversation_count: usize,
    pub desktop_conversation_count: usize,
    pub cli_conversation_count: usize,
    pub active_days: usize,
    pub trend: Vec<TokenUsageTrendPoint>,
    pub heatmap: Vec<TokenUsageHeatmapDay>,
    pub by_model: Vec<TokenUsageModelRow>,
    pub by_workspace: Vec<TokenUsageWorkspaceRow>,
    pub conversations: Vec<TokenUsageConversationRow>,
    pub scanned_at_ts: i64,
    pub scan_duration_ms: u64,
}

#[derive(Debug, Clone)]
struct CachedTurnRecord {
    timestamp: i64,
    model_name: String,
    input_tokens: u64,
    thinking_tokens: u64,
    output_tokens: u64,
    cache_read_tokens: u64,
    cache_write_tokens: u64,
}

#[derive(Debug, Clone)]
struct CachedConversationRecord {
    id: String,
    source: String, // "desktop" | "cli"
    title: String,
    workspace_path: String,
    workspace_name: String,
    last_modified_ts: i64,
    turns: Vec<CachedTurnRecord>,
}

#[derive(Debug, Clone)]
struct FileCacheEntry {
    mtime_secs: i64,
    size: u64,
    turns: Vec<CachedTurnRecord>,
}

#[derive(Debug, Clone)]
struct SummaryMeta {
    title: String,
    workspace_path: String,
    workspace_name: String,
    last_modified_ts: Option<i64>,
}

#[derive(Default)]
struct ScannerCache {
    file_cache: HashMap<String, FileCacheEntry>,
    conversations: Vec<CachedConversationRecord>,
    last_scan_ts: Option<i64>,
}

static CACHE: Lazy<Mutex<ScannerCache>> = Lazy::new(|| Mutex::new(ScannerCache::default()));

// MARK: - Protobuf Wire Decoder

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProtoUsage {
    pub model_enum: Option<u64>,
    pub input_tokens: u64,
    pub thinking_tokens: u64,
    pub output_tokens: u64,
    pub cache_read_tokens: u64,
    pub cache_write_tokens: u64,
}

impl ProtoUsage {
    pub fn total_tokens(&self) -> u64 {
        self.input_tokens
            .saturating_add(self.thinking_tokens)
            .saturating_add(self.output_tokens)
            .saturating_add(self.cache_read_tokens)
            .saturating_add(self.cache_write_tokens)
    }
}

#[derive(Debug, Clone, Default)]
pub struct ProtoStepMetadata {
    pub timestamp_secs: Option<i64>,
    pub usage: Option<ProtoUsage>,
    pub fallback_model_enum: Option<u64>,
}

#[derive(Debug, Clone, Default)]
pub struct ProtoGenMetadata {
    pub step_indices: Vec<i64>,
    pub model_enum_numeric: Option<u64>,
    pub model_placeholder: Option<String>,
    pub response_model: Option<String>,
    pub usage: Option<ProtoUsage>,
}

enum WireValue<'a> {
    Varint(u64),
    Bytes(&'a [u8]),
    Fixed,
}

fn read_varint(data: &[u8], offset: &mut usize) -> Option<u64> {
    let mut result: u64 = 0;
    for i in 0..10 {
        if *offset >= data.len() {
            return None;
        }
        let byte = data[*offset];
        *offset += 1;
        if i == 9 {
            if byte > 0x01 {
                return None;
            }
            result |= (byte as u64) << 63;
            return Some(result);
        }
        result |= ((byte & 0x7f) as u64) << (i * 7);
        if (byte & 0x80) == 0 {
            return Some(result);
        }
    }
    None
}

fn visit_fields<'a, F>(data: &'a [u8], mut f: F)
where
    F: FnMut(u32, WireValue<'a>),
{
    let mut offset = 0usize;
    while offset < data.len() {
        let Some(tag) = read_varint(data, &mut offset) else {
            break;
        };
        let field_num = (tag >> 3) as u32;
        let wire_type = (tag & 0x07) as u8;
        if field_num == 0 {
            break;
        }
        match wire_type {
            0 => {
                let Some(v) = read_varint(data, &mut offset) else {
                    break;
                };
                f(field_num, WireValue::Varint(v));
            }
            1 => {
                if offset + 8 > data.len() {
                    break;
                }
                offset += 8;
                f(field_num, WireValue::Fixed);
            }
            2 => {
                let Some(len_u64) = read_varint(data, &mut offset) else {
                    break;
                };
                let len = len_u64 as usize;
                if offset.saturating_add(len) > data.len() {
                    break;
                }
                let slice = &data[offset..offset + len];
                offset += len;
                f(field_num, WireValue::Bytes(slice));
            }
            5 => {
                if offset + 4 > data.len() {
                    break;
                }
                offset += 4;
                f(field_num, WireValue::Fixed);
            }
            _ => break,
        }
    }
}

fn safe_token_count(v: u64) -> u64 {
    if v > MAX_POSITIVE_I64 {
        0
    } else {
        v
    }
}

fn parse_timestamp(data: &[u8]) -> Option<i64> {
    let mut secs: Option<u64> = None;
    visit_fields(data, |num, val| {
        if num == 1 {
            if let WireValue::Varint(v) = val {
                secs = Some(v);
            }
        }
    });
    let s = secs?;
    if s > 0 && s <= MAX_POSITIVE_I64 {
        Some(s as i64)
    } else {
        None
    }
}

pub fn parse_proto_usage(data: &[u8]) -> Option<ProtoUsage> {
    if data.is_empty() {
        return None;
    }
    let mut model_enum: Option<u64> = None;
    let mut input: u64 = 0;
    let mut raw_combined_out: Option<u64> = None;
    let mut cache_write: u64 = 0;
    let mut cache_read: u64 = 0;
    let mut thinking: u64 = 0;
    let mut response_out: Option<u64> = None;
    let mut saw_any = false;

    visit_fields(data, |num, val| {
        if let WireValue::Varint(v) = val {
            match num {
                1 => {
                    saw_any = true;
                    if v > 0 && v <= MAX_POSITIVE_I64 {
                        model_enum = Some(v);
                    }
                }
                2 => {
                    saw_any = true;
                    input = safe_token_count(v);
                }
                3 => {
                    saw_any = true;
                    raw_combined_out = Some(safe_token_count(v));
                }
                4 => {
                    saw_any = true;
                    cache_write = safe_token_count(v);
                }
                5 => {
                    saw_any = true;
                    cache_read = safe_token_count(v);
                }
                9 => {
                    saw_any = true;
                    thinking = safe_token_count(v);
                }
                10 => {
                    saw_any = true;
                    response_out = Some(safe_token_count(v));
                }
                _ => {}
            }
        }
    });

    if !saw_any {
        return None;
    }

    let output = match response_out {
        Some(explicit) => explicit,
        None => raw_combined_out.unwrap_or(0).saturating_sub(thinking),
    };

    let usage = ProtoUsage {
        model_enum,
        input_tokens: input,
        thinking_tokens: thinking,
        output_tokens: output,
        cache_read_tokens: cache_read,
        cache_write_tokens: cache_write,
    };
    if usage.total_tokens() > 0 {
        Some(usage)
    } else {
        None
    }
}

pub fn parse_proto_step_metadata(data: &[u8]) -> ProtoStepMetadata {
    let mut out = ProtoStepMetadata::default();
    visit_fields(data, |num, val| match (num, val) {
        (1, WireValue::Bytes(b)) => out.timestamp_secs = parse_timestamp(b),
        (9, WireValue::Bytes(b)) => out.usage = parse_proto_usage(b),
        (11, WireValue::Varint(v)) if v > 0 && v <= MAX_POSITIVE_I64 => {
            out.fallback_model_enum = Some(v);
        }
        _ => {}
    });
    out
}

pub fn parse_proto_gen_metadata(data: &[u8]) -> ProtoGenMetadata {
    let mut out = ProtoGenMetadata::default();
    visit_fields(data, |num, val| match (num, val) {
        (1, WireValue::Bytes(inner)) => {
            visit_fields(inner, |inum, ival| match (inum, ival) {
                (3, WireValue::Varint(v)) if v > 0 && v <= MAX_POSITIVE_I64 => {
                    out.model_enum_numeric = Some(v);
                }
                (4, WireValue::Bytes(b)) => {
                    if let Some(u) = parse_proto_usage(b) {
                        out.usage = Some(u);
                    }
                }
                (19, WireValue::Bytes(b)) => {
                    if let Ok(s) = std::str::from_utf8(b) {
                        let t = s.trim();
                        if !t.is_empty() {
                            out.response_model = Some(t.to_string());
                        }
                    }
                }
                (20, WireValue::Bytes(kv)) => {
                    let mut k: Option<String> = None;
                    let mut v: Option<String> = None;
                    visit_fields(kv, |knum, kval| {
                        if let WireValue::Bytes(kb) = kval {
                            if let Ok(s) = std::str::from_utf8(kb) {
                                if knum == 1 {
                                    k = Some(s.trim().to_string());
                                } else if knum == 2 {
                                    v = Some(s.trim().to_string());
                                }
                            }
                        }
                    });
                    if let (Some(kk), Some(vv)) = (k, v) {
                        if !vv.is_empty() && (kk == "model_enum" || kk == "model") {
                            out.model_placeholder = Some(vv);
                        }
                    }
                }
                _ => {}
            });
        }
        (2, WireValue::Varint(v)) => {
            if v <= MAX_POSITIVE_I64 {
                out.step_indices.push(v as i64);
            }
        }
        (2, WireValue::Bytes(packed)) => {
            let mut off = 0usize;
            while off < packed.len() {
                if let Some(v) = read_varint(packed, &mut off) {
                    if v <= MAX_POSITIVE_I64 {
                        out.step_indices.push(v as i64);
                    }
                } else {
                    break;
                }
            }
        }
        _ => {}
    });
    out
}

pub fn display_model_name(raw: Option<&str>, model_enum: Option<u64>) -> String {
    if let Some(r) = raw.map(str::trim).filter(|s| !s.is_empty()) {
        let lower = r.to_lowercase();
        if lower.contains("neon") {
            return "Gemini 4 Neon".to_string();
        }
        if lower.contains("hydrogen") {
            return "Gemini 4 Hydrogen".to_string();
        }
        if lower.contains("carbon") {
            return "Gemini 4 Carbon".to_string();
        }
        if lower.contains("helium") {
            return "Gemini 4 Helium".to_string();
        }
        if lower.contains("claude-opus-4-6") || lower.contains("claude-opus-4.6") {
            return "Claude Opus 4.6".to_string();
        }
        if lower.contains("claude-sonnet-4-6") || lower.contains("claude-sonnet-4.6") {
            return "Claude Sonnet 4.6".to_string();
        }
        if lower.contains("claude-opus-4-5") {
            return "Claude Opus 4.5".to_string();
        }
        if lower.contains("claude-sonnet-4-5") {
            return "Claude Sonnet 4.5".to_string();
        }
        if lower.contains("gemini-3") && lower.contains("pro") {
            return "Gemini 3 Pro".to_string();
        }
        if lower.contains("gemini-3") && lower.contains("flash") {
            return "Gemini 3 Flash".to_string();
        }
        if lower.contains("gemini-2.5-pro") {
            return "Gemini 2.5 Pro".to_string();
        }
        if lower.contains("gemini-2.5-flash") {
            return "Gemini 2.5 Flash".to_string();
        }
        if !lower.starts_with("model_placeholder_") {
            return r.to_string();
        }
    }
    if let Some(e) = model_enum.filter(|v| *v > 0) {
        return format!("Model #{e}");
    }
    "Antigravity Model".to_string()
}

// MARK: - Dashboard Builder

pub fn build_dashboard(
    range: &str,
    source_filter: &str,
    granularity: &str,
    force_rescan: bool,
) -> TokenUsageDashboardSnapshot {
    let home = dirs::home_dir().unwrap_or_else(|| PathBuf::from("."));
    let desktop_root = home.join(".gemini").join("antigravity");
    let cli_root = home.join(".gemini").join("antigravity-cli");
    build_dashboard_with_roots(
        range,
        source_filter,
        granularity,
        force_rescan,
        &desktop_root,
        &cli_root,
        false,
    )
}

pub fn build_dashboard_with_roots(
    range: &str,
    source_filter: &str,
    granularity: &str,
    force_rescan: bool,
    desktop_root: &Path,
    cli_root: &Path,
    bypass_global_cache: bool,
) -> TokenUsageDashboardSnapshot {
    let started = Instant::now();
    let now_ts = Utc::now().timestamp();

    let conversations = if !bypass_global_cache && !force_rescan {
        let cached = CACHE.lock().ok().and_then(|g| {
            if g.last_scan_ts.map(|t| now_ts - t < 8).unwrap_or(false) {
                Some(g.conversations.clone())
            } else {
                None
            }
        });
        if let Some(c) = cached {
            c
        } else {
            let mut scanned = scan_data_root(desktop_root, "desktop");
            scanned.extend(scan_data_root(cli_root, "cli"));
            if let Ok(mut g) = CACHE.lock() {
                g.conversations = scanned.clone();
                g.last_scan_ts = Some(now_ts);
            }
            scanned
        }
    } else {
        let mut scanned = scan_data_root(desktop_root, "desktop");
        scanned.extend(scan_data_root(cli_root, "cli"));
        if !bypass_global_cache {
            if let Ok(mut g) = CACHE.lock() {
                g.conversations = scanned.clone();
                g.last_scan_ts = Some(now_ts);
            }
        }
        scanned
    };

    aggregate(
        &conversations,
        range,
        source_filter,
        granularity,
        now_ts,
        started.elapsed().as_millis().max(1) as u64,
    )
}

fn scan_data_root(root: &Path, source: &str) -> Vec<CachedConversationRecord> {
    if !root.exists() {
        return Vec::new();
    }

    let summaries = read_conversation_summaries(&root.join("conversation_summaries.db"));

    let mut db_by_id: HashMap<String, PathBuf> = HashMap::new();
    let convs_dir = root.join("conversations");
    if let Ok(entries) = fs::read_dir(&convs_dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            if path
                .extension()
                .and_then(|s| s.to_str())
                .map(|s| s.eq_ignore_ascii_case("db"))
                .unwrap_or(false)
            {
                if let Some(stem) = path.file_stem().and_then(|s| s.to_str()) {
                    db_by_id.insert(stem.to_string(), path);
                }
            }
        }
    }

    let mut jsonl_by_id: HashMap<String, PathBuf> = HashMap::new();
    let brain_dir = root.join("brain");
    if let Ok(entries) = fs::read_dir(&brain_dir) {
        for entry in entries.flatten() {
            let dir = entry.path();
            if !dir.is_dir() {
                continue;
            }
            if let Some(conv_id) = dir.file_name().and_then(|s| s.to_str()) {
                let transcript = dir
                    .join(".system_generated")
                    .join("logs")
                    .join("transcript.jsonl");
                if transcript.is_file() {
                    jsonl_by_id.insert(conv_id.to_string(), transcript);
                }
            }
        }
    }

    let mut all_ids: HashSet<String> = HashSet::new();
    all_ids.extend(db_by_id.keys().cloned());
    all_ids.extend(jsonl_by_id.keys().cloned());

    let mut out = Vec::with_capacity(all_ids.len());
    for conv_id in all_ids {
        let mut turns: Vec<CachedTurnRecord> = Vec::new();
        let mut fallback_ts: i64 = 0;

        if let Some(db_path) = db_by_id.get(&conv_id) {
            let (t, mtime) = load_cached_or_parse_sqlite(db_path);
            turns = t;
            fallback_ts = fallback_ts.max(mtime);
        }
        if turns.is_empty() {
            if let Some(jsonl_path) = jsonl_by_id.get(&conv_id) {
                let (t, mtime) = load_cached_or_parse_jsonl(jsonl_path);
                turns = t;
                fallback_ts = fallback_ts.max(mtime);
            }
        }
        if turns.is_empty() {
            continue;
        }

        let meta = summaries.get(&conv_id);
        let title = meta
            .map(|m| m.title.as_str())
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| {
                let short: String = conv_id.chars().take(8).collect();
                format!("会话 {short}")
            });
        let ws_path = meta.map(|m| m.workspace_path.clone()).unwrap_or_default();
        let ws_name = meta
            .map(|m| m.workspace_name.as_str())
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| "独立对话".to_string());
        let latest_turn = turns.iter().map(|t| t.timestamp).max().unwrap_or(fallback_ts);
        let last_mod = meta
            .and_then(|m| m.last_modified_ts)
            .unwrap_or(0)
            .max(latest_turn);

        out.push(CachedConversationRecord {
            id: format!("{source}::{conv_id}"),
            source: source.to_string(),
            title,
            workspace_path: ws_path,
            workspace_name: ws_name,
            last_modified_ts: last_mod,
            turns,
        });
    }
    out
}

fn read_conversation_summaries(db_path: &Path) -> HashMap<String, SummaryMeta> {
    let mut map = HashMap::new();
    if !db_path.is_file() {
        return map;
    }
    let flags = OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX;
    let Ok(conn) = Connection::open_with_flags(db_path, flags) else {
        return map;
    };
    let _ = conn.busy_timeout(std::time::Duration::from_millis(150));

    let Ok(mut stmt) = conn.prepare(
        "SELECT conversation_id, title, workspace_uris, last_modified_time FROM conversation_summaries",
    ) else {
        return map;
    };
    let Ok(rows) = stmt.query_map([], |row| {
        let id: String = row.get(0)?;
        let title: Option<String> = row.get(1).ok();
        let ws_raw: Option<String> = row.get(2).ok();
        let lm_raw: Option<String> = row.get(3).ok();
        Ok((id, title, ws_raw, lm_raw))
    }) else {
        return map;
    };

    for row in rows.flatten() {
        let (id, title, ws_raw, lm_raw) = row;
        let (ws_path, ws_name) = parse_workspace_uri(ws_raw.as_deref().unwrap_or(""));
        let lm_ts = lm_raw.as_deref().and_then(parse_datetime_str);
        map.insert(
            id,
            SummaryMeta {
                title: title.unwrap_or_default().trim().to_string(),
                workspace_path: ws_path,
                workspace_name: ws_name,
                last_modified_ts: lm_ts,
            },
        );
    }
    map
}

fn file_mtime_and_size(path: &Path) -> (i64, u64) {
    let Ok(meta) = fs::metadata(path) else {
        return (0, 0);
    };
    let mtime = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    (mtime, meta.len())
}

fn load_cached_or_parse_sqlite(db_path: &Path) -> (Vec<CachedTurnRecord>, i64) {
    let (mtime, size) = file_mtime_and_size(db_path);
    let key = format!("db::{}", db_path.to_string_lossy());
    if let Ok(g) = CACHE.lock() {
        if let Some(hit) = g.file_cache.get(&key) {
            if hit.mtime_secs == mtime && hit.size == size {
                return (hit.turns.clone(), mtime);
            }
        }
    }
    let turns = parse_sqlite_conversation(db_path, mtime.max(1));
    if let Ok(mut g) = CACHE.lock() {
        g.file_cache.insert(
            key,
            FileCacheEntry {
                mtime_secs: mtime,
                size,
                turns: turns.clone(),
            },
        );
    }
    (turns, mtime)
}

fn parse_sqlite_conversation(db_path: &Path, fallback_ts: i64) -> Vec<CachedTurnRecord> {
    let flags = OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX;
    let Ok(conn) = Connection::open_with_flags(db_path, flags) else {
        return Vec::new();
    };
    let _ = conn.busy_timeout(std::time::Duration::from_millis(150));

    let mut step_ts: HashMap<i64, i64> = HashMap::new();
    let mut step_usages: Vec<(i64, ProtoUsage, Option<u64>)> = Vec::new();

    if let Ok(mut stmt) = conn.prepare("SELECT idx, metadata FROM steps") {
        if let Ok(rows) = stmt.query_map([], |row| {
            let idx: i64 = row.get(0)?;
            let blob: Vec<u8> = row.get(1)?;
            Ok((idx, blob))
        }) {
            for (idx, blob) in rows.flatten() {
                if blob.is_empty() {
                    continue;
                }
                let parsed = parse_proto_step_metadata(&blob);
                if let Some(ts) = parsed.timestamp_secs {
                    step_ts.insert(idx, ts);
                }
                if let Some(u) = parsed.usage {
                    step_usages.push((idx, u, parsed.fallback_model_enum));
                }
            }
        }
    }

    let mut covered_steps: HashSet<i64> = HashSet::new();
    let mut turns: Vec<CachedTurnRecord> = Vec::new();

    if let Ok(mut stmt) = conn.prepare("SELECT data FROM gen_metadata") {
        if let Ok(rows) = stmt.query_map([], |row| row.get::<_, Vec<u8>>(0)) {
            for blob in rows.flatten() {
                if blob.is_empty() {
                    continue;
                }
                let gen = parse_proto_gen_metadata(&blob);
                let Some(u) = gen.usage else {
                    continue;
                };
                for idx in &gen.step_indices {
                    covered_steps.insert(*idx);
                }
                let ts = gen
                    .step_indices
                    .iter()
                    .find_map(|idx| step_ts.get(idx).copied())
                    .unwrap_or(fallback_ts);
                let model_raw = gen
                    .response_model
                    .as_deref()
                    .or(gen.model_placeholder.as_deref());
                let model_name = display_model_name(model_raw, u.model_enum.or(gen.model_enum_numeric));
                turns.push(CachedTurnRecord {
                    timestamp: ts,
                    model_name,
                    input_tokens: u.input_tokens,
                    thinking_tokens: u.thinking_tokens,
                    output_tokens: u.output_tokens,
                    cache_read_tokens: u.cache_read_tokens,
                    cache_write_tokens: u.cache_write_tokens,
                });
            }
        }
    }

    for (idx, u, fallback_enum) in step_usages {
        if covered_steps.contains(&idx) {
            continue;
        }
        let ts = step_ts.get(&idx).copied().unwrap_or(fallback_ts);
        let model_name = display_model_name(None, u.model_enum.or(fallback_enum));
        turns.push(CachedTurnRecord {
            timestamp: ts,
            model_name,
            input_tokens: u.input_tokens,
            thinking_tokens: u.thinking_tokens,
            output_tokens: u.output_tokens,
            cache_read_tokens: u.cache_read_tokens,
            cache_write_tokens: u.cache_write_tokens,
        });
    }

    turns
}

fn load_cached_or_parse_jsonl(path: &Path) -> (Vec<CachedTurnRecord>, i64) {
    let (mtime, size) = file_mtime_and_size(path);
    let key = format!("jsonl::{}", path.to_string_lossy());
    if let Ok(g) = CACHE.lock() {
        if let Some(hit) = g.file_cache.get(&key) {
            if hit.mtime_secs == mtime && hit.size == size {
                return (hit.turns.clone(), mtime);
            }
        }
    }
    let text = fs::read_to_string(path).unwrap_or_default();
    let turns = parse_transcript_jsonl_str(&text, mtime.max(1));
    if let Ok(mut g) = CACHE.lock() {
        g.file_cache.insert(
            key,
            FileCacheEntry {
                mtime_secs: mtime,
                size,
                turns: turns.clone(),
            },
        );
    }
    (turns, mtime)
}

fn parse_transcript_jsonl_str(text: &str, fallback_ts: i64) -> Vec<CachedTurnRecord> {
    let mut turns = Vec::new();
    for line in text.lines() {
        if !(line.contains("input_tokens")
            || line.contains("output_tokens")
            || line.contains("promptTokenCount")
            || line.contains("candidatesTokenCount"))
        {
            continue;
        }
        let Ok(val) = serde_json::from_str::<serde_json::Value>(line) else {
            continue;
        };
        let has_nested = val.get("usage").and_then(|u| u.as_object()).is_some();
        let usage_obj = val.get("usage").unwrap_or(&val);
        let pick = |keys: &[&str]| -> u64 {
            for k in keys {
                if let Some(n) = usage_obj.get(*k).and_then(|v| v.as_u64()) {
                    return n;
                }
                if let Some(n) = val.get(*k).and_then(|v| v.as_u64()) {
                    return n;
                }
            }
            0
        };
        let input = pick(&["input_tokens", "promptTokenCount", "prompt_tokens"]);
        let raw_out = pick(&["output_tokens", "candidatesTokenCount", "completion_tokens"]);
        let thinking = pick(&["thinking_tokens", "thoughtsTokenCount", "reasoning_tokens"]);
        let cache_read = pick(&[
            "cache_read_tokens",
            "cache_read_input_tokens",
            "cachedContentTokenCount",
        ]);
        let cache_write = pick(&["cache_write_tokens", "cache_creation_input_tokens"]);
        let output = if has_nested {
            raw_out
        } else if thinking > 0 && raw_out >= thinking {
            raw_out - thinking
        } else {
            raw_out
        };
        if input == 0 && output == 0 && thinking == 0 && cache_read == 0 && cache_write == 0 {
            continue;
        }
        let ts = val
            .get("created_at")
            .or_else(|| val.get("timestamp"))
            .and_then(|v| v.as_str())
            .and_then(parse_datetime_str)
            .unwrap_or(fallback_ts);
        let model_name = display_model_name(val.get("model").and_then(|v| v.as_str()), None);
        turns.push(CachedTurnRecord {
            timestamp: ts,
            model_name,
            input_tokens: input,
            thinking_tokens: thinking,
            output_tokens: output,
            cache_read_tokens: cache_read,
            cache_write_tokens: cache_write,
        });
    }
    turns
}

fn aggregate(
    conversations: &[CachedConversationRecord],
    range: &str,
    source_filter: &str,
    granularity: &str,
    now_ts: i64,
    scan_duration_ms: u64,
) -> TokenUsageDashboardSnapshot {
    let now_local = Local
        .timestamp_opt(now_ts, 0)
        .single()
        .unwrap_or_else(Local::now);
    let today = now_local.date_naive();

    let cutoff_ts: Option<i64> = match range {
        "today" => local_day_start_ts(today),
        "7d" => local_day_start_ts(today - Duration::days(6)),
        "30d" => local_day_start_ts(today - Duration::days(29)),
        "month" => NaiveDate::from_ymd_opt(today.year(), today.month(), 1)
            .and_then(local_day_start_ts),
        _ => None, // "all"
    };

    let heatmap_days: i64 = 16 * 7;
    let heatmap_start = today - Duration::days(heatmap_days - 1);
    let heatmap_start_ts = local_day_start_ts(heatmap_start).unwrap_or(0);

    let mut totals = TokenUsageTotals::default();
    let mut conv_count = 0usize;
    let mut desktop_conv_count = 0usize;
    let mut cli_conv_count = 0usize;
    let mut active_day_set: HashSet<String> = HashSet::new();

    #[derive(Default)]
    struct BucketAcc {
        label: String,
        full_label: String,
        totals: TokenUsageTotals,
    }
    let mut trend_map: HashMap<String, BucketAcc> = HashMap::new();
    let mut heatmap_map: HashMap<String, (u64, usize)> = HashMap::new();
    let mut model_map: HashMap<String, TokenUsageTotals> = HashMap::new();
    let mut ws_map: HashMap<String, (String, String, u64, usize, usize)> = HashMap::new();
    let mut conv_rows: Vec<TokenUsageConversationRow> = Vec::new();

    for conv in conversations {
        if source_filter == "desktop" && conv.source != "desktop" {
            continue;
        }
        if source_filter == "cli" && conv.source != "cli" {
            continue;
        }

        let mut conv_totals = TokenUsageTotals::default();
        let mut conv_model_tokens: HashMap<String, u64> = HashMap::new();
        let mut matched_turns = 0usize;

        for turn in &conv.turns {
            let turn_dt = Local
                .timestamp_opt(turn.timestamp, 0)
                .single()
                .unwrap_or(now_local);
            let turn_total = turn
                .input_tokens
                .saturating_add(turn.thinking_tokens)
                .saturating_add(turn.output_tokens)
                .saturating_add(turn.cache_read_tokens)
                .saturating_add(turn.cache_write_tokens);

            if turn.timestamp >= heatmap_start_ts {
                let dkey = turn_dt.format("%Y-%m-%d").to_string();
                let e = heatmap_map.entry(dkey).or_insert((0, 0));
                e.0 = e.0.saturating_add(turn_total);
                e.1 += 1;
            }

            if let Some(cut) = cutoff_ts {
                if turn.timestamp < cut {
                    continue;
                }
            }

            matched_turns += 1;
            totals.add_turn(turn);
            conv_totals.add_turn(turn);
            *conv_model_tokens.entry(turn.model_name.clone()).or_insert(0) += turn_total;

            let day_key = turn_dt.format("%Y-%m-%d").to_string();
            active_day_set.insert(day_key.clone());

            model_map
                .entry(turn.model_name.clone())
                .or_default()
                .add_turn(turn);

            let (bkey, blabel, bfull) = match granularity {
                "hour" => (
                    turn_dt.format("%Y-%m-%d %H").to_string(),
                    format!("{:02}:00", turn_dt.hour()),
                    turn_dt.format("%m/%d %H:00").to_string(),
                ),
                "week" => {
                    let iso = turn_dt.iso_week();
                    let wd = turn_dt.weekday().num_days_from_monday() as i64;
                    let mon = turn_dt.date_naive() - Duration::days(wd);
                    (
                        format!("{:04}-W{:02}", iso.year(), iso.week()),
                        format!("W{:02}", iso.week()),
                        format!("{} 周起", mon.format("%m/%d")),
                    )
                }
                _ => (
                    day_key.clone(),
                    turn_dt.format("%m/%d").to_string(),
                    day_key,
                ),
            };
            let b = trend_map.entry(bkey).or_insert_with(|| BucketAcc {
                label: blabel,
                full_label: bfull,
                totals: TokenUsageTotals::default(),
            });
            b.totals.add_turn(turn);
        }

        if matched_turns == 0 {
            continue;
        }

        conv_totals.finalize();
        conv_count += 1;
        if conv.source == "desktop" {
            desktop_conv_count += 1;
        } else {
            cli_conv_count += 1;
        }

        let ws_key = if conv.workspace_path.is_empty() {
            conv.workspace_name.clone()
        } else {
            conv.workspace_path.clone()
        };
        let ws_entry = ws_map.entry(ws_key).or_insert_with(|| {
            (
                conv.workspace_name.clone(),
                conv.workspace_path.clone(),
                0,
                0,
                0,
            )
        });
        ws_entry.2 = ws_entry.2.saturating_add(conv_totals.total_tokens);
        ws_entry.3 += conv_totals.turn_count;
        ws_entry.4 += 1;

        let primary_model = conv_model_tokens
            .into_iter()
            .max_by_key(|(_, v)| *v)
            .map(|(k, _)| k)
            .unwrap_or_else(|| "Antigravity Model".to_string());

        conv_rows.push(TokenUsageConversationRow {
            id: conv.id.clone(),
            title: conv.title.clone(),
            workspace_name: conv.workspace_name.clone(),
            source: conv.source.clone(),
            primary_model,
            last_modified_ts: conv.last_modified_ts,
            input_tokens: conv_totals.input_tokens,
            thinking_tokens: conv_totals.thinking_tokens,
            output_tokens: conv_totals.output_tokens,
            cache_read_tokens: conv_totals.cache_read_tokens,
            cache_write_tokens: conv_totals.cache_write_tokens,
            total_tokens: conv_totals.total_tokens,
            turn_count: conv_totals.turn_count,
        });
    }

    totals.finalize();

    // Build continuous trend buckets for day/hour ranges so charts have no awkward gaps
    let mut trend_points: Vec<TokenUsageTrendPoint> = Vec::new();
    if granularity == "day" && matches!(range, "7d" | "30d" | "today" | "month") {
        let span_days: i64 = match range {
            "today" => 1,
            "7d" => 7,
            "30d" => 30,
            "month" => today.day() as i64,
            _ => 30,
        };
        for offset in (0..span_days).rev() {
            let d = today - Duration::days(offset);
            let key = d.format("%Y-%m-%d").to_string();
            let mut acc = trend_map.remove(&key).unwrap_or_else(|| BucketAcc {
                label: d.format("%m/%d").to_string(),
                full_label: key.clone(),
                totals: TokenUsageTotals::default(),
            });
            acc.totals.finalize();
            trend_points.push(TokenUsageTrendPoint {
                id: key,
                label: acc.label,
                full_label: acc.full_label,
                input_tokens: acc.totals.input_tokens,
                thinking_tokens: acc.totals.thinking_tokens,
                output_tokens: acc.totals.output_tokens,
                cache_read_tokens: acc.totals.cache_read_tokens,
                cache_write_tokens: acc.totals.cache_write_tokens,
                total_tokens: acc.totals.total_tokens,
                turn_count: acc.totals.turn_count,
            });
        }
    } else if granularity == "hour" && range == "today" {
        for h in 0..24 {
            let key = format!("{} {:02}", today.format("%Y-%m-%d"), h);
            let mut acc = trend_map.remove(&key).unwrap_or_else(|| BucketAcc {
                label: format!("{h:02}:00"),
                full_label: format!("{} {h:02}:00", today.format("%m/%d")),
                totals: TokenUsageTotals::default(),
            });
            acc.totals.finalize();
            trend_points.push(TokenUsageTrendPoint {
                id: key,
                label: acc.label,
                full_label: acc.full_label,
                input_tokens: acc.totals.input_tokens,
                thinking_tokens: acc.totals.thinking_tokens,
                output_tokens: acc.totals.output_tokens,
                cache_read_tokens: acc.totals.cache_read_tokens,
                cache_write_tokens: acc.totals.cache_write_tokens,
                total_tokens: acc.totals.total_tokens,
                turn_count: acc.totals.turn_count,
            });
        }
    } else {
        let mut keys: Vec<String> = trend_map.keys().cloned().collect();
        keys.sort();
        for key in keys {
            if let Some(mut acc) = trend_map.remove(&key) {
                acc.totals.finalize();
                trend_points.push(TokenUsageTrendPoint {
                    id: key,
                    label: acc.label,
                    full_label: acc.full_label,
                    input_tokens: acc.totals.input_tokens,
                    thinking_tokens: acc.totals.thinking_tokens,
                    output_tokens: acc.totals.output_tokens,
                    cache_read_tokens: acc.totals.cache_read_tokens,
                    cache_write_tokens: acc.totals.cache_write_tokens,
                    total_tokens: acc.totals.total_tokens,
                    turn_count: acc.totals.turn_count,
                });
            }
        }
    }

    // 16-week heatmap
    let max_heat = heatmap_map
        .values()
        .map(|(tok, _)| *tok)
        .max()
        .unwrap_or(0);
    let mut heatmap = Vec::with_capacity(heatmap_days as usize);
    for i in 0..heatmap_days {
        let d = heatmap_start + Duration::days(i);
        let key = d.format("%Y-%m-%d").to_string();
        let (tok, turns) = heatmap_map.get(&key).copied().unwrap_or((0, 0));
        let intensity = if tok == 0 || max_heat == 0 {
            0
        } else {
            let ratio = tok as f64 / max_heat as f64;
            if ratio >= 0.72 {
                4
            } else if ratio >= 0.42 {
                3
            } else if ratio >= 0.16 {
                2
            } else {
                1
            }
        };
        heatmap.push(TokenUsageHeatmapDay {
            id: key.clone(),
            date_label: key,
            total_tokens: tok,
            turn_count: turns,
            intensity,
        });
    }

    let grand_total = totals.total_tokens.max(1) as f64;

    let mut by_model: Vec<TokenUsageModelRow> = model_map
        .into_iter()
        .map(|(name, mut mt)| {
            mt.finalize();
            let share = (mt.total_tokens as f64 / grand_total) * 100.0;
            TokenUsageModelRow {
                id: name.clone(),
                model_name: name,
                input_tokens: mt.input_tokens,
                thinking_tokens: mt.thinking_tokens,
                output_tokens: mt.output_tokens,
                cache_read_tokens: mt.cache_read_tokens,
                cache_write_tokens: mt.cache_write_tokens,
                total_tokens: mt.total_tokens,
                turn_count: mt.turn_count,
                share_percent: share,
            }
        })
        .collect();
    by_model.sort_by(|a, b| b.total_tokens.cmp(&a.total_tokens));

    let mut by_workspace: Vec<TokenUsageWorkspaceRow> = ws_map
        .into_iter()
        .map(|(id, (name, path, tok, turns, ccount))| TokenUsageWorkspaceRow {
            id,
            workspace_name: name,
            workspace_path: path,
            total_tokens: tok,
            turn_count: turns,
            conversation_count: ccount,
            share_percent: (tok as f64 / grand_total) * 100.0,
        })
        .collect();
    by_workspace.sort_by(|a, b| b.total_tokens.cmp(&a.total_tokens));
    by_workspace.truncate(12);

    conv_rows.sort_by(|a, b| b.total_tokens.cmp(&a.total_tokens));
    conv_rows.truncate(60);

    TokenUsageDashboardSnapshot {
        range: range.to_string(),
        source_filter: source_filter.to_string(),
        granularity: granularity.to_string(),
        totals,
        conversation_count: conv_count,
        desktop_conversation_count: desktop_conv_count,
        cli_conversation_count: cli_conv_count,
        active_days: active_day_set.len(),
        trend: trend_points,
        heatmap,
        by_model,
        by_workspace,
        conversations: conv_rows,
        scanned_at_ts: now_ts,
        scan_duration_ms,
    }
}

fn local_day_start_ts(date: NaiveDate) -> Option<i64> {
    let naive = date.and_hms_opt(0, 0, 0)?;
    Local
        .from_local_datetime(&naive)
        .earliest()
        .map(|dt| dt.timestamp())
}

fn parse_workspace_uri(raw: &str) -> (String, String) {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return (String::new(), "独立对话".to_string());
    }
    let first = if trimmed.starts_with('[') {
        serde_json::from_str::<Vec<String>>(trimmed)
            .ok()
            .and_then(|v| v.into_iter().next())
            .unwrap_or_else(|| trimmed.to_string())
    } else {
        trimmed
            .split(',')
            .next()
            .unwrap_or(trimmed)
            .trim_matches(|c| c == ' ' || c == '"' || c == '\'' || c == '[' || c == ']')
            .to_string()
    };

    let clean = if let Ok(url) = url::Url::parse(&first) {
        if url.scheme() == "file" {
            url.to_file_path()
                .map(|p| p.to_string_lossy().to_string())
                .unwrap_or_else(|_| first.replace("file://", ""))
        } else {
            first
        }
    } else {
        first.replace("file://", "")
    };
    let clean = clean.trim().to_string();
    if clean.is_empty() {
        return (String::new(), "独立对话".to_string());
    }
    let name = Path::new(&clean)
        .file_name()
        .and_then(|s| s.to_str())
        .filter(|s| !s.is_empty())
        .unwrap_or(&clean)
        .to_string();
    (clean, name)
}

fn parse_datetime_str(raw: &str) -> Option<i64> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Ok(dt) = DateTime::parse_from_rfc3339(trimmed) {
        return Some(dt.timestamp());
    }
    if let Ok(dt) = chrono::NaiveDateTime::parse_from_str(trimmed, "%Y-%m-%d %H:%M:%S") {
        return Some(dt.and_utc().timestamp());
    }
    if let Ok(n) = trimmed.parse::<i64>() {
        return Some(if n > 10_000_000_000 { n / 1000 } else { n });
    }
    None
}
