interface Props {
  host: string;
  port: number;
  latencyMs: number;
  online: boolean;
  addrSource: string;
  onClick: () => void;
}

const SRC_LABEL: Record<string, string> = {
  local: "本机",
  "local-win": "Windows 本机",
  cache: "缓存",
  tailscale: "Tailscale",
  lan: "局域网",
  manual: "手动",
  none: "未解析",
};

export default function StatusRail({ host, port, latencyMs, online, addrSource, onClick }: Props) {
  const latency = !online ? "offline" : latencyMs > 200 ? "slow" : "ok";
  return (
    <button className="rail" data-latency={latency} onClick={onClick} title="地址来源与同步">
      <span>api 2</span>
      <span className="sep">·</span>
      <span>
        {host}:{port}
      </span>
      <span className="sep">·</span>
      <span>{online ? `${latencyMs} ms` : "离线"}</span>
      <span className="sep">·</span>
      <span>{SRC_LABEL[addrSource] ?? addrSource}</span>
    </button>
  );
}