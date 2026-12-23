import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import AddressDrawer from "./components/AddressDrawer";
import Notice from "./components/Notice";
import PowerPill from "./components/PowerPill";
import SequenceMeter from "./components/SequenceMeter";
import SourceRoute from "./components/SourceRoute";
import StatusRail from "./components/StatusRail";
import TitleBar from "./components/TitleBar";
import { api } from "./lib/api";
import type { AppState, Source } from "./lib/types";

const PEER_META: Record<Source, { name: string; port: string }> = {
  mac: { name: "MacBook Pro", port: "HDMI 1" },
  win: { name: "DESKTOP-EFGUGLL", port: "DisplayPort" },
};

type Note = { kind: "warn" | "danger"; title: string; detail: string; action?: string } | null;

const platform = api.platform();

export default function App() {
  const [state, setState] = useState<AppState | null>(null);
  const [note, setNote] = useState<Note>(null);
  const [drawer, setDrawer] = useState(false);
  const [booting, setBooting] = useState(true);
  const alive = useRef(true);

  const busy = state?.status.busy ?? false;

  /* 启动：解析地址（缓存 → Tailscale 自动发现）并取一次状态 */
  useEffect(() => {
    alive.current = true;
    (async () => {
      try {
        const s = await api.bootstrap();
        if (!alive.current) return;
        setState(s);
        if (!s.online) {
          setNote({
            kind: "warn",
            title: "找不到控制服务",
            detail: `已尝试 Mac（Tailscale）与 Windows 本机后端（${s.host || "monitor-switch"}）`,
            action: "确认 Mac 切换服务在运行，或本机 8000 端口未被占用",
          });
        }
      } catch (e) {
        if (alive.current) setNote({ kind: "danger", title: "启动失败", detail: String(e) });
      } finally {
        if (alive.current) setBooting(false);
      }
    })();
    return () => {
      alive.current = false;
    };
  }, []);

  /* 轮询：忙时 1.5s 追进度，闲时 2.2s */
  useEffect(() => {
    if (booting) return;
    let stop = false;
    const tick = async () => {
      if (document.hidden) return;
      try {
        const s = await api.refresh();
        if (stop) return;
        setState(s);
      } catch {
        /* 网络抖动不打断界面，由下一次轮询自愈 */
      }
    };
    const id = window.setInterval(tick, busy ? 1500 : 2200);
    return () => {
      stop = true;
      window.clearInterval(id);
    };
  }, [booting, busy]);

  const pick = useCallback(
    async (target: Source) => {
      if (!state || state.status.busy || state.current === target) return;
      if (state.addrSource === "local-win") {
        if (target === "win") {
          setNote({
            kind: "warn",
            title: "Windows 备用后端不支持切回 Windows",
            detail: "Windows 只能单向切到 Mac，切回 Windows 请使用 Mac 端或显示器 OSD",
            action: "关闭显示器 / 打开显示器仍可用",
          });
          return;
        }
        setNote({
          kind: "warn",
          title: "正在单向切到 Mac",
          detail: "Windows 会向显示器发送 HDMI 1；切换后无法从 Windows 切回，请用 Mac 端或显示器 OSD 切回 Windows",
          action: "关闭显示器 / 打开显示器仍可用",
        });
      } else {
        setNote(null);
      }
      // 乐观进入忙态，让计量器立刻出现（真实进度由轮询对齐）
      setState({
        ...state,
        status: {
          ...state.status,
          busy: true,
          action: `switch_${target}`,
          progress: 0,
          total: target === "win" ? 17 : 1,
        },
      });
      try {
        await api.switchSource(target);
      } catch (e) {
        setNote({
          kind: "danger",
          title: "切换没有开始",
          detail: String(e),
          action: "确认 Mac 端服务在线后重试",
        });
      }
    },
    [state],
  );

  const togglePower = useCallback(async () => {
    if (!state || state.status.busy) return;
    setNote(null);
    try {
      await api.power(!state.status.displayOn);
    } catch (e) {
      setNote({ kind: "danger", title: "电源指令失败", detail: String(e), action: "稍后重试" });
    }
  }, [state]);

  /* 快捷键：1 / 2 / P */
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.metaKey || e.ctrlKey || e.altKey) return;
      if (drawer) return;
      if (e.key === "1") void pick("mac");
      if (e.key === "2") void pick("win");
      if (e.key.toLowerCase() === "p") void togglePower();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [pick, togglePower, drawer]);

  const meta = useMemo(() => (state ? PEER_META[state.current] : null), [state]);

  // 切换中强调色跟随目标源：蓝→绿的变化本身就是"正在过去"的信号
  const accent = (() => {
    if (busy) {
      const act = state?.status.action ?? "";
      if (act.includes("win")) return "win";
      if (act.includes("mac")) return "mac";
    }
    return state?.current ?? "mac";
  })();

  const shellData = {
    "data-source": state?.current ?? "mac",
    "data-accent": accent,
    "data-busy": busy ? "true" : "false",
  } as Record<string, string>;

  return (
    <div className="shell" {...shellData}>
      <TitleBar platform={platform} />

      <main className="panel">
        <div className="head">
          <div className="eyebrow">
            <span className="led" />
            Active source
          </div>
          <div className="keys">
            <kbd>1</kbd>
            <kbd>2</kbd>
          </div>
        </div>

        {booting ? (
          <>
            <h1 className="source-name" style={{ opacity: 0.55 }}>
              正在查找控制服务…
            </h1>
            <p className="source-meta">Mac 优先 · Windows 备用 · 通过 Tailscale 直连</p>
          </>
        ) : (
          <>
            <h1 className="source-name">{meta?.name ?? "未连接"}</h1>
            <p className="source-meta">
              {meta ? `${meta.port} · 1920×1080` : "—"} · {state?.online ? "已连接" : "不可达"}
            </p>
          </>
        )}

        <div className="stage">
          <SourceRoute current={state?.current ?? "mac"} busy={busy} onPick={pick} />
                    <SequenceMeter
            progress={state?.status.progress ?? 0}
            total={state?.status.total ?? 17}
            busy={busy}
          />
        </div>

        {note && <Notice kind={note.kind} title={note.title} detail={note.detail} action={note.action} />}

        <PowerPill on={state?.status.displayOn ?? true} busy={busy} onToggle={togglePower} />

        <StatusRail
          host={state?.host ?? "—"}
          port={state?.port ?? 0}
          latencyMs={state?.latencyMs ?? 0}
          online={state?.online ?? false}
          addrSource={state?.addrSource ?? "none"}
          onClick={() => setDrawer(true)}
        />
      </main>

      <AddressDrawer open={drawer} state={state} onClose={() => setDrawer(false)} />
    </div>
  );
}