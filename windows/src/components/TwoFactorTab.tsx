import React, { useState } from "react";
import { Copy, Plus, ShieldCheck, Trash2 } from "lucide-react";
import type { AntigravityAccount, TwoFactorCode, TwoFactorEntry } from "../types";

interface Props {
  items: TwoFactorEntry[];
  codes: Record<string, TwoFactorCode>;
  accounts: AntigravityAccount[];
  onImport: (
    rawInput: string,
    issuer: string,
    label: string,
    linkedAccountId: string
  ) => Promise<void>;
  onDelete: (id: string) => void;
  onCopyCode: (entry: TwoFactorEntry) => void;
}

export const TwoFactorTab: React.FC<Props> = ({
  items,
  codes,
  accounts,
  onImport,
  onDelete,
  onCopyCode,
}) => {
  const [showAdd, setShowAdd] = useState(false);
  const [rawInput, setRawInput] = useState("");
  const [issuer, setIssuer] = useState("Google");
  const [label, setLabel] = useState("");
  const [linkedId, setLinkedId] = useState("");
  const [saving, setSaving] = useState(false);

  const handleImport = async () => {
    if (!rawInput.trim()) return;
    setSaving(true);
    try {
      await onImport(rawInput, issuer, label, linkedId);
      setRawInput("");
      setLabel("");
      setLinkedId("");
      setShowAdd(false);
    } finally {
      setSaving(false);
    }
  };

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: 14 }}>
      <div
        className="card-surface"
        style={{
          padding: "12px 16px",
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
          <div className="brand-badge" style={{ width: 38, height: 38 }}>
            <ShieldCheck size={18} />
          </div>
          <div>
            <div style={{ fontSize: 17, fontWeight: 800 }}>2FA 动态验证码</div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              离线 RFC 6238 TOTP 生成 · 支持 otpauth://、Google Authenticator 迁移链接与 Base32 密钥
            </div>
          </div>
        </div>
        <button className="btn btn-primary" onClick={() => setShowAdd((v) => !v)}>
          <Plus size={13} /> 添加 / 导入 2FA
        </button>
      </div>

      {showAdd && (
        <div className="card-elevated" style={{ padding: 14, display: "flex", flexDirection: "column", gap: 10 }}>
          <div className="grid-3">
            <input
              className="input"
              placeholder="发行方（如 Google）"
              value={issuer}
              onChange={(e) => setIssuer(e.target.value)}
            />
            <input
              className="input"
              placeholder="账号邮箱 / 名称"
              value={label}
              onChange={(e) => setLabel(e.target.value)}
            />
            <select
              className="select"
              value={linkedId}
              onChange={(e) => setLinkedId(e.target.value)}
            >
              <option value="">自动按邮箱关联账号</option>
              {accounts.map((a) => (
                <option key={a.id} value={a.id}>
                  {a.email}
                </option>
              ))}
            </select>
          </div>
          <textarea
            className="textarea mono"
            rows={3}
            placeholder="粘贴 Base32 密钥、otpauth://totp/... 或 Google 导出 otpauth-migration://offline?data=...（支持多行批量导入）"
            value={rawInput}
            onChange={(e) => setRawInput(e.target.value)}
          />
          <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
            <button className="btn btn-secondary" onClick={() => setShowAdd(false)}>
              取消
            </button>
            <button className="btn btn-primary" disabled={saving} onClick={handleImport}>
              {saving ? "导入中..." : "确认导入"}
            </button>
          </div>
        </div>
      )}

      {items.length === 0 ? (
        <div className="card-surface" style={{ padding: 44, textAlign: "center", color: "var(--ink-secondary)" }}>
          尚未添加任何 2FA 密钥，点击右上角「+ 添加 / 导入 2FA」即可自动关联账号并一键复制验证码。
        </div>
      ) : (
        <div className="grid-2">
          {items.map((item) => {
            const code = codes[item.id];
            const rem = code?.remainingSeconds ?? 30;
            const period = code?.period ?? 30;
            const ratio = Math.max(0, Math.min(1, rem / period));
            return (
              <div
                key={item.id}
                className="card-surface"
                style={{
                  padding: "14px 16px",
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "space-between",
                  gap: 12,
                }}
              >
                <div style={{ minWidth: 0 }}>
                  <div style={{ fontSize: 11, color: "var(--amber)", fontWeight: 700 }}>
                    {item.issuer}
                  </div>
                  <div
                    style={{
                      fontSize: 13.5,
                      fontWeight: 700,
                      overflow: "hidden",
                      textOverflow: "ellipsis",
                      whiteSpace: "nowrap",
                    }}
                  >
                    {item.label}
                  </div>
                  <div
                    className="mono"
                    style={{
                      fontSize: 26,
                      fontWeight: 800,
                      letterSpacing: 2,
                      color: rem <= 5 ? "var(--coral)" : "var(--mint)",
                      marginTop: 4,
                    }}
                  >
                    {code?.formatted ?? "--- ---"}
                  </div>
                </div>

                <div style={{ display: "flex", flexDirection: "column", alignItems: "flex-end", gap: 8 }}>
                  <span
                    className="mono"
                    style={{
                      fontSize: 11,
                      color: rem <= 5 ? "var(--coral)" : "var(--ink-secondary)",
                    }}
                  >
                    {rem}s
                  </span>
                  <div
                    style={{
                      width: 64,
                      height: 4,
                      borderRadius: 99,
                      background: "rgba(255,255,255,0.12)",
                      overflow: "hidden",
                    }}
                  >
                    <div
                      style={{
                        width: `${ratio * 100}%`,
                        height: "100%",
                        background: rem <= 5 ? "var(--coral)" : "var(--mint)",
                        transition: "width 0.4s linear",
                      }}
                    />
                  </div>
                  <div style={{ display: "flex", gap: 6 }}>
                    <button className="btn btn-mint" onClick={() => onCopyCode(item)}>
                      <Copy size={12} /> 复制
                    </button>
                    <button className="btn-icon danger" onClick={() => onDelete(item.id)}>
                      <Trash2 size={13} />
                    </button>
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
};
