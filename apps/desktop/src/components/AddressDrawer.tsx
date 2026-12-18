import { useEffect, useState } from "react";
import { api } from "../lib/api";
import type { AppState, SyncInfo } from "../lib/types";

interface Props {
  open: boolean;
  state: AppState | null;
  onClose: () => void;
}

const SRC_LABEL: Record<string, string> = {
  local: "本机回环",
  cache: "本地缓存",
  cloud: "云端记录",
  manual: "手动指定",
  none: "尚未解析",
};

export default function AddressDrawer({ open, state, onClose }: Props) {
  const [sync, setSync] = useState<SyncInfo | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, onClose]);

  const doSync = async () => {
    setBusy(true);
    try {
      setSync(await api.syncNow());
    } catch (e) {
      setSync({ ip: "", port: 0, updatedAt: 0, changed: false, pushed: false, error: String(e) });
    } finally {
      setBusy(false);
    }
  };

  const badge = !sync
    ? { s: "idle", t: "未同步" }
    : sync.error
      ? { s: "error", t: "失败" }
      : sync.pushed
        ? { s: "ok", t: "已推送" }
        : { s: "idle", t: "无变化" };

  return (
    <>
      <div className={`scrim${open ? " open" : ""}`} onClick={onClose} />
      <div className={`drawer${open ? " open" : ""}`} aria-hidden={!open}>
        <h2>地址来源</h2>

        <div className="row">
          <span className="k">当前地址</span>
          <span className="v">
            {state ? `${state.host}:${state.port}` : "—"}
          </span>
        </div>

        <div className="row">
          <span className="k">来源</span>
          <span className="v">{state ? (SRC_LABEL[state.addrSource] ?? state.addrSource) : "—"}</span>
        </div>

        <div className="row">
          <span className="k">云端记录</span>
          <span className="v">{sync ? `${sync.ip}:${sync.port}` : "—"}</span>
        </div>

        <div className="row">
          <span className="k">同步状态</span>
          <span className="badge" data-s={badge.s}>
            {busy ? "同步中" : badge.t}
          </span>
        </div>

        {sync?.error && (
          <div className="row">
            <span className="k">错误</span>
            <span className="v" style={{ color: "var(--danger)" }}>
              {sync.error}
            </span>
          </div>
        )}

        <div className="actions">
          <button onClick={doSync} disabled={busy}>
            立即同步
          </button>
          <button onClick={onClose}>关闭</button>
        </div>
      </div>
    </>
  );
}