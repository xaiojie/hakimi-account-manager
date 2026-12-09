import React, { useEffect, useMemo, useState } from "react";
import {
  AlertTriangle,
  Check,
  CheckCircle2,
  ClipboardPaste,
  Copy,
  KeyRound,
  Link2,
  Plus,
  QrCode,
  Search,
  ShieldCheck,
  SlidersHorizontal,
  Trash2,
  X,
} from "lucide-react";
import { api } from "../api";
import type { AntigravityAccount, TwoFactorCode, TwoFactorEntry } from "../types";
import {
  AccountAvatar,
  ConfirmModal,
  StudioDropdown,
  StudioSegmentBar,
  StudioSheetHeader,
} from "./StudioUI";

interface Props {
  items: TwoFactorEntry[];
  codes: Record<string, TwoFactorCode>;
  accounts: AntigravityAccount[];
  showAddModal: boolean;
  onSetShowAddModal: (open: boolean) => void;
  onImport: (
    rawInput: string,
    issuer: string,
    label: string,
    linkedAccountId: string
  ) => Promise<void>;
  onSaveEntry: (entry: TwoFactorEntry) => Promise<void>;
  onDelete: (id: string) => void;
  onCopyCode: (entry: TwoFactorEntry) => void;
  onNotify: (text: string, isError?: boolean) => void;
}

export const TwoFactorTab: React.FC<Props> = ({
  items,
  codes,
  accounts,
  showAddModal,
  onSetShowAddModal,
  onImport,
  onSaveEntry,
  onDelete,
  onCopyCode,
  onNotify,
}) => {
  const [searchQuery, setSearchQuery] = useState("");
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [editingEntry, setEditingEntry] = useState<TwoFactorEntry | null>(null);
  const [deletingEntry, setDeletingEntry] = useState<TwoFactorEntry | null>(null);

  const findLinkedAccount = (entry: TwoFactorEntry) => {
    if (entry.linkedAccountId) {
      const byId = accounts.find((a) => a.id === entry.linkedAccountId);
      if (byId) return byId;
    }
    return accounts.find((a) => a.email.toLowerCase() === entry.label.toLowerCase());
  };

  const filteredItems = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return items;
    return items.filter((entry) => {
      if (entry.issuer.toLowerCase().includes(q)) return true;
      if (entry.label.toLowerCase().includes(q)) return true;
      if ((entry.notes ?? "").toLowerCase().includes(q)) return true;
      const linked = findLinkedAccount(entry);
      if (linked && linked.email.toLowerCase().includes(q)) return true;
      return false;
    });
  }, [items, searchQuery, accounts]);

  const triggerCopy = (entry: TwoFactorEntry) => {
    onCopyCode(entry);
    setCopiedId(entry.id);
    window.setTimeout(() => {
      setCopiedId((cur) => (cur === entry.id ? null : cur));
    }, 1800);
  };

  const handleExportUri = async (entry: TwoFactorEntry) => {
    try {
      const uri = await api.exportTotpUri(entry.id);
      await navigator.clipboard.writeText(uri);
      onNotify("已复制 otpauth:// 备份链接");
    } catch (e) {
      onNotify(String(e), true);
    }
  };

  const handleScanQRImage = async () => {
    try {
      const filePath = await api.pickFile(
        "选择包含 2FA 二维码的图片（支持普通 TOTP 与 Google Authenticator 导出码）",
        "图片文件",
        ["png", "jpg", "jpeg", "webp", "bmp"]
      );
      if (!filePath) return;
      const dataUrl = await api.readImageDataUrl(filePath);
      const BarcodeDetectorCtor = (window as unknown as {
        BarcodeDetector?: new (opts: { formats: string[] }) => {
          detect: (src: HTMLImageElement) => Promise<{ rawValue?: string }[]>;
        };
      }).BarcodeDetector;

      if (!BarcodeDetectorCtor) {
        onNotify("当前 WebView2 环境不支持内置二维码解码，请点击「添加 / 导入 2FA」粘贴链接或密钥", true);
        return;
      }

      const img = new Image();
      img.src = dataUrl;
      await new Promise<void>((resolve, reject) => {
        img.onload = () => resolve();
        img.onerror = () => reject(new Error("无法加载图片"));
      });

      const detector = new BarcodeDetectorCtor({ formats: ["qr_code"] });
      const results = await detector.detect(img);
      const payloads = results.map((r) => r.rawValue?.trim()).filter((v): v is string => Boolean(v));
      if (payloads.length === 0) {
        onNotify("未在图片中识别到二维码，请确认二维码清晰完整", true);
        return;
      }
      await onImport(payloads.join("\n"), "Google", "", "");
    } catch (e) {
      onNotify(`识别二维码失败：${String(e)}`, true);
    }
  };

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: 16 }}>
      {/* 1. Page Header Card (1:1 macOS two-factor.png) */}
      <div
        className="card-surface"
        style={{
          padding: "11px 14px",
          display: "flex",
          alignItems: "center",
          gap: 12,
        }}
      >
        <div
          style={{
            width: 40,
            height: 40,
            borderRadius: 10,
            background: "rgba(45, 212, 167, 0.18)",
            border: "1px solid rgba(45, 212, 167, 0.36)",
            display: "grid",
            placeItems: "center",
            color: "var(--mint)",
            flexShrink: 0,
          }}
        >
          <ShieldCheck size={18} />
        </div>
        <div>
          <div style={{ fontSize: 19, fontWeight: 700, color: "var(--ink-primary)" }}>
            2FA 两步验证中心
          </div>
          <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 2 }}>
            本地 RFC 6238 TOTP 实时动态码，支持扫码图片导入、Google Authenticator 迁移与账号绑定快捷复制。
          </div>
        </div>
      </div>

      {/* 2. Search & Action Toolbar */}
      <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
        <div className="search-box" style={{ maxWidth: 340, flex: 1 }}>
          <Search size={12.5} color="#d7dae2" style={{ flexShrink: 0 }} />
          <input
            placeholder="搜索服务名、邮箱或备注..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
          />
          {searchQuery && (
            <button
              type="button"
              style={{
                background: "transparent",
                border: "none",
                color: "var(--ink-muted)",
                cursor: "pointer",
                display: "grid",
                placeItems: "center",
              }}
              onClick={() => setSearchQuery("")}
            >
              <X size={12} />
            </button>
          )}
        </div>

        <div style={{ flex: 1 }} />

        <button className="btn btn-secondary compact" onClick={handleScanQRImage}>
          <QrCode size={12} /> 识别二维码图片
        </button>

        <button className="btn btn-primary compact" onClick={() => onSetShowAddModal(true)}>
          <Plus size={12} /> 添加 / 导入 2FA
        </button>
      </div>

      {/* 3. Cards Grid / Empty State */}
      {items.length === 0 ? (
        <div
          className="card-surface"
          style={{
            padding: "48px 20px",
            borderRadius: 14,
            display: "flex",
            flexDirection: "column",
            alignItems: "center",
            gap: 14,
            textAlign: "center",
          }}
        >
          <div
            style={{
              width: 62,
              height: 62,
              borderRadius: "50%",
              background: "rgba(45, 212, 167, 0.14)",
              display: "grid",
              placeItems: "center",
              color: "var(--mint)",
            }}
          >
            <ShieldCheck size={26} />
          </div>
          <div style={{ fontSize: 15, fontWeight: 700 }}>还没有添加 2FA 两步验证器</div>
          <div style={{ fontSize: 12, color: "var(--ink-secondary)", maxWidth: 440, lineHeight: 1.6 }}>
            支持直接粘贴 Base32 密钥、otpauth:// 链接、Google Authenticator 迁移链接，或一键识别二维码截图导入。
          </div>
          <div style={{ display: "flex", gap: 10 }}>
            <button className="btn btn-primary" onClick={() => onSetShowAddModal(true)}>
              <Plus size={13} /> 添加 / 粘贴导入
            </button>
            <button className="btn btn-secondary" onClick={handleScanQRImage}>
              <QrCode size={13} /> 选择二维码图片识别
            </button>
          </div>
        </div>
      ) : filteredItems.length === 0 ? (
        <div
          className="card-surface"
          style={{
            padding: "44px 20px",
            display: "flex",
            flexDirection: "column",
            alignItems: "center",
            gap: 10,
          }}
        >
          <Search size={24} color="#b8bcc6" />
          <div style={{ fontSize: 13, color: "var(--ink-secondary)" }}>
            没有匹配的 2FA 验证码条目
          </div>
          <button className="btn btn-secondary compact" onClick={() => setSearchQuery("")}>
            清空搜索
          </button>
        </div>
      ) : (
        <div className="grid-2">
          {filteredItems.map((entry) => {
            const code = codes[entry.id];
            const linked = findLinkedAccount(entry);
            const rem = code?.remainingSeconds ?? entry.period ?? 30;
            const period = code?.period ?? entry.period ?? 30;
            const progress = Math.max(0, Math.min(1, rem / Math.max(1, period)));
            const timerColor = rem <= 5 ? "#f5505b" : rem <= 10 ? "#faa825" : "#2dd4a7";
            const justCopied = copiedId === entry.id;

            const ringSize = 34;
            const stroke = 3;
            const r = (ringSize - stroke) / 2;
            const circ = 2 * Math.PI * r;
            const dashOffset = circ * (1 - progress);

            return (
              <div
                key={entry.id}
                className="card-surface"
                style={{
                  padding: 14,
                  borderRadius: 14,
                  borderColor: justCopied ? "rgba(45, 212, 167, 0.55)" : undefined,
                  display: "flex",
                  flexDirection: "column",
                  gap: 12,
                }}
              >
                {/* Top Identity Row + Circular Countdown Ring */}
                <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
                  {linked ? (
                    <AccountAvatar
                      email={linked.email}
                      notes={linked.notes}
                      avatarUrl={linked.avatarUrl}
                      size={36}
                      cornerRadius={10}
                      ringColor="rgba(45, 212, 167, 0.75)"
                      ringWidth={1.4}
                    />
                  ) : (
                    <AccountAvatar
                      email={entry.issuer || entry.label}
                      notes={entry.issuer}
                      size={36}
                      cornerRadius={10}
                    />
                  )}

                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                      <span
                        style={{
                          fontSize: 13.5,
                          fontWeight: 700,
                          color: "var(--ink-primary)",
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                          whiteSpace: "nowrap",
                        }}
                      >
                        {entry.issuer || "2FA"}
                      </span>
                      {linked && <span className="badge badge-mint">已绑账号</span>}
                      {(entry.algorithm !== "SHA1" || entry.digits !== 6 || entry.period !== 30) && (
                        <span className="badge badge-muted mono">
                          {entry.algorithm}·{entry.digits}位
                        </span>
                      )}
                    </div>
                    <div
                      style={{
                        fontSize: 12,
                        color: "var(--ink-secondary)",
                        marginTop: 2,
                        overflow: "hidden",
                        textOverflow: "ellipsis",
                        whiteSpace: "nowrap",
                      }}
                    >
                      {entry.label}
                    </div>
                  </div>

                  {/* Circular Countdown Ring */}
                  <div
                    style={{
                      position: "relative",
                      width: ringSize,
                      height: ringSize,
                      flexShrink: 0,
                    }}
                  >
                    <svg
                      width={ringSize}
                      height={ringSize}
                      style={{ transform: "rotate(-90deg)", display: "block" }}
                    >
                      <circle
                        cx={ringSize / 2}
                        cy={ringSize / 2}
                        r={r}
                        fill="none"
                        stroke="rgba(255,255,255,0.10)"
                        strokeWidth={stroke}
                      />
                      <circle
                        cx={ringSize / 2}
                        cy={ringSize / 2}
                        r={r}
                        fill="none"
                        stroke={timerColor}
                        strokeWidth={stroke}
                        strokeDasharray={circ}
                        strokeDashoffset={dashOffset}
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
                        fontSize: 10.5,
                        fontWeight: 700,
                        color: timerColor,
                      }}
                    >
                      {rem}
                    </span>
                  </div>
                </div>

                {/* Middle Clickable Code Box */}
                <button
                  type="button"
                  className={`totp-code-box ${justCopied ? "copied" : ""}`}
                  onClick={() => triggerCopy(entry)}
                >
                  <span
                    className="totp-digits"
                    style={{ color: code ? "var(--ink-primary)" : "var(--coral)" }}
                  >
                    {code?.formatted ?? "密钥无效"}
                  </span>
                  <span
                    style={{
                      display: "inline-flex",
                      alignItems: "center",
                      gap: 4,
                      padding: "5.5px 10px",
                      borderRadius: 999,
                      fontSize: 11,
                      fontWeight: 600,
                      background: justCopied
                        ? "rgba(45, 212, 167, 0.22)"
                        : "rgba(255, 111, 48, 0.16)",
                      color: justCopied ? "var(--mint)" : "var(--amber)",
                      flexShrink: 0,
                    }}
                  >
                    {justCopied ? <Check size={11.5} /> : <Copy size={11.5} />}
                    {justCopied ? "已复制" : "点击复制"}
                  </span>
                </button>

                {/* Footer Row */}
                <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
                  <span
                    style={{
                      fontSize: 11.5,
                      color: "var(--ink-muted)",
                      flex: 1,
                      overflow: "hidden",
                      textOverflow: "ellipsis",
                      whiteSpace: "nowrap",
                    }}
                  >
                    {entry.notes?.trim()
                      ? entry.notes
                      : linked
                      ? `绑定：${linked.email}`
                      : `周期 ${entry.period}s`}
                  </span>

                  <button
                    className="btn-icon sz-26"
                    title="复制 otpauth:// 备份链接"
                    onClick={() => handleExportUri(entry)}
                  >
                    <Link2 size={12.5} />
                  </button>
                  <button
                    className="btn-icon sz-26"
                    title="编辑与绑定账号"
                    onClick={() => setEditingEntry(entry)}
                  >
                    <SlidersHorizontal size={12.5} />
                  </button>
                  <button
                    className="btn-icon sz-26 danger"
                    title="删除 2FA"
                    onClick={() => setDeletingEntry(entry)}
                  >
                    <Trash2 size={12.5} />
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {/* Add / Batch Import Modal */}
      {showAddModal && (
        <AddTwoFactorModal
          accounts={accounts}
          onImport={onImport}
          onSaveManual={onSaveEntry}
          onClose={() => onSetShowAddModal(false)}
        />
      )}

      {/* Edit 2FA Modal */}
      {editingEntry && (
        <EditTwoFactorModal
          entry={editingEntry}
          accounts={accounts}
          onSave={async (updated) => {
            await onSaveEntry(updated);
            setEditingEntry(null);
          }}
          onClose={() => setEditingEntry(null)}
        />
      )}

      {/* Delete Confirmation */}
      {deletingEntry && (
        <ConfirmModal
          title="确定删除该 2FA 验证码？"
          message={`即将删除「${deletingEntry.issuer} · ${deletingEntry.label}」。删除前建议先复制导出 otpauth:// 链接备份，以免丢失两步验证密钥。`}
          confirmLabel="确认删除"
          onConfirm={() => onDelete(deletingEntry.id)}
          onClose={() => setDeletingEntry(null)}
        />
      )}
    </div>
  );
};

/* Add 2FA Modal (1:1 macOS AddTwoFactorSheet) */
const AddTwoFactorModal: React.FC<{
  accounts: AntigravityAccount[];
  onImport: (
    rawInput: string,
    issuer: string,
    label: string,
    linkedAccountId: string
  ) => Promise<void>;
  onSaveManual: (entry: TwoFactorEntry) => Promise<void>;
  onClose: () => void;
}> = ({ accounts, onImport, onSaveManual, onClose }) => {
  const [mode, setMode] = useState<"manual" | "batch">("manual");
  const [issuer, setIssuer] = useState("Google");
  const [label, setLabel] = useState("");
  const [secret, setSecret] = useState("");
  const [linkedAccountId, setLinkedAccountId] = useState("");
  const [notes, setNotes] = useState("");
  const [digits, setDigits] = useState("6");
  const [algorithm, setAlgorithm] = useState("SHA1");
  const [period, setPeriod] = useState("30");
  const [batchInput, setBatchInput] = useState("");
  const [preview, setPreview] = useState<TwoFactorCode | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    if (!secret.trim()) {
      setPreview(null);
      return;
    }
    api
      .previewTotp(secret, Number(digits), Number(period), algorithm)
      .then((res) => {
        if (active) setPreview(res);
      })
      .catch(() => {
        if (active) setPreview(null);
      });
    return () => {
      active = false;
    };
  }, [secret, digits, period, algorithm]);

  const submit = async () => {
    setError(null);
    setBusy(true);
    try {
      if (mode === "manual") {
        if (!secret.trim()) {
          setError("请输入 Base32 密钥");
          return;
        }
        const entry: TwoFactorEntry = {
          id: crypto.randomUUID(),
          issuer: issuer.trim() || "Google",
          label: label.trim() || issuer.trim() || "2FA 账号",
          secret: secret.trim(),
          digits: Number(digits),
          period: Number(period),
          algorithm,
          linkedAccountId: linkedAccountId || null,
          notes: notes.trim() || null,
          createdAt: Math.floor(Date.now() / 1000),
        };
        await onSaveManual(entry);
        onClose();
      } else {
        if (!batchInput.trim()) {
          setError("请粘贴 otpauth:// 或 otpauth-migration:// 链接");
          return;
        }
        await onImport(batchInput, "Google", "", "");
        onClose();
      }
    } catch (e) {
      setError(String(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 560 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<ShieldCheck size={14} />}
          title="添加 2FA 两步验证"
          subtitle="支持手动 Base32 密钥、otpauth:// 链接与 Google Authenticator 批量迁移"
          onClose={onClose}
        />

        <StudioSegmentBar
          value={mode}
          onChange={setMode}
          items={[
            { value: "manual", label: "手动填写密钥", icon: <KeyRound size={12} /> },
            { value: "batch", label: "粘贴链接 / 迁移导入", icon: <ClipboardPaste size={12} /> },
          ]}
        />

        {mode === "manual" ? (
          <div style={{ display: "flex", flexDirection: "column", gap: 11 }}>
            <div className="grid-2" style={{ gap: 10 }}>
              <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>服务名称 (Issuer)</span>
                <input
                  className="input"
                  placeholder="如 Google / GitHub"
                  value={issuer}
                  onChange={(e) => setIssuer(e.target.value)}
                />
              </div>
              <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>账号名称 / 邮箱</span>
                <input
                  className="input"
                  placeholder="如 user@gmail.com"
                  value={label}
                  onChange={(e) => setLabel(e.target.value)}
                />
              </div>
            </div>

            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>Base32 密钥 (Secret Key)</span>
              <input
                className="input mono"
                placeholder="粘贴 16/32 位 Base32 密钥（支持空格和短横线）"
                value={secret}
                onChange={(e) => setSecret(e.target.value)}
              />
            </div>

            {preview && (
              <div
                style={{
                  display: "flex",
                  alignItems: "center",
                  gap: 8,
                  padding: "7px 10px",
                  borderRadius: 7,
                  background: "rgba(45, 212, 167, 0.10)",
                }}
              >
                <CheckCircle2 size={14} color="#2dd4a7" />
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
                  密钥有效 · 当前验证码：
                </span>
                <span className="mono" style={{ fontSize: 13.5, fontWeight: 700, color: "var(--mint)" }}>
                  {preview.formatted}
                </span>
              </div>
            )}

            <div className="grid-2" style={{ gap: 10 }}>
              <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>绑定到本软件账号（可选）</span>
                <StudioDropdown
                  value={linkedAccountId}
                  variant="well"
                  align="left"
                  fullWidth
                  options={[
                    { value: "", label: "不绑定" },
                    ...accounts.map((a) => ({ value: a.id, label: a.email })),
                  ]}
                  onChange={(id) => {
                    setLinkedAccountId(id);
                    if (!label.trim()) {
                      const acc = accounts.find((a) => a.id === id);
                      if (acc) setLabel(acc.email);
                    }
                  }}
                />
              </div>
              <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>备注（可选）</span>
                <input
                  className="input"
                  placeholder="如 主号 / 备用"
                  value={notes}
                  onChange={(e) => setNotes(e.target.value)}
                />
              </div>
            </div>

            <div style={{ display: "flex", gap: 10 }}>
              <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>位数</span>
                <StudioDropdown
                  value={digits}
                  variant="well"
                  align="left"
                  options={[
                    { value: "6", label: "6 位" },
                    { value: "8", label: "8 位" },
                  ]}
                  onChange={setDigits}
                />
              </div>
              <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>算法</span>
                <StudioDropdown
                  value={algorithm}
                  variant="well"
                  align="left"
                  options={[
                    { value: "SHA1", label: "SHA1" },
                    { value: "SHA256", label: "SHA256" },
                    { value: "SHA512", label: "SHA512" },
                  ]}
                  onChange={setAlgorithm}
                />
              </div>
              <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>周期</span>
                <StudioDropdown
                  value={period}
                  variant="well"
                  align="left"
                  options={[
                    { value: "30", label: "30 秒" },
                    { value: "60", label: "60 秒" },
                  ]}
                  onChange={setPeriod}
                />
              </div>
            </div>
          </div>
        ) : (
          <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
            <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              每行一条 otpauth://totp/... 或 Google Authenticator 导出的 otpauth-migration://offline?data=... 链接：
            </span>
            <textarea
              className="textarea mono"
              rows={7}
              placeholder="otpauth://totp/Google:user@gmail.com?secret=...&#10;或 otpauth-migration://offline?data=..."
              value={batchInput}
              onChange={(e) => setBatchInput(e.target.value)}
            />
            <span style={{ fontSize: 11, color: "var(--ink-muted)" }}>
              若导入条目的邮箱与工作台已有账号一致，会自动关联以便在账号卡片一键复制验证码。
            </span>
          </div>
        )}

        {error && (
          <div
            style={{
              display: "flex",
              alignItems: "center",
              gap: 6,
              padding: "8px 10px",
              borderRadius: 7,
              background: "rgba(245, 80, 91, 0.12)",
              color: "var(--coral)",
              fontSize: 12,
            }}
          >
            <AlertTriangle size={14} />
            <span>{error}</span>
          </div>
        )}

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" disabled={busy} onClick={submit}>
            <Check size={12.5} /> {busy ? "保存中..." : "保存添加"}
          </button>
        </div>
      </div>
    </div>
  );
};

/* Edit 2FA Modal (1:1 macOS EditTwoFactorSheet) */
const EditTwoFactorModal: React.FC<{
  entry: TwoFactorEntry;
  accounts: AntigravityAccount[];
  onSave: (updated: TwoFactorEntry) => Promise<void>;
  onClose: () => void;
}> = ({ entry, accounts, onSave, onClose }) => {
  const [issuer, setIssuer] = useState(entry.issuer);
  const [label, setLabel] = useState(entry.label);
  const [secret, setSecret] = useState(entry.secret);
  const [linkedAccountId, setLinkedAccountId] = useState(entry.linkedAccountId ?? "");
  const [notes, setNotes] = useState(entry.notes ?? "");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const save = async () => {
    setError(null);
    setBusy(true);
    try {
      await onSave({
        ...entry,
        issuer: issuer.trim() || "Google",
        label: label.trim() || entry.label,
        secret: secret.trim(),
        linkedAccountId: linkedAccountId || null,
        notes: notes.trim() || null,
      });
    } catch (e) {
      setError(String(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 500 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<SlidersHorizontal size={14} />}
          title="编辑 2FA 验证器"
          subtitle={`${entry.issuer} · ${entry.label}`}
          onClose={onClose}
        />

        <div className="grid-2" style={{ gap: 10 }}>
          <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
            <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>服务名称</span>
            <input className="input" value={issuer} onChange={(e) => setIssuer(e.target.value)} />
          </div>
          <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
            <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>账号 / 邮箱</span>
            <input className="input" value={label} onChange={(e) => setLabel(e.target.value)} />
          </div>
        </div>

        <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
          <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>Base32 密钥</span>
          <input
            className="input mono"
            value={secret}
            onChange={(e) => setSecret(e.target.value)}
          />
        </div>

        <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
          <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>绑定到本软件账号</span>
          <StudioDropdown
            value={linkedAccountId}
            variant="well"
            align="left"
            fullWidth
            options={[
              { value: "", label: "不绑定" },
              ...accounts.map((a) => ({ value: a.id, label: a.email })),
            ]}
            onChange={setLinkedAccountId}
          />
        </div>

        <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
          <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>备注</span>
          <input
            className="input"
            placeholder="可选备注"
            value={notes}
            onChange={(e) => setNotes(e.target.value)}
          />
        </div>

        {error && <div style={{ fontSize: 12, color: "var(--coral)" }}>{error}</div>}

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" disabled={busy} onClick={save}>
            <Check size={12.5} /> {busy ? "保存中..." : "保存修改"}
          </button>
        </div>
      </div>
    </div>
  );
};
