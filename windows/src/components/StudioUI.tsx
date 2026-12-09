import React, { useEffect, useRef, useState } from "react";
import { AlertTriangle, Check, ChevronDown, X } from "lucide-react";
import type { AntigravityAccount, AppSettings, MihomoNode } from "../types";

/**
 * Exact 1:1 port of macOS StudioTheme.cardSurface(opacity:) & cardElevated(opacity:)
 * Deep obsidian ink at low opacity so bright wallpapers never wash out white/silver text.
 */
export function computeAdaptiveCardVars(
  cardOpacity: number,
  hasWallpaper: boolean
): Record<string, string> {
  const safe = Number.isFinite(cardOpacity) ? cardOpacity : 0.62;
  const clamped = Math.max(0.25, Math.min(1.0, safe));
  const t = Math.max(0.0, Math.min(1.0, (clamped - 0.25) / 0.75));

  const sr = Math.round((0.028 + (0.086 - 0.028) * t) * 255);
  const sg = Math.round((0.028 + (0.086 - 0.028) * t) * 255);
  const sb = Math.round((0.038 + (0.098 - 0.038) * t) * 255);
  const sAlpha = Math.max(0.38, clamped);

  const er = Math.round((0.045 + (0.114 - 0.045) * t) * 255);
  const eg = Math.round((0.045 + (0.114 - 0.045) * t) * 255);
  const eb = Math.round((0.060 + (0.129 - 0.060) * t) * 255);
  const eAlpha = Math.max(0.46, Math.min(1.0, clamped + 0.08));

  const subAlpha = Math.max(0.34, clamped * 0.85);
  const topAlpha = hasWallpaper ? Math.max(0.50, clamped * 0.88) : 0.94;
  const botAlpha = hasWallpaper ? Math.max(0.42, clamped * 0.78) : 0.90;
  const wellAlpha = hasWallpaper ? Math.max(0.52, clamped * 0.88) : 1.0;

  return {
    "--card-surface": `rgba(${sr}, ${sg}, ${sb}, ${sAlpha.toFixed(3)})`,
    "--card-elevated": `rgba(${er}, ${eg}, ${eb}, ${eAlpha.toFixed(3)})`,
    "--card-sub": `rgba(${sr}, ${sg}, ${sb}, ${subAlpha.toFixed(3)})`,
    "--header-bg-top": `rgba(13, 13, 15, ${topAlpha.toFixed(3)})`,
    "--header-bg-bottom": `rgba(22, 22, 25, ${botAlpha.toFixed(3)})`,
    "--well-bg": `rgba(18, 18, 21, ${wellAlpha.toFixed(3)})`,
  };
}

/** Exact 1:1 port of macOS StudioTheme.avatarColor(for:) */
const AVATAR_PALETTE = [
  { hex: "#f5733d", rgba: "rgba(245, 115, 61, 0.18)", border: "rgba(245, 115, 61, 0.42)" },
  { hex: "#2ecca3", rgba: "rgba(46, 204, 163, 0.18)", border: "rgba(46, 204, 163, 0.42)" },
  { hex: "#f0a82e", rgba: "rgba(240, 168, 46, 0.18)", border: "rgba(240, 168, 46, 0.42)" },
  { hex: "#ad80fa", rgba: "rgba(173, 128, 250, 0.18)", border: "rgba(173, 128, 250, 0.42)" },
  { hex: "#f0618f", rgba: "rgba(240, 97, 143, 0.18)", border: "rgba(240, 97, 143, 0.42)" },
  { hex: "#57c2f0", rgba: "rgba(87, 194, 240, 0.18)", border: "rgba(87, 194, 240, 0.42)" },
];

export function avatarColorFor(key: string) {
  let hash = 5381;
  const lower = key.toLowerCase();
  for (let i = 0; i < lower.length; i++) {
    hash = (((hash << 5) + hash) + lower.charCodeAt(i)) | 0;
  }
  return AVATAR_PALETTE[Math.abs(hash) % AVATAR_PALETTE.length];
}

export function monogramFor(email: string, notes?: string | null): string {
  const n = notes?.trim();
  if (n && n.length > 0) return Array.from(n)[0].toUpperCase();
  const e = email.trim();
  if (e.length > 0) return Array.from(e)[0].toUpperCase();
  return "A";
}

export const AccountAvatar: React.FC<{
  email: string;
  notes?: string | null;
  avatarUrl?: string | null;
  size?: number;
  cornerRadius?: number | "circle";
  ringColor?: string;
  ringWidth?: number;
}> = ({
  email,
  notes,
  avatarUrl,
  size = 36,
  cornerRadius = 10,
  ringColor,
  ringWidth = 1.4,
}) => {
  const [imgFailed, setImgFailed] = useState(false);
  const accent = avatarColorFor(email);
  const radius = cornerRadius === "circle" ? "50%" : `${cornerRadius}px`;
  const border = ringColor ?? accent.border;

  if (avatarUrl && !imgFailed) {
    return (
      <img
        src={avatarUrl}
        alt=""
        onError={() => setImgFailed(true)}
        style={{
          width: size,
          height: size,
          borderRadius: radius,
          objectFit: "cover",
          border: `${ringWidth}px solid ${border}`,
          flexShrink: 0,
          display: "block",
        }}
      />
    );
  }

  return (
    <div
      style={{
        width: size,
        height: size,
        borderRadius: radius,
        background: accent.rgba,
        border: `${ringWidth}px solid ${border}`,
        color: accent.hex,
        display: "grid",
        placeItems: "center",
        fontWeight: 700,
        fontSize: Math.max(11, Math.round(size * 0.39)),
        flexShrink: 0,
      }}
    >
      {monogramFor(email, notes)}
    </div>
  );
};

/** Exact 1:1 port of macOS StudioTheme.quotaColor (>=60 mint, >=25 amber, <25 coral) */
export function quotaColor(pct: number): string {
  if (pct >= 60) return "#2dd4a7";
  if (pct >= 25) return "#faa825";
  return "#f5505b";
}

export const QuotaRing: React.FC<{
  pct: number;
  size?: number;
  lineWidth?: number;
}> = ({ pct, size = 30, lineWidth }) => {
  const stroke = lineWidth ?? (size >= 40 ? 4 : 3);
  const r = (size - stroke) / 2;
  const c = 2 * Math.PI * r;
  const clamped = Math.max(0, Math.min(100, pct));
  const offset = c * (1 - clamped / 100);
  const color = quotaColor(clamped);

  return (
    <div style={{ position: "relative", width: size, height: size, flexShrink: 0 }}>
      <svg width={size} height={size} style={{ transform: "rotate(-90deg)", display: "block" }}>
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke="rgba(255,255,255,0.09)"
          strokeWidth={stroke}
        />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={color}
          strokeWidth={stroke}
          strokeDasharray={c}
          strokeDashoffset={offset}
          strokeLinecap="round"
        />
      </svg>
      <span
        className="mono"
        style={{
          position: "absolute",
          inset: 0,
          display: "grid",
          placeItems: "center",
          fontSize: Math.round(size * 0.28),
          fontWeight: 700,
          color: clamped >= 60 ? "#fbfbfd" : color,
        }}
      >
        {clamped}
      </span>
    </div>
  );
};

export const TierBadge: React.FC<{ tier?: string | null }> = ({ tier }) => {
  if (!tier) return null;
  const upper = tier.toUpperCase();
  const cls =
    upper === "ULTRA" ? "badge-ultra" : upper === "PRO" ? "badge-pro" : "badge-free";
  return <span className={`badge ${cls} mono`}>{upper}</span>;
};

export const StudioSheetHeader: React.FC<{
  icon: React.ReactNode;
  title: string;
  subtitle?: string | null;
  badgeText?: string | null;
  onClose: () => void;
}> = ({ icon, title, subtitle, badgeText, onClose }) => (
  <div style={{ display: "flex", alignItems: "center", gap: 11 }}>
    <div
      style={{
        width: 30,
        height: 30,
        borderRadius: 9,
        background: "var(--solar-gradient)",
        color: "rgba(0,0,0,0.9)",
        display: "grid",
        placeItems: "center",
        flexShrink: 0,
      }}
    >
      {icon}
    </div>
    <div style={{ minWidth: 0, flex: 1 }}>
      <div style={{ fontSize: 15, fontWeight: 700, color: "var(--ink-primary)", lineHeight: 1.25 }}>
        {title}
      </div>
      {subtitle && (
        <div
          style={{
            fontSize: 11.5,
            color: "var(--ink-secondary)",
            overflow: "hidden",
            textOverflow: "ellipsis",
            whiteSpace: "nowrap",
          }}
        >
          {subtitle}
        </div>
      )}
    </div>
    {badgeText && (
      <span
        className="mono"
        style={{
          fontSize: 11,
          fontWeight: 700,
          padding: "3.5px 9px",
          borderRadius: 999,
          background: "rgba(255, 111, 48, 0.18)",
          color: "var(--amber)",
          flexShrink: 0,
        }}
      >
        {badgeText}
      </span>
    )}
    <button className="btn-circle-close" onClick={onClose} title="关闭">
      <X size={13} />
    </button>
  </div>
);

export function StudioSegmentBar<T extends string>({
  items,
  value,
  onChange,
  width,
}: {
  items: { value: T; label: string; icon?: React.ReactNode }[];
  value: T;
  onChange: (v: T) => void;
  width?: number | string;
}) {
  return (
    <div className="segment-bar" style={width ? { width } : undefined}>
      {items.map((item) => (
        <button
          key={item.value}
          type="button"
          className={`segment-item ${value === item.value ? "active" : ""}`}
          onClick={() => onChange(item.value)}
        >
          {item.icon}
          <span>{item.label}</span>
        </button>
      ))}
    </div>
  );
}

export const StudioSwitch: React.FC<{
  checked: boolean;
  onChange: (next: boolean) => void;
  disabled?: boolean;
  danger?: boolean;
  title?: string;
}> = ({ checked, onChange, disabled, danger, title }) => (
  <button
    type="button"
    role="switch"
    aria-checked={checked}
    disabled={disabled}
    title={title}
    className={`studio-switch ${checked ? "on" : ""} ${danger ? "coral" : ""}`}
    onClick={() => !disabled && onChange(!checked)}
  >
    <span className="studio-switch-thumb" />
  </button>
);

export interface DropdownOption<T extends string> {
  value: T;
  label: string;
  danger?: boolean;
}

export function StudioDropdown<T extends string>({
  value,
  options,
  onChange,
  prefixIcon,
  variant = "card",
  align = "right",
  minWidth,
  fullWidth,
  title,
  renderValue,
}: {
  value: T;
  options: DropdownOption<T>[];
  onChange: (v: T) => void;
  prefixIcon?: React.ReactNode;
  variant?: "card" | "well" | "mint";
  align?: "left" | "right";
  minWidth?: number;
  fullWidth?: boolean;
  title?: string;
  renderValue?: (selected?: DropdownOption<T>) => React.ReactNode;
}) {
  const [open, setOpen] = useState(false);
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const onClickOutside = (e: MouseEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) {
        setOpen(false);
      }
    };
    window.addEventListener("mousedown", onClickOutside);
    return () => window.removeEventListener("mousedown", onClickOutside);
  }, [open]);

  const current = options.find((o) => o.value === value);

  return (
    <div
      ref={ref}
      className="studio-dropdown"
      style={fullWidth ? { width: "100%" } : undefined}
      title={title}
    >
      <button
        type="button"
        className={`studio-dropdown-trigger ${variant === "well" ? "well" : variant === "mint" ? "mint" : ""}`}
        style={{
          width: fullWidth ? "100%" : undefined,
          minWidth,
        }}
        onClick={() => setOpen((v) => !v)}
      >
        <span
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 5,
            minWidth: 0,
            overflow: "hidden",
            textOverflow: "ellipsis",
          }}
        >
          {prefixIcon}
          <span style={{ overflow: "hidden", textOverflow: "ellipsis" }}>
            {renderValue ? renderValue(current) : (current?.label ?? value)}
          </span>
        </span>
        <ChevronDown size={12} style={{ opacity: 0.72, flexShrink: 0 }} />
      </button>

      {open && (
        <div
          className={`studio-dropdown-menu ${align === "left" ? "align-left" : ""}`}
          style={{ minWidth: fullWidth ? "100%" : Math.max(130, minWidth ?? 0) }}
        >
          {options.map((opt) => (
            <button
              key={opt.value}
              type="button"
              className={`studio-dropdown-option ${opt.value === value ? "active" : ""} ${opt.danger ? "danger" : ""}`}
              onClick={() => {
                onChange(opt.value);
                setOpen(false);
              }}
            >
              <span style={{ overflow: "hidden", textOverflow: "ellipsis" }}>{opt.label}</span>
              {opt.value === value && <Check size={12} style={{ flexShrink: 0 }} />}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

export const ConfirmModal: React.FC<{
  title: string;
  message: string;
  confirmLabel?: string;
  danger?: boolean;
  onConfirm: () => void;
  onClose: () => void;
}> = ({ title, message, confirmLabel = "确认删除", danger = true, onConfirm, onClose }) => (
  <div className="modal-backdrop" onClick={onClose}>
    <div className="modal-panel" style={{ width: 430 }} onClick={(e) => e.stopPropagation()}>
      <StudioSheetHeader
        icon={<AlertTriangle size={14} />}
        title={title}
        onClose={onClose}
      />
      <p style={{ fontSize: 12.5, color: "var(--ink-secondary)", lineHeight: 1.65 }}>
        {message}
      </p>
      <div className="hairline-divider" />
      <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
        <button className="btn btn-secondary" onClick={onClose}>
          取消
        </button>
        <button
          className={`btn ${danger ? "btn-danger-solid" : "btn-primary"}`}
          onClick={() => {
            onConfirm();
            onClose();
          }}
        >
          {confirmLabel}
        </button>
      </div>
    </div>
  </div>
);

/* Shared Domain Formatters (1:1 macOS) */

export function formatCountdown(resetTime?: string | null): string {
  if (!resetTime) return "--";
  const ts = Date.parse(resetTime);
  if (Number.isNaN(ts)) return "--";
  const sec = Math.floor((ts - Date.now()) / 1000);
  if (sec <= 0) return "已重置";
  const d = Math.floor(sec / 86400);
  const h = Math.floor((sec % 86400) / 3600);
  const m = Math.floor((sec % 3600) / 60);
  if (d > 0) return `${d}d ${h}h ${m}m`;
  if (h > 0) return `${h}h ${m}m`;
  return `${Math.max(1, m)}m`;
}

export function formatUpdatedTime(unixSec?: number | null): string {
  if (!unixSec || unixSec <= 0) return "--";
  const d = new Date(unixSec * 1000);
  const hh = String(d.getHours()).padStart(2, "0");
  const mm = String(d.getMinutes()).padStart(2, "0");
  return `${hh}:${mm}`;
}

export interface RingTile {
  id: string;
  shortLabel: string;
  fullLabel: string;
  pct: number;
  countdown: string;
}

export function extractQuotaRings(account: AntigravityAccount): RingTile[] {
  const groups = account.quota?.groups ?? [];
  const items: RingTile[] = [];
  for (const g of groups) {
    const low = g.name.toLowerCase();
    const shortG = low.includes("claude")
      ? "Cld"
      : low.includes("gemini")
      ? "Gem"
      : g.name.slice(0, 3);
    const fullG = low.includes("claude")
      ? "Claude"
      : low.includes("gemini")
      ? "Gemini"
      : g.name;
    for (const b of g.buckets) {
      const wLow = b.window.toLowerCase();
      const wShort = wLow.includes("5h")
        ? "5h"
        : wLow.includes("week") || wLow.includes("7d")
        ? "W"
        : b.window;
      const wFull = wLow.includes("5h")
        ? "5h"
        : wLow.includes("week") || wLow.includes("7d")
        ? "周"
        : b.window;
      items.push({
        id: `${g.name}-${b.id}`,
        shortLabel: `${shortG}·${wShort}`,
        fullLabel: `${fullG} ${wFull}`,
        pct: b.percentage,
        countdown: formatCountdown(b.resetTime),
      });
    }
  }
  return items.slice(0, 4);
}

export function proxyDisplayBadge(account: AntigravityAccount, settings: AppSettings): string {
  switch (account.proxyConfig.mode) {
    case "direct":
      return "强制直连";
    case "custom":
      return account.proxyConfig.customUrl || "自定义代理";
    case "mihomoNode": {
      const src = settings.mihomoSources.find((s) => s.id === account.proxyConfig.mihomoSourceId);
      const node = account.proxyConfig.mihomoNodeName || "Mihomo 节点";
      return src ? `${src.name} · ${node}` : node;
    }
    default: {
      if (settings.globalMihomoNodeName) {
        const src = settings.mihomoSources.find((s) => s.id === settings.globalMihomoSourceId);
        return src
          ? `全局: ${src.name} · ${settings.globalMihomoNodeName}`
          : `全局: ${settings.globalMihomoNodeName}`;
      }
      if (settings.globalProxyUrl) return `全局: ${settings.globalProxyUrl}`;
      return "跟随系统网络";
    }
  }
}

export function shortProxyLabel(account: AntigravityAccount, settings: AppSettings): string {
  if (account.proxyConfig.mode === "mihomoNode") {
    const node = account.proxyConfig.mihomoNodeName;
    if (node) return node.length > 22 ? `${node.slice(0, 20)}…` : node;
    return "Mihomo 节点";
  }
  return proxyDisplayBadge(account, settings);
}

export function groupStrategyLabel(node: MihomoNode): string {
  switch (node.protocolType.toLowerCase()) {
    case "select":
      return "手动选择";
    case "url-test":
    case "urltest":
      return "自动测速";
    case "fallback":
      return "故障转移";
    case "load-balance":
    case "loadbalance":
      return "负载均衡";
    case "relay":
      return "链式代理";
    default:
      return node.isGroup ? "策略分组" : node.protocolType.toUpperCase();
  }
}

export function formatBytesToMB(bytes: number): string {
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export function formatBytesToGB(bytes: number): string {
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

export function formatSubscriptionTotalUsageGB(usage?: {
  uploadBytes: number;
  downloadBytes: number;
  totalBytes: number;
} | null): string | null {
  if (!usage) return null;
  const used = (usage.uploadBytes ?? 0) + (usage.downloadBytes ?? 0);
  if ((usage.totalBytes ?? 0) <= 0 && used <= 0) return null;
  const usedStr = formatBytesToGB(used);
  if (usage.totalBytes > 0) {
    return `机场总用 ${usedStr} / ${formatBytesToGB(usage.totalBytes)}`;
  }
  return `机场总用 ${usedStr}`;
}

export function formatSourceAppUsageGB(source: {
  appTrackedBytes?: number;
  usage?: { totalBytes: number } | null;
}): string {
  const usedStr = formatBytesToGB(source.appTrackedBytes ?? 0);
  const total = source.usage?.totalBytes ?? 0;
  if (total > 0) {
    return `本工具/agy 已用 ${usedStr} / ${formatBytesToGB(total)}`;
  }
  return `本工具/agy 已用 ${usedStr}`;
}

export function formatExpireDate(unixSec?: number | null): string | null {
  if (!unixSec || unixSec <= 0) return null;
  const d = new Date(unixSec * 1000);
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  const hh = String(d.getHours()).padStart(2, "0");
  const mm = String(d.getMinutes()).padStart(2, "0");
  return `到期 ${y}-${m}-${day} ${hh}:${mm}`;
}
