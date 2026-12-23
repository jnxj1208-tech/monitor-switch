import { useEffect, useState } from "react";
import { api } from "../lib/api";
import type { AppState } from "../lib/types";

interface Props {
  open: boolean;
  state: AppState | null;
  onClose: () => void;
}

const SRC_LABEL: Record<string, string> = {
  local: "本机回环",
  "local-win": "Windows 本机备用",
  cache: "本地缓存",
  tailscale: "Tailscale 自动发现",
  lan: "局域网发现",
  manual: "手动指定",
  none: "尚未解析",
};

export default function AddressDrawer({ open, state, onClose }: Props) {
  const [host, setHost] = useState("");
  const [port, setPort] = useState("8000");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);

  useEffect(() => {
    if (!open) return;
    setHost(state?.host ?? "");
    setPort(String(state?.port || 8000));
    setMsg(null);
  }, [open]);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, onClose]);

  const save = async () => {
    const h = host.trim().replace(/^https?:\/\//, "").replace(/\/+$/, "");
    const p = Number(port) || 8000;
    if (!h) {
      setMsg("请填写 Mac 的 Tailscale 地址");
      return;
    }
    setBusy(true);
    setMsg(null);
    try {
      await api.setHost(h, p);
      setMsg("已保存，正在重连…");
      window.setTimeout(onClose, 250);
    } catch (e) {
      setMsg(String(e));
    } finally {
      setBusy(false);
    }
  };

  const autoDiscover = async () => {
    setBusy(true);
    setMsg("正在 Tailscale 网络中查找 Mac…");
    try {
      const found = await api.discover();
      if (found) {
        setHost(found);
        setPort("8000");
        setMsg(`已发现 ${found}`);
      } else {
        setMsg("未发现 Mac 服务；Mac 未开机时 Windows 本机会自动接管关屏/开屏");
      }
    } catch (e) {
      setMsg(String(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      <div className={`scrim${open ? " open" : ""}`} onClick={onClose} />
      <div className={`drawer${open ? " open" : ""}`} aria-hidden={!open}>
        <h2>Tailscale 连接</h2>

        <div className="row">
          <span className="k">当前地址</span>
          <span className="v">{state ? `${state.host || "—"}:${state.port}` : "—"}</span>
        </div>

        <div className="row">
          <span className="k">来源</span>
          <span className="v">{state ? (SRC_LABEL[state.addrSource] ?? state.addrSource) : "—"}</span>
        </div>

        <div className="field">
          <label className="k" htmlFor="ms-host">Mac 主地址（MagicDNS 或 100.x）</label>
          <div className="inputs">
            <input
              id="ms-host"
              value={host}
              onChange={(e) => setHost(e.target.value)}
              placeholder="monitor-switch"
              spellCheck={false}
              autoCapitalize="off"
              autoCorrect="off"
            />
            <input
              className="port"
              value={port}
              onChange={(e) => setPort(e.target.value.replace(/\D/g, "").slice(0, 5))}
              inputMode="numeric"
              aria-label="端口"
            />
          </div>
        </div>

        {msg && <div className="drawer-msg">{msg}</div>}

        <div className="actions">
          <button onClick={autoDiscover} disabled={busy}>自动发现</button>
          <button onClick={save} disabled={busy}>保存并重连</button>
          <button onClick={onClose}>关闭</button>
        </div>
      </div>
    </>
  );
}